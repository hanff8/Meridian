#!/usr/bin/env bash
set -euo pipefail

# 推送后自动打包。
#
# 为什么要有这个脚本：用户要求「每次推送后都打包」。手工按顺序执行时有两件事
# 最容易漏：
#   1) Android 的 boxcore.aar 预处理 —— 缺这个文件 build_android.sh 直接失败，
#      而报错要到 Gradle 阶段才出现，白等几分钟；
#   2) 判断这次提交到底要不要打包 —— 纯文档提交不该拖一轮几十分钟的构建。
# 把「干净检查 → fetch → 是否要推 → 是否有代码变更 → push → 打包 → 产物校验」
# 收进一条命令，人只需要跑它。
#
# 用法：
#   bash scripts/push_and_package.sh                     # 默认：Windows + Android
#   bash scripts/push_and_package.sh --windows-only
#   bash scripts/push_and_package.sh --android-only
#   bash scripts/push_and_package.sh --force             # 无新提交/仅文档也打包
#   bash scripts/push_and_package.sh --dry-run           # 只打印步骤，不执行
#
# 本脚本绝不 force-push，也不自动 merge/rebase；分叉或落后一律中止交给人处理。

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

TARGET="all"
FORCE=0
DRY_RUN=0
BRANCH=""

DIST_WINDOWS="${ROOT_DIR}/dist/windows"
DIST_ANDROID="${ROOT_DIR}/dist/android"
WINDOWS_ZIP="${DIST_WINDOWS}/Meridian-windows-x64-portable.zip"
WINDOWS_SETUP="${DIST_WINDOWS}/Meridian-setup.exe"
WINDOWS_MSI="${DIST_WINDOWS}/Meridian-windows-x64.msi"
WINDOWS_MANIFEST="${DIST_WINDOWS}/manifest.txt"
ANDROID_APK="${DIST_ANDROID}/Meridian-android-release.apk"
ANDROID_APK_BUILD="${ROOT_DIR}/build/app/outputs/flutter-apk/app-release.apk"
ANDROID_AAR="${ROOT_DIR}/android/app/libs/boxcore.aar"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\n[warn] %s\n' "$*" >&2; }
die()  { printf '\n[error] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage: bash scripts/push_and_package.sh [options]

推送当前分支后按需打包。工作区必须干净（产物要和 commit 对得上）。

Options:
  --windows-only      只打 Windows（portable zip + setup.exe + msi）
  --android-only      只打 Android（release APK）
  --all               两者都打（默认）
  --force             即使没有新提交、或只有文档变更，也照样打包
  --branch NAME       指定要推送的分支，默认当前分支（主检出为 main）
  --dry-run           只打印将要执行的步骤，不执行任何有副作用的命令
  -h, --help          显示本帮助

打包规则:
  * 纯文档提交（*.md、docs/**、LICENSE、.gitignore 等）只 push，不打包。
  * 有代码变更才打包；--force 可覆盖这条。
  * Windows 默认复用已构建的 native/windows/boxcore.dll（--skip-core）；
    若本次提交动了 core/**，自动改用 --with-core 重新编译。
  * Android 缺 android/app/libs/boxcore.aar 时，先跑 ci_patch_gomobile.sh +
    build_core.sh android，再 build_android.sh --release。
  * MSI 使用 WiX v6（wix.exe）构建；本机未安装 WiX v6 时跳过并告警。

产物:
  dist/windows/Meridian-windows-x64-portable.zip
  dist/windows/Meridian-setup.exe
  dist/windows/Meridian-windows-x64.msi
  dist/windows/manifest.txt
  dist/android/Meridian-android-release.apk
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --windows-only) TARGET="windows"; shift ;;
    --android-only) TARGET="android"; shift ;;
    --all)          TARGET="all"; shift ;;
    --force)        FORCE=1; shift ;;
    --dry-run)      DRY_RUN=1; shift ;;
    --branch)       BRANCH="${2:-}"; [[ -n "${BRANCH}" ]] || die "--branch 需要一个分支名"; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              die "未知参数: $1（用 -h 看用法）" ;;
  esac
done

# 纯文档路径：命中这些的变更不触发打包。
# 用 case 而不是正则，是为了让「什么算文档」一眼可读、可审计。
is_doc_path() {
  case "$1" in
    *.md)                                              return 0 ;;
    docs/*)                                            return 0 ;;
    LICENSE|LICENSE.*|LICENCE|NOTICE|NOTICE.*)         return 0 ;;
    COPYING|COPYING.*)                                 return 0 ;;
    .gitignore|.gitattributes|.editorconfig)           return 0 ;;
    *)                                                 return 1 ;;
  esac
}

# 统一执行入口：dry-run 只打印，不落地。
run() {
  if (( DRY_RUN )); then
    printf '  [dry-run] %s\n' "$*"
    return 0
  fi
  printf '  $ %s\n' "$*"
  "$@"
}

# 产物必须是本次运行产生的，防止把上一轮的旧包当成本次结果报出去。
RUN_STARTED_AT="$(date +%s)"

assert_fresh() {
  local path="$1"
  [[ -f "${path}" ]] || die "产物缺失: ${path}"
  local mtime
  mtime="$(date -r "${path}" +%s 2>/dev/null || stat -c %Y "${path}" 2>/dev/null || printf '0')"
  # 允许 2 秒误差：文件系统时间戳精度 + 命令调度抖动
  if (( mtime + 2 < RUN_STARTED_AT )); then
    die "产物比本次运行更旧: ${path}（mtime $(date -r "${path}" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo unknown)）—— 疑似旧包"
  fi
}

human_size() {
  du -h "$1" 2>/dev/null | cut -f1 || printf '?'
}

# ---------- 1. 工作区必须干净 ----------
log "检查工作区"
DIRTY="$(git status --porcelain)"
if [[ -n "${DIRTY}" ]]; then
  printf '%s\n' "${DIRTY}" >&2
  die "工作区不干净。先提交（或 stash）再运行——否则产物里的 commit 与实际代码对不上"
fi
printf '  工作区干净\n'

# ---------- 2. 确定分支与远端 ----------
if [[ -z "${BRANCH}" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
fi
[[ "${BRANCH}" != "HEAD" ]] || die "当前处于 detached HEAD，无法判断要推哪个分支（用 --branch 指定）"

# 推送目标取自 upstream 配置，而不是「分支同名远端分支」。
# 理由：git worktree 里的临时分支常常 track 着 origin/main，按同名推会凭空
# 造出一个远端分支。这里显式解析 remote + 远端分支名，push 时写明 refspec。
UPSTREAM_REF="$(git rev-parse --abbrev-ref --symbolic-full-name "${BRANCH}@{u}" 2>/dev/null || true)"
[[ -n "${UPSTREAM_REF}" ]] \
  || die "分支 ${BRANCH} 没有 upstream。先 git branch --set-upstream-to=origin/main ${BRANCH}"

UPSTREAM_REMOTE="${UPSTREAM_REF%%/*}"
UPSTREAM_BRANCH="${UPSTREAM_REF#*/}"

