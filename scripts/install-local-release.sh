#!/bin/bash
set -euo pipefail

check_only=false
if [[ "${1:-}" == --check ]]; then
    check_only=true
    shift
fi
[[ $# == 1 && -f "$1" ]] || { echo "用法：bash scripts/install-local-release.sh [--check] <应用 ZIP 包>" >&2; exit 2; }

target="/Applications/ClashX Meta.app"
backup=""
quit_requested=false
if $check_only; then
    staging=$(mktemp -d "${TMPDIR:-/tmp}/clashx-meta-check.XXXXXX")
else
    [[ -d "$target" ]] || { echo "未找到已安装的 ClashX Meta。" >&2; exit 1; }
    staging=$(mktemp -d "/Applications/.clashx-meta-install.XXXXXX")
fi

quit_app() {
    if ! pgrep -x "ClashX Meta" >/dev/null; then return 0; fi
    osascript -e 'with timeout of 10 seconds' -e 'tell application "ClashX Meta" to quit' -e 'end timeout'
    for _ in {1..15}; do
        if ! pgrep -x "ClashX Meta" >/dev/null; then return 0; fi
        sleep 1
    done
    echo "ClashX Meta 未退出，停止安装。" >&2
    return 1
}

finish() {
    status=$?
    trap - EXIT
    if [[ $status != 0 && -n "$backup" && -d "$backup" ]]; then
        if quit_app; then
            if [[ -d "$target" ]] && ! mv "$target" "$staging/failed.app"; then
                echo "无法移走失败应用；原应用备份：${backup}；暂存目录：$staging" >&2
                exit "$status"
            fi
            if ! mv "$backup" "$target"; then
                echo "无法恢复原应用；备份：${backup}；暂存目录：$staging" >&2
                exit "$status"
            fi
            if ! open "$target"; then
                echo "原应用文件已恢复，但启动失败，请手动启动；暂存目录：$staging" >&2
                exit "$status"
            fi
            echo "安装失败，原应用文件已恢复，并已请求启动。" >&2
        else
            echo "自动恢复中止；原应用备份：$backup" >&2
            exit "$status"
        fi
    elif [[ $status != 0 ]] && $quit_requested; then
        if ! open "$target"; then
            echo "原应用启动失败，请手动启动：$target" >&2
            exit "$status"
        fi
    fi
    rm -rf "$staging"
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ditto -x -k "$1" "$staging"
app="$staging/ClashX Meta.app"
codesign --verify --deep --strict "$app"
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist")
core_version=$(/usr/libexec/PlistBuddy -c 'Print coreVersion' "$plist")
[[ "$version" == v1.4.47 && "$build" == 801 && "$core_version" == v1.19.33 ]] ||
    { echo "安装包版本不符合本地发布版本。" >&2; exit 1; }
echo "安装包校验通过：$version ($build)，Mihomo $core_version"
if $check_only; then exit 0; fi

quit_requested=true
quit_app
backup="${target}.backup-$(date +%Y%m%d-%H%M%S)-$$"
mv "$target" "$backup"
mv "$app" "$target"
defaults write com.metacubex.ClashX.meta SUEnableAutomaticChecks -bool false
defaults write com.metacubex.ClashX.meta SUAutomaticallyUpdate -bool false
open "$target"
for _ in {1..30}; do
    if pgrep -x "ClashX Meta" >/dev/null &&
        curl --fail --silent --max-time 2 http://127.0.0.1:9090/version | grep -Fq "\"$core_version\""; then
        echo "安装完成：$version ($build)，Mihomo ${core_version}；原应用备份：$backup"
        exit 0
    fi
    sleep 1
done
echo "新版内核未通过启动检查。" >&2
exit 1
