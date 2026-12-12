#!/usr/bin/env bash
set -euo pipefail

# 构建 Meridian Android 包。
#
# 本机没有完整下载 Gradle 发行版时，网络 SSL 会中断导致
# `flutter build apk` 卡在下载 gradle-8.14-all.zip。这里改为复用
# E:\MyDevEnv\.gradle 下已解压的 gradle-8.14.4-bin，配合
# android/gradle/wrapper 里的 distributionUrl 即可离线构建。
#
# 用法：
#   bash scripts/build_android.sh                  # 本机真机调试：仅编译 arm64-v8a debug APK
#   bash scripts/build_android.sh --release        # 本机真机调试：仅编译 arm64-v8a release APK
#   bash scripts/build_android.sh --release --x86_64    # 本机 x86_64 模拟器调试 APK
#   bash scripts/build_android.sh --release --all-abis  # 分架构出包（arm64-v8a / armeabi-v7a / x86_64）
#   bash scripts/build_android.sh --release --universal # 通用单包（含全架构）
#   bash scripts/build_android.sh --aab            # release AAB（上架用）
#
# 环境变量可覆盖：
#   GRADLE_USER_HOME  Android SDK  JAVA_HOME  FLUTTER_BIN

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV_ENV="${MERDIAN_DEV_ENV:-/e/MyDevEnv}"

BUILD_MODE="debug"
OUTPUT_AAB=0
ABI_MODE="arm64" # 默认本机只编译 arm64-v8a，速度更快且包体最小

for arg in "$@"; do
  case "$arg" in
    --release) BUILD_MODE="release" ;;
    --debug)   BUILD_MODE="debug" ;;
    --aab)     BUILD_MODE="release"; OUTPUT_AAB=1 ;;
    --arm64)   ABI_MODE="arm64" ;;
    --x86_64)  ABI_MODE="x86_64" ;;
    --all-abis|--split-per-abi) ABI_MODE="split" ;;
    --universal) ABI_MODE="universal" ;;
    -h|--help)
      sed -n '/^# 构建 Meridian Android 包/,/^#   GRADLE_USER_HOME/p' \
        "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "未知参数: $arg" >&2; exit 1 ;;
  esac
done

log() { printf '\n==> %s\n' "$*"; }

# Gradle 缓存：复用 MyDevEnv 里已解压的发行版与依赖缓存
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-${DEV_ENV}/.gradle}"

# Android SDK
export ANDROID_HOME="${ANDROID_HOME:-${DEV_ENV}/Android/Sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME}}"

# Flutter
if ! command -v flutter >/dev/null 2>&1; then
  for candidate in "${FLUTTER_BIN}" "${DEV_ENV}/flutter/bin"; do
    if [[ -n "${candidate}" && -d "${candidate}" ]]; then
      export PATH="${candidate}:${PATH}"
      break
    fi
  done
fi
command -v flutter >/dev/null 2>&1 || {
  echo "找不到 flutter，请设置 FLUTTER_BIN" >&2
  exit 1
}

# JDK：Gradle 需要 JDK，优先用系统 java，否则找 Android Studio 自带 JBR
if [[ -z "${JAVA_HOME:-}" ]]; then
  if command -v java >/dev/null 2>&1; then
    JAVA_BIN="$(readlink -f "$(command -v java)" 2>/dev/null || command -v java)"
    JAVA_HOME="$(cd "$(dirname "${JAVA_BIN}")/.." && pwd -W 2>/dev/null \
      || cd "$(dirname "${JAVA_BIN}")/.." && pwd)"
  elif [[ -d "${DEV_ENV}/../Applications/Scoop/apps/android-studio/current/jbr" ]]; then
    JAVA_HOME="${DEV_ENV}/../Applications/Scoop/apps/android-studio/current/jbr"
  fi
fi
if [[ -n "${JAVA_HOME:-}" ]]; then
  export JAVA_HOME
fi

# 把 SDK 路径钉进 local.properties。
#
# Flutter 每次构建都会重写这个文件，并用它自己探测到的 SDK 覆盖掉
# 环境变量。本机 C 盘有个不完整的 SDK（缺 NDK），一旦被写进去，
# Gradle 就会去联网下载 NDK 而不是用 E 盘现成的，白白多等几分钟。
SDK_WIN_PATH="$(cygpath -w "${ANDROID_HOME}" 2>/dev/null || printf '%s' "${ANDROID_HOME}")"
FLUTTER_WIN_PATH="$(cygpath -w "$(dirname "$(command -v flutter)")/.." 2>/dev/null || true)"
LOCAL_PROPS="${ROOT_DIR}/android/local.properties"
{
  printf 'sdk.dir=%s\n' "${SDK_WIN_PATH//\\/\\\\}"
  if [[ -n "${FLUTTER_WIN_PATH}" ]]; then
    printf 'flutter.sdk=%s\n' "${FLUTTER_WIN_PATH//\\/\\\\}"
  fi
} > "${LOCAL_PROPS}"