printf '  分支: %s → %s（远端分支 %s）\n' "${BRANCH}" "${UPSTREAM_REF}" "${UPSTREAM_BRANCH}"

# ---------- 3. fetch 并判断 ahead/behind ----------
# 落后或分叉一律中止：自动 merge/rebase 会把别人的提交悄悄带进本次打包，
# 而且失败时的半成品状态比停下来更麻烦。交给人处理。
if (( DRY_RUN )); then
  log "[dry-run] 将执行: git fetch origin --prune"
  warn "[dry-run] 未真正 fetch，ahead/behind 基于本地已有的 ${UPSTREAM_REF} 引用"
else
  log "拉取远端引用"
  git fetch origin --prune
fi

AHEAD="$(git rev-list --count "${UPSTREAM_REF}..${BRANCH}")"
BEHIND="$(git rev-list --count "${BRANCH}..${UPSTREAM_REF}")"
printf '  领先 %s 个提交，落后 %s 个提交\n' "${AHEAD}" "${BEHIND}"

if (( BEHIND > 0 && AHEAD > 0 )); then
  die "${BRANCH} 与 ${UPSTREAM_REF} 已分叉（+${AHEAD}/-${BEHIND}）。请人工 merge/rebase 后再运行"
fi
if (( BEHIND > 0 )); then
  die "${BRANCH} 落后 ${UPSTREAM_REF} ${BEHIND} 个提交。请人工 pull/merge 后再运行"
