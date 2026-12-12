#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
SING_BOX_VERSION="1.14.6"

BUILD_TAGS="with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,badlinkname,tfogo_checklinkname0"
# Android 客户端不需要服务端 ACME 证书签发与 DHCP 服务，去掉可进一步缩小 libgojni.so。
ANDROID_BUILD_TAGS="with_gvisor,with_quic,with_wireguard,with_utls,with_clash_api,badlinkname,tfogo_checklinkname0"
LDFLAGS="-X github.com/sagernet/sing-box/constant.Version=${SING_BOX_VERSION} -X runtime.godebugDefault=multipathtcp=0,tlssha1=1 -checklinkname=0 -s -w"

TARGET="${1:-host}"

detect_host() {
  case "$(uname -s)" in
    Darwin) echo "macos" ;;
    Linux)  echo "linux" ;;
    MINGW*|MSYS*|CYGWIN*) echo "windows" ;;
    *) echo "unknown" ;;
  esac
}

if [[ "${TARGET}" == "host" ]]; then
  TARGET="$(detect_host)"
fi

cd "${CORE_DIR}"

case "${TARGET}" in
  macos)
    OUT_DIR="${ROOT_DIR}/native/macos"
    mkdir -p "${OUT_DIR}"
    echo "==> Building embedded sing-box ${SING_BOX_VERSION} FFI library for macOS..."
    CGO_ENABLED=1 go build -mod=mod -trimpath \
      -buildmode=c-shared \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS}" \
      -o "${OUT_DIR}/libboxcore.dylib" \
      ./cmd/ffi
    echo "==> Built ${OUT_DIR}/libboxcore.dylib"
    echo "==> Building privileged TUN helper for macOS..."
    CGO_ENABLED=1 go build -mod=mod -trimpath \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS}" \
      -o "${OUT_DIR}/meridian-tun-helper" \
      ./cmd/tunhelper
    chmod 755 "${OUT_DIR}/meridian-tun-helper"
    echo "==> Built ${OUT_DIR}/meridian-tun-helper"
    ;;

  linux)
    OUT_DIR="${ROOT_DIR}/native/linux"
    mkdir -p "${OUT_DIR}"
    echo "==> Building embedded sing-box ${SING_BOX_VERSION} FFI library for Linux..."
    CGO_ENABLED=1 go build -mod=mod -trimpath \
      -buildmode=c-shared \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS}" \
      -o "${OUT_DIR}/libboxcore.so" \
      ./cmd/ffi
    echo "==> Built ${OUT_DIR}/libboxcore.so"
    ;;

  windows)
    OUT_DIR="${ROOT_DIR}/native/windows"
    mkdir -p "${OUT_DIR}"
    echo "==> Building embedded sing-box ${SING_BOX_VERSION} FFI library for Windows..."
    CGO_ENABLED=1 go build -mod=mod -trimpath \
      -buildmode=c-shared \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS}" \
      -o "${OUT_DIR}/boxcore.dll" \
      ./cmd/ffi
    echo "==> Built ${OUT_DIR}/boxcore.dll"
    # 提权 TUN 助手：普通用户启动 TUN 时由 GUI 通过 ShellExecuteW(runas)
    # 拉起。-H=windowsgui 让它是 GUI 子系统程序，UAC 启动时不会闪黑框。
    echo "==> Building privileged TUN helper for Windows..."
    CGO_ENABLED=1 go build -mod=mod -trimpath \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS} -H=windowsgui" \
      -o "${OUT_DIR}/meridian-tun-helper.exe" \
      ./cmd/tunhelper
    echo "==> Built ${OUT_DIR}/meridian-tun-helper.exe"
    ;;

  android)
    OUT_DIR="${ROOT_DIR}/android/app/libs"
    mkdir -p "${OUT_DIR}"
    export PATH="${PATH}:$(go env GOPATH)/bin:${HOME}/go/bin"
    # Let gomobile pick the newest compatible side-by-side NDK under ANDROID_HOME.
    # A stale ANDROID_NDK_HOME (e.g. a Homebrew placeholder) breaks detection.
    unset ANDROID_NDK_HOME
    # 支持通过第二个参数（或 ANDROID_ABIS）限定编译架构：
    #   bash scripts/build_core.sh android --arm64  -> 仅 arm64-v8a（本机调试推荐）
    #   bash scripts/build_core.sh android          -> arm64-v8a + armeabi-v7a + x86_64（发版分架构用）
    ABI_ARG="${2:-${ANDROID_ABIS:-all}}"
    case "${ABI_ARG}" in
      arm64|--arm64|arm64-v8a)
        GOMOBILE_TARGET="android/arm64"
        ;;
      x86_64|--x86_64|amd64)
        GOMOBILE_TARGET="android/amd64"
        ;;
      all|--all|"")
        GOMOBILE_TARGET="android/arm64,android/arm,android/amd64"
        ;;
      *)
        GOMOBILE_TARGET="${ABI_ARG}"
        ;;
    esac
    echo "==> Building gomobile AAR (${GOMOBILE_TARGET}) for Android VpnService..."
    # Android c-shared 模式下 /proc/self/auxv 不可读，上游 golang.org/x/sys/cpu 会直接
    # 执行 MRS ID_AA64ISAR0_EL1 (0xd5380600)，在 x86_64 模拟器的 Berberis ARM64 转译层下
    # 触发 SIGILL 闪退。用临时 GOWORK replace 替换 cpu_linux_arm64.go：优先读 /proc/cpuinfo，
    # 在 Android 上跳过裸 MRS，不影响 core/go.mod 与桌面构建。
    go mod download golang.org/x/sys
    XSYS_DIR="$(go list -m -f '{{.Dir}}' golang.org/x/sys)"
    PATCH_SRC="${ROOT_DIR}/scripts/patches/xsys_cpu_linux_arm64.go"
    WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/meridian-android-gowork-XXXXXX")"
    trap 'rm -rf "${WORK_TMP}"' EXIT
    cp -R "${XSYS_DIR}" "${WORK_TMP}/xsys"
    chmod -R u+w "${WORK_TMP}/xsys"
    cp "${PATCH_SRC}" "${WORK_TMP}/xsys/cpu/cpu_linux_arm64.go"
    if command -v cygpath >/dev/null 2>&1; then
      CORE_WORK_PATH="$(cygpath -w "${CORE_DIR}")"
      XSYS_WORK_PATH="$(cygpath -w "${WORK_TMP}/xsys")"
      GOWORK_PATH="$(cygpath -w "${WORK_TMP}/go.work")"
    else
      CORE_WORK_PATH="${CORE_DIR}"
      XSYS_WORK_PATH="${WORK_TMP}/xsys"
      GOWORK_PATH="${WORK_TMP}/go.work"
    fi
    GOWORK="${GOWORK_PATH}" go work init "${CORE_WORK_PATH}"
    GOWORK="${GOWORK_PATH}" go work edit -replace="golang.org/x/sys=${XSYS_WORK_PATH}"
    GOWORK="${GOWORK_PATH}" \
      gomobile bind -v -target="${GOMOBILE_TARGET}" -androidapi 24 \
        -tags "${ANDROID_BUILD_TAGS}" \
        -ldflags "${LDFLAGS}" \
        -o "${OUT_DIR}/boxcore.aar" \
        ./mobile
    rm -rf "${WORK_TMP}"
    trap - EXIT
    echo "==> Built ${OUT_DIR}/boxcore.aar"
    ;;

  ios)
    OUT_DIR="${ROOT_DIR}/ios/Frameworks"
    mkdir -p "${OUT_DIR}"
    export PATH="${PATH}:$(go env GOPATH)/bin:${HOME}/go/bin"
    echo "==> Building gomobile XCFramework for iOS NetworkExtension..."
    gomobile bind -v -target=ios \
      -tags "${BUILD_TAGS}" \
      -ldflags "${LDFLAGS}" \
      -o "${OUT_DIR}/Boxcore.xcframework" \
      ./mobile
    # gomobile emits classic (Versioned) framework bundles with an empty
    # framework Info.plist. iOS requires shallow bundles with a valid plist.
    for fw in "${OUT_DIR}"/Boxcore.xcframework/*/Boxcore.framework; do
      if [ -d "${fw}/Versions/A" ]; then
        rm -f "${fw}/Boxcore" "${fw}/Headers" "${fw}/Modules" "${fw}/Resources"
        cp -R "${fw}/Versions/A/." "${fw}/"
        rm -rf "${fw}/Versions"
      fi
      if [ -f "${fw}/Resources/Info.plist" ]; then
        mv "${fw}/Resources/Info.plist" "${fw}/Info.plist"
      fi
      /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string dev.meridian.singbox.Boxcore" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :CFBundleName string Boxcore" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Boxcore" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string FMWK" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string ${SING_BOX_VERSION}" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 1" "${fw}/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :MinimumOSVersion string 15.0" "${fw}/Info.plist" 2>/dev/null || true
    done
    echo "==> Built ${OUT_DIR}/Boxcore.xcframework"
    ;;

  *)
    echo "Usage: $0 [host|macos|linux|windows|android|ios]"
    exit 1
    ;;
esac
