#!/usr/bin/env bash
# Apply the Bartington F32 receiver and ULog patches without building or flashing.
set -euo pipefail

readonly BASE_TAG=v1.18.0
readonly PATCH_NAME=px4-v1.18.0-bartington-f32.patch
readonly SENSOR_ID_UPGRADE=px4-v1.18.0-bartington-f32-sensor-id-upgrade.patch
readonly PRIORITY_UPGRADE=px4-v1.18.0-bartington-f32-priority-upgrade.patch
readonly ULOG_PATCH=px4-v1.18.0-bartington-f32-ulog.patch

die() {
    printf '错误：%s\n' "$*" >&2
    exit 1
}

# Check and apply the whole series in one Git operation, including later patches
# that depend on changes from an earlier one.
apply_series() {
    local mode="$1"
    shift
    local -a options=()
    case "$mode" in
        check) options=(--check --whitespace=error-all) ;;
        reverse-check) options=(--reverse --check) ;;
        apply) options=(--whitespace=error-all) ;;
        *) die "未知补丁操作：$mode" ;;
    esac
    cat -- "$@" | git apply "${options[@]}" -
}

check_only=0
for arg in "$@"; do
    case "$arg" in
        --check) check_only=1 ;;
        -h|--help)
            cat <<'EOF'
用法：bash ./apply-bartington-f32-patch.sh [--check]
  默认：给 PX4 v1.18.0 应用 F32 接收和 ULog 记录补丁；已装接收支持时只升级缺少的部分。
  --check   只检查，不写入源码。

脚本和补丁放在工具仓库根目录，与 PX4-Autopilot/ 同级。
可用 PX4_REPO= 或 PX4_DIR= 指定其他源码路径。
此脚本不安装依赖、不编译、不刷写，也不会自动回退已有改动。
EOF
            exit 0 ;;
        *) die "不认识的选项：$arg。用 --help 查看用法。" ;;
    esac
done

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
patch_file="$script_dir/$PATCH_NAME"
ulog_patch="$script_dir/$ULOG_PATCH"
for file in "$patch_file" "$ulog_patch"; do
    [[ -f "$file" ]] || die "请把补丁与脚本放在同一个目录：$file"
done

repo="${PX4_REPO:-${PX4_DIR:-$HOME/px4/PX4-Autopilot}}"
if [[ -z "${PX4_REPO:-}${PX4_DIR:-}" ]]; then
    if [[ -f src/drivers/uavcan/CMakeLists.txt && -f Tools/setup/ubuntu.sh ]]; then
        repo=.
    elif [[ -f "$script_dir/PX4-Autopilot/src/drivers/uavcan/CMakeLists.txt" ]]; then
        repo="$script_dir/PX4-Autopilot"
    fi
fi
cd -- "$repo" || die "找不到 PX4 源码目录：$repo"
[[ -f src/drivers/uavcan/CMakeLists.txt && -f Tools/setup/ubuntu.sh ]] || die 'PX4_REPO 必须是 PX4-Autopilot 源码根目录。'
command -v git >/dev/null || die '请先安装 Git。'
base="$(git describe --tags --match 'v[0-9]*' --abbrev=0 2>/dev/null)" || die "未找到 PX4 版本标签；需要 $BASE_TAG 源码。"
[[ "$base" == "$BASE_TAG" ]] || die "脚本按 $BASE_TAG 验证，当前最近的版本标签是 $base。"

if apply_series reverse-check "$patch_file" "$ulog_patch" >/dev/null 2>&1; then
    printf 'Bartington F32 接收和 ULog 补丁已应用，跳过。\n'
    exit 0
fi

selected=()
if apply_series reverse-check "$patch_file" >/dev/null 2>&1; then
    apply_series check "$ulog_patch" || die '已安装 F32 接收，但 ULog 补丁与当前源码冲突；未修改源码。'
    selected=("$ulog_patch")
else
    for candidate in "$patch_file" "$script_dir/$PRIORITY_UPGRADE" "$script_dir/$SENSOR_ID_UPGRADE"; do
        if [[ -f "$candidate" ]] && apply_series check "$candidate" "$ulog_patch" >/dev/null 2>&1; then
            selected=("$candidate" "$ulog_patch")
            break
        fi
    done
fi

if [[ -z "${selected[0]:-}" ]]; then
    apply_series check "$patch_file" "$ulog_patch" || true
    die '完整补丁和升级补丁均不适用；未修改源码，请检查现有改动。'
fi

printf -v patch_names ' %s' "${selected[@]##*/}"
if (( check_only )); then
    printf '检查通过：可以应用%s；未修改源码。\n' "$patch_names"
else
    apply_series apply "${selected[@]}"
    printf '已应用%s\n' "$patch_names"
fi
