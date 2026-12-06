#!/usr/bin/env bash
set -euo pipefail

# Package Meridian for Windows.
# - Always produces a portable zip under dist/windows.
# - Optionally builds the embedded FFI core when Go + MinGW are available.
# - Optionally builds MSI/EXE installers when WiX/Inno Setup are available.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist/windows"
STAGE_DIR="${DIST_DIR}/Meridian-windows-x64-portable"
RELEASE_DIR="${ROOT_DIR}/build/windows/x64/runner/Release"
SING_BOX_VERSION="1.14.6"
ARCHIVE="Meridian-windows-x64-portable.zip"

BUILD_CORE="auto"
STRICT_CORE=0
SKIP_INSTALLERS=0
SING_BOX_EXE="${SING_BOX_EXE:-}"
FLUTTER_BIN="${FLUTTER_BIN:-}"
WITH_SUBSTORE="auto"
NODE_EXE="${NODE_EXE:-}"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\n[warn] %s\n' "$*" >&2; }
die()  { printf '\n[error] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage: bash scripts/package_windows.sh [options]

Options:
  --with-core          Build native/windows/boxcore.dll when Go + MinGW exist.
  --skip-core          Never build the embedded FFI core.
  --require-core       Fail unless boxcore.dll is available or built.
  --skip-installers    Skip WiX/Inno Setup installer generation.
  --out-dir DIR        Override dist/windows output directory.
  --sing-box-exe FILE  Bundle an external sing-box.exe into the portable folder.
  --with-substore      Bundle the embedded Sub-Store runtime (node.exe +
                       tool/substore) so the built-in Sub-Store panel works.
  -h, --help           Show this help.

Environment:
  FLUTTER_BIN      Directory containing flutter (auto-detected on this machine).
  SING_BOX_EXE     Same as --sing-box-exe.
  ISCC             Path to Inno Setup 6 ISCC.exe.
  WIX_BIN          Directory containing WiX v3 heat.exe/candle.exe/light.exe.
  NODE_EXE         Path to a portable node.exe to bundle for Sub-Store.

Notes:
  This script never asks for or stores deployment passwords. The OpenWrt
  deploy_settings.json remains a local-only runtime file.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-core)     BUILD_CORE=1; shift ;;
    --skip-core)     BUILD_CORE=0; shift ;;
    --require-core)  BUILD_CORE=1; STRICT_CORE=1; shift ;;
    --skip-installers) SKIP_INSTALLERS=1; shift ;;
    --out-dir)       DIST_DIR="$2"; shift 2 ;;
    --sing-box-exe)  SING_BOX_EXE="$2"; shift 2 ;;
    --with-substore) WITH_SUBSTORE=1; shift ;;
    --skip-substore) WITH_SUBSTORE=0; shift ;;
    -h|--help)       usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

STAGE_DIR="${DIST_DIR}/Meridian-windows-x64-portable"
ARCHIVE_PATH="${DIST_DIR}/${ARCHIVE}"

ensure_flutter_path() {
  if command -v flutter >/dev/null 2>&1; then return 0; fi
  local candidates=(
    "${FLUTTER_BIN}"
    "${HOME}/flutter/bin"
    "/e/MyDevEnv/flutter/bin"
    "/c/flutter/bin"
    "/c/src/flutter/bin"
  )
  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -n "${candidate}" && -d "${candidate}" ]]; then
      export PATH="${candidate}:${PATH}"
      command -v flutter >/dev/null 2>&1 && return 0
    fi
  done
  die "Flutter not found. Install Flutter 3.38.4 or set FLUTTER_BIN=/path/to/flutter/bin"
}

to_win_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  else
    printf '%s' "$1" | sed -E 's#^/([a-zA-Z])/#\1:/#'
  fi
}

PS_EXE="$(command -v powershell.exe || command -v pwsh || true)"
[[ -n "${PS_EXE}" ]] || die "PowerShell is required to create the zip archive"

ensure_flutter_path