fi

NEED_PUSH=0
(( AHEAD > 0 )) && NEED_PUSH=1

if (( NEED_PUSH == 0 )) && (( FORCE == 0 )); then
  log "无需推送"
  printf '  %s 已与 %s 一致，且未指定 --force，直接退出\n' "${BRANCH}" "${UPSTREAM_REF}"
  exit 0
fi

# ---------- 4. 判断是否有代码变更 ----------
CODE_CHANGED=0
CORE_CHANGED=0
CODE_FILES=()
DOC_FILES=()

if (( NEED_PUSH == 1 )); then
  while IFS= read -r path; do
    [[ -n "${path}" ]] || continue
    if is_doc_path "${path}"; then
      DOC_FILES+=("${path}")
    else
      CODE_FILES+=("${path}")
      CODE_CHANGED=1
      case "${path}" in
        core/*) CORE_CHANGED=1 ;;
      esac
    fi
  done < <(git diff --name-only "${UPSTREAM_REF}..${BRANCH}")
fi

printf '  本次提交变更：代码 %s 个，文档 %s 个\n' "${#CODE_FILES[@]}" "${#DOC_FILES[@]}"

# 只 push 不打包的分支：没有新提交（--force 除外）或仅文档变更。
PUSH_ONLY=0
if (( NEED_PUSH == 0 )); then
  log "无新提交，跳过 push"
  if (( FORCE == 1 )); then
    printf '  --force 已指定，继续打包\n'
  fi
elif (( CODE_CHANGED == 0 )) && (( FORCE == 0 )); then
  log "仅文档变更，跳过打包"
  printf '  只推送，不构建（要强制打包用 --force）\n'
  PUSH_ONLY=1
fi

# ---------- 5. push（绝不 force） ----------
if (( NEED_PUSH == 1 )); then
  log "推送 ${BRANCH} → ${UPSTREAM_REMOTE}/${UPSTREAM_BRANCH}"
  # 显式写 refspec：本地分支名可能与远端分支名不同（worktree 常见），
  # 只写分支名会让 git 去推同名远端分支或报 no upstream。
  run git push "${UPSTREAM_REMOTE}" "${BRANCH}:${UPSTREAM_BRANCH}"
fi

if (( PUSH_ONLY == 1 )); then
  log "完成（仅推送，未打包）"
  exit 0
fi

# ---------- 6. 打包 ----------
DO_WINDOWS=0
DO_ANDROID=0
case "${TARGET}" in
  all)     DO_WINDOWS=1; DO_ANDROID=1 ;;
  windows) DO_WINDOWS=1 ;;
  android) DO_ANDROID=1 ;;
  *)       die "内部错误：未知 TARGET=${TARGET}" ;;
esac

if (( DO_WINDOWS == 1 )); then
  log "打包 Windows"
  # 默认复用已构建的 boxcore.dll：Go 内核编译一次要几分钟，而绝大多数提交
  # 只动 Dart。只有 core/** 变了才必须重编，否则会把旧内核打进包里。
  WIN_ARGS=(--skip-core --with-substore)
  if (( CORE_CHANGED == 1 )); then
    WIN_ARGS=(--with-core --with-substore)
    warn "本次提交改动了 core/**，改用 --with-core 重新编译 boxcore.dll"
  fi
  run bash scripts/package_windows.sh "${WIN_ARGS[@]}"
fi

if (( DO_ANDROID == 1 )); then
  log "打包 Android"
  # boxcore.aar 是 gomobile 产物、不入库，换机器/清过 build 就没有。
  # 缺它时 build_android.sh 会在 Gradle 阶段才报错，所以这里提前补。
  if [[ -f "${ANDROID_AAR}" ]]; then
    printf '  复用已存在的 android/app/libs/boxcore.aar\n'
  else
    warn "android/app/libs/boxcore.aar 不存在，先构建 gomobile 绑定"
    run bash scripts/ci_patch_gomobile.sh
    run bash scripts/build_core.sh android
  fi
  run bash scripts/build_android.sh --release

  log "归档 Android 产物"
  if (( DRY_RUN )); then
    printf '  [dry-run] mkdir -p %s\n' "${DIST_ANDROID}"
    printf '  [dry-run] cp %s %s\n' "${ANDROID_APK_BUILD}" "${ANDROID_APK}"
  else
    mkdir -p "${DIST_ANDROID}"
    [[ -f "${ANDROID_APK_BUILD}" ]] || die "构建结束但找不到 ${ANDROID_APK_BUILD}"
    cp "${ANDROID_APK_BUILD}" "${ANDROID_APK}"
  fi
fi

# ---------- 7. 产物清单 + 新鲜度校验 ----------
log "产物清单"

HEAD_SHORT="$(git rev-parse --short "${BRANCH}")"

if (( DRY_RUN )); then
  printf '  [dry-run] 跳过产物校验（本次未真正构建）\n'
  (( DO_WINDOWS == 1 )) && printf '  [dry-run] 预期产物: %s / %s / %s / %s\n' "${WINDOWS_ZIP}" "${WINDOWS_SETUP}" "${WINDOWS_MSI}" "${WINDOWS_MANIFEST}"
  (( DO_ANDROID == 1 )) && printf '  [dry-run] 预期产物: %s\n' "${ANDROID_APK}"
  printf '\n  [dry-run] 分支 %s 的 HEAD 为 %s\n' "${BRANCH}" "${HEAD_SHORT}"
  log "dry-run 结束（未推送、未构建）"
  exit 0
fi

if (( DO_WINDOWS == 1 )); then
  assert_fresh "${WINDOWS_ZIP}"
  printf '  %-16s %s  (%s)\n' "portable zip" "${WINDOWS_ZIP}" "$(human_size "${WINDOWS_ZIP}")"
  if [[ -f "${WINDOWS_SETUP}" ]]; then
    assert_fresh "${WINDOWS_SETUP}"
    printf '  %-16s %s  (%s)\n' "setup.exe" "${WINDOWS_SETUP}" "$(human_size "${WINDOWS_SETUP}")"
  else
    warn "缺少 Meridian-setup.exe（本机可能没装 Inno Setup 6）"
  fi
  if [[ -f "${WINDOWS_MSI}" ]]; then
    assert_fresh "${WINDOWS_MSI}"
    printf '  %-16s %s  (%s)\n' "msi" "${WINDOWS_MSI}" "$(human_size "${WINDOWS_MSI}")"
  else
    warn "缺少 Meridian-windows-x64.msi（本机可能没装 WiX v6）"
  fi
  if [[ -f "${WINDOWS_MANIFEST}" ]]; then
    MANIFEST_COMMIT="$(grep -m1 '^commit:' "${WINDOWS_MANIFEST}" | awk '{print $2}')"
    printf '  %-16s %s\n' "manifest commit" "${MANIFEST_COMMIT:-unknown}"
    if [[ -n "${MANIFEST_COMMIT:-}" && "${MANIFEST_COMMIT}" != "${HEAD_SHORT}" ]]; then
      warn "manifest 里的 commit (${MANIFEST_COMMIT}) 与 ${BRANCH} HEAD (${HEAD_SHORT}) 不一致"
    fi
  else
    warn "缺少 manifest.txt"
  fi
fi

if (( DO_ANDROID == 1 )); then
  assert_fresh "${ANDROID_APK}"
  printf '  %-16s %s  (%s)\n' "release apk" "${ANDROID_APK}" "$(human_size "${ANDROID_APK}")"
fi

log "完成"
printf '  分支 %s 的 HEAD: %s\n' "${BRANCH}" "${HEAD_SHORT}"
