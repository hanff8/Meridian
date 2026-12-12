#!/usr/bin/env bash
set -euo pipefail

# 准备 Android 端内嵌 Sub-Store 完整后端所需的运行时与资源：
#   1. 下载并缓存 nodejs-mobile (libnode.so + include/node) 到 android/app/libnode/
#   2. 从 tool/substore/ 同步 substore.js、前端静态文件（跳过 .gz 重复压缩包）
#      和 Node 18 兼容引导脚本 android_entry.js 到 android/app/src/main/assets/substore/
#
# 这些生成物均已加入 .gitignore，不会污染仓库；本脚本幂等，资源已就绪时秒级跳过。
#
# 用法：
#   bash scripts/fetch_android_substore_runtime.sh           # 准备全架构 (arm64-v8a / armeabi-v7a / x86_64)
#   bash scripts/fetch_android_substore_runtime.sh --arm64   # 仅提取 arm64-v8a（真机调试）
#   bash scripts/fetch_android_substore_runtime.sh --x86_64  # 仅提取 x86_64（本机模拟器调试）

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_ENV="${MERDIAN_DEV_ENV:-/e/MyDevEnv}"
NODEJS_MOBILE_VERSION="${NODEJS_MOBILE_VERSION:-v18.20.4}"
NODEJS_MOBILE_STAMP="${NODEJS_MOBILE_VERSION}-16kb"
# 使用 16 KB ELF 段对齐构建的 nodejs-mobile v18.20.4（来自 nodejs-mobile#148），
# 避免 Android 15/16/17 16 KB 页设备出现 PageSizeMismatchDialog 或 dlopen 失败。
NODEJS_MOBILE_URL="${NODEJS_MOBILE_URL:-https://github.com/alzhuravlev/nodejs-mobile/releases/download/${NODEJS_MOBILE_VERSION}/nodejs-mobile-android.zip}"

ABI_MODE="all"
for arg in "$@"; do
  case "$arg" in
    --arm64|arm64|arm64-v8a) ABI_MODE="arm64" ;;
    --x86_64|x86_64|amd64) ABI_MODE="x86_64" ;;
    --all|all) ABI_MODE="all" ;;
    *) echo "未知参数: $arg" >&2; exit 1 ;;
  esac
done

if [[ -d "${DEV_ENV}" ]]; then
  CACHE_DIR="${SUBSTORE_RUNTIME_CACHE_DIR:-${DEV_ENV}/cache}"
else
  CACHE_DIR="${SUBSTORE_RUNTIME_CACHE_DIR:-${TMPDIR:-/tmp}/meridian-cache}"
fi
mkdir -p "${CACHE_DIR}"

ZIP_PATH="${CACHE_DIR}/nodejs-mobile-${NODEJS_MOBILE_STAMP}-android.zip"
LIBNODE_DIR="${ROOT_DIR}/android/app/libnode"
ASSETS_DIR="${ROOT_DIR}/android/app/src/main/assets/substore"
SUBSTORE_SRC="${ROOT_DIR}/tool/substore"

[[ -f "${SUBSTORE_SRC}/substore.js" ]] || {
  echo "缺少 ${SUBSTORE_SRC}/substore.js" >&2
  exit 1
}
[[ -f "${SUBSTORE_SRC}/frontend/index.html" ]] || {
  echo "缺少 ${SUBSTORE_SRC}/frontend/index.html" >&2
  exit 1
}

if [[ "${ABI_MODE}" == "arm64" ]]; then
  WANT_ABIS=("arm64-v8a")
elif [[ "${ABI_MODE}" == "x86_64" ]]; then
  WANT_ABIS=("x86_64")
else
  WANT_ABIS=("arm64-v8a" "armeabi-v7a" "x86_64")
fi

# 1. 下载 nodejs-mobile Android 预编译包（已缓存则跳过）
if [[ ! -s "${ZIP_PATH}" ]]; then
  echo "==> 下载 nodejs-mobile ${NODEJS_MOBILE_VERSION} (Android)..."
  TMP_ZIP="${ZIP_PATH}.tmp"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --retry-delay 2 -o "${TMP_ZIP}" "${NODEJS_MOBILE_URL}"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import urllib.request, sys; urllib.request.urlretrieve(sys.argv[1], sys.argv[2])" "${NODEJS_MOBILE_URL}" "${TMP_ZIP}"
  elif command -v python >/dev/null 2>&1; then
    python -c "import urllib.request, sys; urllib.request.urlretrieve(sys.argv[1], sys.argv[2])" "${NODEJS_MOBILE_URL}" "${TMP_ZIP}"
  else
    echo "需要 curl 或 python 以下载 ${NODEJS_MOBILE_URL}" >&2
    exit 1
  fi
  mv -f "${TMP_ZIP}" "${ZIP_PATH}"