ensure_go_path() {
  if command -v go >/dev/null 2>&1; then return 0; fi
  local candidates=(
    "/c/Program Files/Go/bin"
    "${HOME}/go/bin"
    "/usr/local/go/bin"
  )
  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -n "${candidate}" && -x "${candidate}/go" ]]; then
      export PATH="${candidate}:${PATH}"
      return 0
    fi
  done
  return 0
}
ensure_go_path

ensure_mingw_path() {
  if command -v gcc >/dev/null 2>&1; then return 0; fi
  local candidates=(
    "${HOME}/AppData/Local/Microsoft/WinGet/Packages/BrechtSanders.WinLibs.POSIX.UCRT_"*/mingw64/bin
    "${HOME}/AppData/Local/Microsoft/WinGet/Packages/BrechtSanders.WinLibs.MCF.UCRT_"*/mingw64/bin
    "/c/Program Files/mingw64/bin"
    "/c/mingw64/bin"
  )
  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -n "${candidate}" && -x "${candidate}/gcc" ]]; then
      export PATH="${candidate}:${PATH}"
      return 0
    fi
  done
  return 0
}
ensure_mingw_path

mkdir -p "${DIST_DIR}" "${STAGE_DIR}"
rm -rf "${STAGE_DIR:?}/"*
mkdir -p "${STAGE_DIR}"

log "Flutter version"
flutter --version

CORE_DLL="${ROOT_DIR}/native/windows/boxcore.dll"
CORE_MODE="none"

if [[ "${BUILD_CORE}" != "0" ]]; then
  if ! command -v go >/dev/null 2>&1; then
    if [[ "${STRICT_CORE}" == "1" ]]; then
      die "--require-core was set but Go is not installed"
    fi
    warn "Go not found; skipping embedded FFI core. Portable package can still use an external sing-box.exe."
  elif ! command -v gcc >/dev/null 2>&1; then
    if [[ "${STRICT_CORE}" == "1" ]]; then
      die "--require-core was set but MinGW gcc is not installed"
    fi
    warn "MinGW gcc not found; skipping embedded FFI core. CI installs MinGW automatically."
  else
    log "Building embedded sing-box ${SING_BOX_VERSION} FFI core"
    bash "${ROOT_DIR}/scripts/build_core.sh" windows
  fi
fi

log "Fetching Dart dependencies"
flutter pub get

log "Building Windows release"
flutter build windows --release
[[ -d "${RELEASE_DIR}" ]] || die "Flutter build output missing: ${RELEASE_DIR}"

log "Staging portable package"
cp -R "${RELEASE_DIR}/." "${STAGE_DIR}/"

if [[ -f "${CORE_DLL}" ]]; then
  cp "${CORE_DLL}" "${STAGE_DIR}/boxcore.dll"
  CORE_MODE="embedded FFI (boxcore.dll built from Go source)"
elif [[ -f "${RELEASE_DIR}/boxcore.dll" ]]; then
  CORE_MODE="embedded FFI (boxcore.dll from Flutter release)"
else
  warn "No boxcore.dll in package. Copy one next to Meridian.exe or bundle sing-box.exe and select external process mode."
fi

EXTERNAL_SOURCE=""
if [[ -n "${SING_BOX_EXE}" && -f "${SING_BOX_EXE}" ]]; then
  EXTERNAL_SOURCE="${SING_BOX_EXE}"
elif [[ -f "${ROOT_DIR}/native/windows/sing-box.exe" ]]; then
  EXTERNAL_SOURCE="${ROOT_DIR}/native/windows/sing-box.exe"
elif [[ -f "${RELEASE_DIR}/sing-box.exe" ]]; then
  EXTERNAL_SOURCE="${RELEASE_DIR}/sing-box.exe"
fi

if [[ -n "${EXTERNAL_SOURCE}" ]]; then
  cp "${EXTERNAL_SOURCE}" "${STAGE_DIR}/sing-box.exe"
  if [[ "${CORE_MODE}" == "none" ]]; then
    CORE_MODE="external process (sing-box.exe)"
  else
    CORE_MODE="${CORE_MODE}; external process (sing-box.exe)"
  fi
fi