# 检查 NDK 完整性。
#
# 中断过的 NDK 下载会留下一个空目录，Gradle 直到配置阶段才报
# "did not have a source.properties file"，白等一轮。这里提前发现。
if [[ -d "${ANDROID_HOME}/ndk" ]]; then
  while IFS= read -r ndk_dir; do
    if [[ -d "${ndk_dir}" && ! -f "${ndk_dir}/source.properties" ]]; then
      warn "NDK 目录不完整: ${ndk_dir}"
      warn "  缺少 source.properties，可能是下载中断留下的。"
      warn "  删除该目录后重跑即可。"
      die "已中止构建，避免 Gradle 在配置阶段失败"
    fi
  done < <(find "${ANDROID_HOME}/ndk" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
fi

log "Gradle 用户目录: ${GRADLE_USER_HOME}"
log "Android SDK:     ${ANDROID_HOME}"
log "JAVA_HOME:       ${JAVA_HOME:-(系统默认)}"

# 校验本地 Gradle 发行版是否就绪，避免又卡在联网下载
DIST_VERSION="$(grep -oP 'gradle-\K[0-9.]+(?=-(all|bin)\.zip)' \
  "${ROOT_DIR}/android/gradle/wrapper/gradle-wrapper.properties" || true)"
if [[ -n "${DIST_VERSION}" ]]; then
  if ! find "${GRADLE_USER_HOME}/wrapper/dists" -maxdepth 3 \
      -type d -name "gradle-${DIST_VERSION}" 2>/dev/null | grep -q .; then
    echo "警告: 未在 ${GRADLE_USER_HOME}/wrapper/dists 找到 gradle-${DIST_VERSION}" >&2
    echo "      构建可能尝试联网下载并失败。" >&2
  fi
fi

cd "${ROOT_DIR}"

# 准备 Android 内嵌 Sub-Store 完整后端（nodejs-mobile + substore.js + 前端）。
# 传入 --skip-substore 或 SKIP_ANDROID_SUBSTORE=1 可跳过（仅做纯核心调试时用）。
if [[ "${SKIP_ANDROID_SUBSTORE:-0}" != "1" ]]; then
  if [[ "${ABI_MODE}" == "arm64" ]]; then
    bash "${ROOT_DIR}/scripts/fetch_android_substore_runtime.sh" --arm64
  elif [[ "${ABI_MODE}" == "x86_64" ]]; then
    bash "${ROOT_DIR}/scripts/fetch_android_substore_runtime.sh" --x86_64
  else
    bash "${ROOT_DIR}/scripts/fetch_android_substore_runtime.sh" --all
  fi
fi

APK_DIR="${ROOT_DIR}/build/app/outputs/flutter-apk"
ARTIFACTS=()

if [[ "${OUTPUT_AAB}" == "1" ]]; then
  log "构建 release AAB"
  flutter build appbundle --release
  ARTIFACTS+=("${ROOT_DIR}/build/app/outputs/bundle/release/app-release.aab")
elif [[ "${ABI_MODE}" == "split" ]]; then
  log "分架构构建 ${BUILD_MODE} APK (arm64-v8a / armeabi-v7a / x86_64)"
  flutter build apk --"${BUILD_MODE}" --split-per-abi
  for abi in arm64-v8a armeabi-v7a x86_64; do
    f="${APK_DIR}/app-${abi}-${BUILD_MODE}.apk"
    [[ -f "${f}" ]] && ARTIFACTS+=("${f}")
  done
elif [[ "${ABI_MODE}" == "arm64" ]]; then
  log "本机单架构构建 ${BUILD_MODE} APK (arm64-v8a)"
  flutter build apk --"${BUILD_MODE}" --split-per-abi --target-platform android-arm64
  ARTIFACTS+=("${APK_DIR}/app-arm64-v8a-${BUILD_MODE}.apk")
elif [[ "${ABI_MODE}" == "x86_64" ]]; then
  log "本机模拟器单架构构建 ${BUILD_MODE} APK (x86_64)"
  flutter build apk --"${BUILD_MODE}" --split-per-abi --target-platform android-x64
  ARTIFACTS+=("${APK_DIR}/app-x86_64-${BUILD_MODE}.apk")
else
  log "通用单包构建 ${BUILD_MODE} APK"
  flutter build apk --"${BUILD_MODE}"
  ARTIFACTS+=("${APK_DIR}/app-${BUILD_MODE}.apk")
fi

if [[ "${#ARTIFACTS[@]}" -gt 0 ]]; then
  log "构建完成"
  for artifact in "${ARTIFACTS[@]}"; do
    if [[ -f "${artifact}" ]]; then
      SIZE="$(du -h "${artifact}" | cut -f1)"
      printf '  产物: %s\n  体积: %s\n' "${artifact}" "${SIZE}"
    fi
  done
else
  echo "构建结束但未找到产物" >&2
  exit 1
fi