fi

# 2. 解压 libnode 头文件与所需架构的 libnode.so
NEED_EXTRACT=0
VERSION_CHANGED=0
if [[ ! -f "${LIBNODE_DIR}/include/node/node.h" ]] || [[ "$(cat "${LIBNODE_DIR}/.version" 2>/dev/null || true)" != "${NODEJS_MOBILE_STAMP}" ]]; then
  NEED_EXTRACT=1
  VERSION_CHANGED=1
fi
for abi in "${WANT_ABIS[@]}"; do
  if [[ ! -f "${LIBNODE_DIR}/bin/${abi}/libnode.so" ]]; then
    NEED_EXTRACT=1
  fi
done

if [[ "${NEED_EXTRACT}" == "1" ]]; then
  if [[ "${VERSION_CHANGED}" == "1" ]]; then
    # 版本切换（例如 4KB 升级为 16KB 对齐版）时清掉旧架构 .so，防止跨 ABI 残留旧库。
    rm -rf "${LIBNODE_DIR}/bin"
  fi
  echo "==> 解压 nodejs-mobile ${NODEJS_MOBILE_STAMP} (${WANT_ABIS[*]}) 到 android/app/libnode/..."
  PYTHON_BIN="$(command -v python3 || command -v python)"
  "${PYTHON_BIN}" - "${ZIP_PATH}" "${LIBNODE_DIR}" "${NODEJS_MOBILE_STAMP}" "${WANT_ABIS[@]}" <<'PY'
import os
import pathlib
import shutil
import sys
import zipfile

zip_path = sys.argv[1]
out_dir = pathlib.Path(sys.argv[2])
version = sys.argv[3]
want_abis = set(sys.argv[4:])

out_dir.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(zip_path) as zf:
    for info in zf.infolist():
        if info.is_dir():
            continue
        name = info.filename
        extract = False
        if name.startswith("include/"):
            extract = True
        elif name.startswith("bin/"):
            parts = name.split("/")
            if len(parts) >= 3 and parts[1] in want_abis and name.endswith(".so"):
                extract = True
        if not extract:
            continue
        dest = out_dir / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        with zf.open(info) as src, open(dest, "wb") as dst:
            shutil.copyfileobj(src, dst)

(out_dir / ".version").write_text(version + "\n", encoding="utf-8")
PY
else
  echo "==> nodejs-mobile ${NODEJS_MOBILE_VERSION} (${WANT_ABIS[*]}) 已就绪"
fi

# 3. 同步 Sub-Store 后端脚本、前端静态资源（排除 .gz 重复包）与兼容引导脚本
BACKEND_VER="$(tr -d '\r\n' < "${SUBSTORE_SRC}/VERSION")"
FRONTEND_VER="$(tr -d '\r\n' < "${SUBSTORE_SRC}/FRONTEND_VERSION")"
BUNDLE_STAMP="${BACKEND_VER}+${FRONTEND_VER}+entry-v3"
CUR_STAMP="$(cat "${ASSETS_DIR}/bundle_stamp.txt" 2>/dev/null || true)"

if [[ "${CUR_STAMP}" != "${BUNDLE_STAMP}" ]] || [[ ! -f "${ASSETS_DIR}/substore.js" ]] || [[ ! -f "${ASSETS_DIR}/android_entry.js" ]] || [[ ! -f "${ASSETS_DIR}/frontend/index.html" ]]; then
  echo "==> 同步 Sub-Store ${BACKEND_VER} + 前端 ${FRONTEND_VER} 到 android/app/src/main/assets/substore/..."
  rm -rf "${ASSETS_DIR}"
  mkdir -p "${ASSETS_DIR}/frontend"
  cp "${SUBSTORE_SRC}/substore.js" "${ASSETS_DIR}/substore.js"
  cp "${SUBSTORE_SRC}/VERSION" "${ASSETS_DIR}/VERSION"
  cp "${SUBSTORE_SRC}/FRONTEND_VERSION" "${ASSETS_DIR}/FRONTEND_VERSION"

  PYTHON_BIN="$(command -v python3 || command -v python)"
  "${PYTHON_BIN}" - "${SUBSTORE_SRC}/frontend" "${ASSETS_DIR}/frontend" <<'PY'
import pathlib
import shutil
import sys

src_root = pathlib.Path(sys.argv[1])
dst_root = pathlib.Path(sys.argv[2])

count = 0
for path in src_root.rglob("*"):
    if not path.is_file():
        continue
    # APK 本身会 DEFLATE 压缩 assets，跳过预压缩 .gz 避免重复占位。
    if path.suffix == ".gz":
        continue
    rel = path.relative_to(src_root)
    target = dst_root / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, target)
    count += 1