SUBSTORE_MODE="none"
SUBSTORE_SRC="${ROOT_DIR}/tool/substore"
if [[ "${WITH_SUBSTORE}" == "auto" ]]; then
  if [[ -f "${SUBSTORE_SRC}/substore.js" && -f "${SUBSTORE_SRC}/frontend/index.html" ]]; then
    WITH_SUBSTORE=1
  else
    WITH_SUBSTORE=0
  fi
fi
if [[ "${WITH_SUBSTORE}" == "1" ]]; then
  [[ -f "${SUBSTORE_SRC}/substore.js" ]] || die "--with-substore set but ${SUBSTORE_SRC}/substore.js is missing"
  [[ -d "${SUBSTORE_SRC}/frontend" ]] || die "--with-substore set but ${SUBSTORE_SRC}/frontend is missing"
  SUBSTORE_STAGE="${STAGE_DIR}/substore"
  mkdir -p "${SUBSTORE_STAGE}/frontend"
  cp "${SUBSTORE_SRC}/substore.js" "${SUBSTORE_STAGE}/substore.js"
  cp -R "${SUBSTORE_SRC}/frontend/." "${SUBSTORE_STAGE}/frontend/"
  # Locate a portable node.exe to bundle next to substore.js.
  BUNDLED_NODE=""
  if [[ -n "${NODE_EXE}" && -f "${NODE_EXE}" ]]; then
    BUNDLED_NODE="${NODE_EXE}"
  elif command -v node >/dev/null 2>&1; then
    BUNDLED_NODE="$(command -v node)"
  elif [[ -f "/c/Program Files/nodejs/node.exe" ]]; then
    BUNDLED_NODE="/c/Program Files/nodejs/node.exe"
  elif [[ -f "${ROOT_DIR}/tool/substore/node.exe" ]]; then
    BUNDLED_NODE="${ROOT_DIR}/tool/substore/node.exe"
  fi
  if [[ -n "${BUNDLED_NODE}" && -f "${BUNDLED_NODE}" ]]; then
    cp "${BUNDLED_NODE}" "${SUBSTORE_STAGE}/node.exe"
    SUBSTORE_MODE="embedded (node.exe + Sub-Store $(cat "${SUBSTORE_SRC}/VERSION" 2>/dev/null || echo unknown))"
  else
    warn "Sub-Store bundled without node.exe. Place node.exe in ${SUBSTORE_STAGE} or set NODE_EXE=/path/to/node.exe."
    SUBSTORE_MODE="assets only (node.exe missing)"
  fi
fi
cat > "${STAGE_DIR}/PORTABLE_README.txt" <<'README'
Meridian Windows portable package
=================================

1. Run Meridian.exe from this folder.
2. Core options:
   - Embedded FFI: keep boxcore.dll next to Meridian.exe.
   - External process: keep sing-box.exe next to Meridian.exe and choose
     "external process" in Settings -> Engine driver.
3. Sub-Store: the embedded Sub-Store panel (node.exe + substore.js + frontend)
   lives in the substore/ subfolder. Open Settings -> Sub-Store to start it;
   the panel is served on http://127.0.0.1:3001 by default.
4. Deployment passwords are not stored in this package. OpenWrt deploy
   settings remain in the local deploy_settings.json on the host machine.
5. To reproduce installers, run this build on CI where Go/MinGW, WiX v3 and
   Inno Setup 6 are available, or use scripts/package_windows.sh with those
   tools installed.
README

log "Creating portable zip"
WIN_STAGE="$(to_win_path "${STAGE_DIR}")"
WIN_ARCHIVE="$(to_win_path "${ARCHIVE_PATH}")"
"${PS_EXE}" -NoProfile -Command "Compress-Archive -Path '${WIN_STAGE}\\*' -DestinationPath '${WIN_ARCHIVE}' -Force"
[[ -f "${ARCHIVE_PATH}" ]] || die "Compress-Archive did not create ${ARCHIVE_PATH}"

if [[ "${SKIP_INSTALLERS}" == "0" ]]; then
  ISCC_BIN="${ISCC:-}"
  if [[ -z "${ISCC_BIN}" ]] && command -v ISCC >/dev/null 2>&1; then
    ISCC_BIN="$(command -v ISCC)"
  fi
  if [[ -z "${ISCC_BIN}" ]]; then
    for candidate in \
      "/c/Program Files (x86)/Inno Setup 6/ISCC.exe" \
      "/c/Program Files/Inno Setup 6/ISCC.exe" \
      "${HOME}/AppData/Local/Programs/Inno Setup 6/ISCC.exe"; do
      if [[ -f "${candidate}" ]]; then ISCC_BIN="${candidate}"; break; fi
    done
  fi
  if [[ -n "${ISCC_BIN}" && -f "${ISCC_BIN}" ]]; then
    log "Building Inno Setup EXE installer"
    "${ISCC_BIN}" "/DSourceDir=${WIN_STAGE}" "${ROOT_DIR}/windows/packaging/Meridian.iss"
    cp "${ROOT_DIR}/build/windows/installer/Meridian-setup.exe" "${DIST_DIR}/"
  else
    warn "Inno Setup 6 not found; skipped Meridian-setup.exe"
  fi

  WIX_BIN_DIR="${WIX_BIN:-}"
  if [[ -z "${WIX_BIN_DIR}" ]]; then
    for candidate in \
      "/c/Program Files (x86)/WiX Toolset v3.14/bin" \
      "/c/Program Files (x86)/WiX Toolset v3.11/bin" \
      "/c/Program Files/WiX Toolset v3.14/bin"; do
      if [[ -f "${candidate}/heat.exe" ]]; then WIX_BIN_DIR="${candidate}"; break; fi
    done
  fi
  if [[ -n "${WIX_BIN_DIR}" && -f "${WIX_BIN_DIR}/heat.exe" ]]; then
    log "Building WiX MSI installer"
    mkdir -p "${ROOT_DIR}/build/windows/wix-obj"
    "${WIX_BIN_DIR}/heat.exe" dir "${RELEASE_DIR}" -dr INSTALLFOLDER -cg ProductComponents \
      -srd -sfrag -gg -g1 -var var.SourceDir \
      -out "${ROOT_DIR}/build/windows/harvest.wxs"
    "${WIX_BIN_DIR}/candle.exe" "-dSourceDir=${RELEASE_DIR}" \
      "${ROOT_DIR}/windows/packaging/Meridian.wxs" \
      "${ROOT_DIR}/build/windows/harvest.wxs" \
      -out "${ROOT_DIR}/build/windows/wix-obj/"
    "${WIX_BIN_DIR}/light.exe" -out "${ROOT_DIR}/Meridian-windows-x64.msi" \
      "${ROOT_DIR}"/build/windows/wix-obj/*.wixobj -ext WixUIExtension
    cp "${ROOT_DIR}/Meridian-windows-x64.msi" "${DIST_DIR}/"
  else
    warn "WiX v3 not found; skipped Meridian-windows-x64.msi"
  fi
else
  warn "Installer generation skipped by --skip-installers"
fi

log "Writing manifest"
COMMIT="$(git -C "${ROOT_DIR}" rev-parse --short HEAD 2>/dev/null || printf 'unknown')"
{
  printf 'Meridian Windows package\n'
  printf 'generated: %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
  printf 'commit: %s\n' "${COMMIT}"
  printf 'flutter: %s\n' "$(flutter --version | head -n 1)"
  printf 'sing-box target version: %s\n' "${SING_BOX_VERSION}"
  printf 'core mode: %s\n' "${CORE_MODE}"
  printf 'sub-store: %s\n' "${SUBSTORE_MODE}"
  printf 'portable archive: %s\n' "${ARCHIVE}"
  printf 'installers: WiX/Inno Setup built only when available on this host\n'
} > "${DIST_DIR}/manifest.txt"

log "Package complete"
printf '  portable: %s\n' "${ARCHIVE_PATH}"
printf '  staged:   %s\n' "${STAGE_DIR}"
printf '  core:     %s\n' "${CORE_MODE}"
if [[ -f "${DIST_DIR}/Meridian-setup.exe" ]]; then printf '  installer: %s\n' "${DIST_DIR}/Meridian-setup.exe"; fi
if [[ -f "${DIST_DIR}/Meridian-windows-x64.msi" ]]; then printf '  installer: %s\n' "${DIST_DIR}/Meridian-windows-x64.msi"; fi