print(f"synced {count} frontend files")
PY

  # Node 18.20.4 (nodejs-mobile) 兼容引导层：不改动上游 substore.js，仅在运行期
  # 补齐 Promise.withResolvers / File，并在无 ICU 构建中把正则 \p{Cc} 在内存中
  # 等价映射为控制字符区间 \u0000-\u001F\u007F-\u009F。
  cat > "${ASSETS_DIR}/android_entry.js" <<'JS'
'use strict';

if (typeof Promise.withResolvers !== 'function') {
  Promise.withResolvers = function withResolvers() {
    let resolve;
    let reject;
    const promise = new Promise((res, rej) => {
      resolve = res;
      reject = rej;
    });
    return { promise, resolve, reject };
  };
}

if (typeof globalThis.File === 'undefined') {
  try {
    const buf = require('node:buffer');
    if (buf && buf.File) {
      globalThis.File = buf.File;
    }
  } catch (_) {}
}

// nodejs-mobile 基于 Node 18.20.4，缺少 Node 22.15+ 新增的 zlib.createZstdDecompress。
// Sub-Store v2.44+ 内置的 undici 在初始化 decompress 拦截器时会直接调用
// createZstdDecompress.bind(...)，缺失会导致首次发出的所有 HTTP/HTTPS 请求
// （如保存 GitHub Gist 配置、拉取远程订阅）抛出 Cannot read properties of undefined (reading 'bind')，
// 并使后续请求全部报错 reading 'redirect'。
const zlib = require('node:zlib');
const needsZstdShim = typeof zlib.createZstdDecompress !== 'function';
if (needsZstdShim) {
  zlib.createZstdDecompress = function createZstdDecompressUnsupported() {
    throw new Error(`zstd decompression is not supported on Node ${process.version}`);
  };
}

// 兼容可能缺少 events.addAbortListener 的精简构建。
const events = require('node:events');
if (typeof events.addAbortListener !== 'function') {
  events.addAbortListener = function addAbortListenerPolyfill(signal, listener) {
    if (!signal || typeof signal.addEventListener !== 'function') {
      return { [Symbol.dispose]() {} };
    }
    if (signal.aborted) {
      queueMicrotask(() => listener());
      return { [Symbol.dispose]() {} };
    }
    signal.addEventListener('abort', listener, { once: true });
    return {
      [Symbol.dispose]() {
        signal.removeEventListener('abort', listener);
      },
    };
  };
}

// nodejs-mobile 默认 --with-intl=none（无 ICU），V8 不支持 \p{Cc} 属性转义；
// 同时在缺少 zstd 解压的 Node 18 上，把 undici 默认 Accept-Encoding 去掉 zstd，
// 让 GitHub / Cloudflare 等服务端协商 br / gzip / deflate。
// 所有改写仅在加载 substore.js 的内存阶段完成，不修改磁盘上的上游文件。
let supportsUnicodeProp = true;
try {
  // eslint-disable-next-line no-new
  new RegExp('\\p{Cc}', 'u');
} catch (_) {
  supportsUnicodeProp = false;
}

if (!supportsUnicodeProp || needsZstdShim) {
  const fs = require('node:fs');
  const Module = require('node:module');
  const origJs = Module._extensions['.js'];
  Module._extensions['.js'] = function patchedJsLoader(module, filename) {
    if (filename && filename.endsWith('substore.js')) {
      let content = fs.readFileSync(filename, 'utf8');
      if (!supportsUnicodeProp) {
        content = content.replace(/\\p\{Cc\}/g, '\\u0000-\\u001F\\u007F-\\u009F');
      }
      if (needsZstdShim) {
        content = content.replace(/"br, gzip, deflate, zstd"/g, '"br, gzip, deflate"');
      }
      module._compile(content, filename);
      return;
    }
    return origJs(module, filename);
  };
}

process.on('uncaughtException', (err) => {
  console.error('[meridian-substore] uncaughtException:', err && err.stack ? err.stack : err);
});

process.on('unhandledRejection', (reason) => {
  console.error('[meridian-substore] unhandledRejection:', reason && reason.stack ? reason.stack : reason);
});

if (process.env.SUB_STORE_DATA_BASE_PATH) {
  try {
    process.chdir(process.env.SUB_STORE_DATA_BASE_PATH);
  } catch (_) {}
}

console.log('[meridian-substore] Node', process.version, 'starting Sub-Store backend...');
require('./substore.js');
JS

  printf '%s\n' "${BUNDLE_STAMP}" > "${ASSETS_DIR}/bundle_stamp.txt"
else
  echo "==> Android Sub-Store 资源 (${BUNDLE_STAMP}) 已就绪"
fi
