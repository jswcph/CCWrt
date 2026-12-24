#!/bin/bash
#=================================================
# part2.sh（Lede-lite 轻量线）
# 拼接设备配置 + 复制自定义文件 + 生成 .config + 硬性校验
#
# 校验原则：base.config 里要求编入的每个软件包，defconfig 之后必须
# 真的在 .config 里是 =y；设备配置里明确关掉的软件包，必须真的
# 没被选上。任何一项不符 → 立即报错终止，绝不静默丢包
#（复刻线和 main 都吃过符号被静默丢弃的亏：39 个下划线符号、
# dnsmasq-full 被设备配置关掉，都是没校验才漏过去的）。
#=================================================
set -eo pipefail

BASE_DIR="${BASE_DIR:-$GITHUB_WORKSPACE}"
SRC_DIR="${SRC_DIR:-${BASE_DIR}/openwrt}"

if [ -z "${DEVICE:-}" ]; then
  echo "ERROR: DEVICE 环境变量为空"
  exit 1
fi

DEVICE_CONFIG="${BASE_DIR}/config/devices/${DEVICE}.config"

# Airoha 光猫九台 (AN7581/AN7583): 无 mediatek/TurboACC, 部分带
# MT7916 WiFi; base.config 里的 MTK 专属项对它们豁免 (见 4a 豁免;
# 无 WiFi 的靠设备 config 的 wpad-openssl 禁用行覆盖 base, 带 WiFi
# 的在设备 config 显式写 wpad-openssl=y 由 4a 核对); 插件预置照搬,
# 无 WiFi 机型的 WiFi 预置靠 wifi-iface 守卫跳过。
IS_AIROHA=0
case "${DEVICE}" in
  nokia_xg-040g-md-ubi|nokia_xg-040g-mf-ubi|fiberhome_hg5382a|nokia_xg-040g-tf-ubi|fiberhome_hg5585f-ct|fiberhome_hg5585f-cu|h3c_hm2004-du|znxt_zn515xg-d|znxt_zn504xg-d) IS_AIROHA=1 ;;
esac
BASE_CONFIG="${BASE_DIR}/config/base.config"

echo "==============================================="
echo "      Lede-lite part2"
echo "==============================================="
echo ">>> 工作目录: ${BASE_DIR}"
echo ">>> 源码目录: ${SRC_DIR}"
echo ">>> 编译设备: ${DEVICE}"
echo ">>> 基础配置: ${BASE_CONFIG}"
echo ">>> 设备配置: ${DEVICE_CONFIG}"

#=================================================
# [1/5] 生成设备 .config（base + 设备配置拼接，设备行在后、可覆盖）
#=================================================

echo "==== [1/5] 生成设备 .config ===="

if [ ! -d "${SRC_DIR}" ]; then
  echo "ERROR: 找不到源码目录 ${SRC_DIR}"
  exit 1
fi

if [ ! -f "${BASE_CONFIG}" ]; then
  echo "ERROR: 找不到基础配置 ${BASE_CONFIG}"
  exit 1
fi

if [ ! -f "${DEVICE_CONFIG}" ]; then
  echo "ERROR: 找不到设备配置 ${DEVICE_CONFIG}"
  exit 1
fi

cat "${BASE_CONFIG}" > "${SRC_DIR}/.config"

# USB 机型标记：设备 config 第一行 # @usb 时，在 base 与设备配置
# 之间拼入 config/usb.config 标准套件（后面的行覆盖前面的行，
# 设备 config 仍可增删）。不带标记的机型完全不拼。
USB_CONFIG="${BASE_DIR}/config/usb.config"
USB_FRAGMENT=""
if grep -qx '# @usb' "${DEVICE_CONFIG}"; then
  if [ ! -f "${USB_CONFIG}" ]; then
    echo "ERROR: 设备标记了 # @usb，但找不到 ${USB_CONFIG}"
    exit 1
  fi
  USB_FRAGMENT="${USB_CONFIG}"
  echo "" >> "${SRC_DIR}/.config"
  echo "#=================================================" >> "${SRC_DIR}/.config"
  echo "# USB Config (device marked # @usb)" >> "${SRC_DIR}/.config"
  echo "#=================================================" >> "${SRC_DIR}/.config"
  cat "${USB_CONFIG}" >> "${SRC_DIR}/.config"
  echo ">>> USB 标准套件已拼入"
fi

echo "" >> "${SRC_DIR}/.config"
echo "#=================================================" >> "${SRC_DIR}/.config"
echo "# Device Config: ${DEVICE}" >> "${SRC_DIR}/.config"
echo "#=================================================" >> "${SRC_DIR}/.config"

cat "${DEVICE_CONFIG}" >> "${SRC_DIR}/.config"

echo ">>> .config 已生成"


#=================================================
# [2/5] 复制自定义 files（主题/背景/Argon 默认/LAN/WiFi/预置）
#=================================================

echo "==== [2/5] 复制自定义 files ===="

if [ -d "${BASE_DIR}/files" ]; then
  rm -rf "${SRC_DIR}/files"
  cp -a "${BASE_DIR}/files" "${SRC_DIR}/files"
  # 网页上传会丢可执行位：init.d/uci-defaults 脚本必须 +x，
  # 否则 frpc-gate 等永不运行（2026-12-11 实测：Permission denied）
  chmod +x "${SRC_DIR}/files/etc/init.d/"* 2>/dev/null || true
  chmod +x "${SRC_DIR}/files/etc/uci-defaults/"* 2>/dev/null || true
  # TK 手动生成：device config 标记 # @tk5 / # @tk10 决定默认 TK
  # 数量（BE12 为 @tk10），注入 /etc/tk-count 作 LuCI 页面默认
  # 提示；开机不自动生成，用户进 TK 菜单点一键生成。标记缺失
  # 或非法直接停构建。TK01-TK05 为 5G，TK06-TK10 为 2.4G。
  TK_COUNT=""
  if grep -qx '# @tk5' "${DEVICE_CONFIG}"; then TK_COUNT=5; fi
  if grep -qx '# @tk10' "${DEVICE_CONFIG}"; then
    if [ -n "${TK_COUNT}" ]; then
      echo "ERROR: ${DEVICE} 同时标记了 # @tk5 和 # @tk10"
      exit 1
    fi
    TK_COUNT=10
  fi
  case "${TK_COUNT}" in
    5|10) ;;
    *) echo "ERROR: ${DEVICE} 缺少 # @tk5 / # @tk10 标记（TK 分支每台必须标）"; exit 1 ;;
  esac
  for tkf in usr/bin/tk-setup usr/bin/tk-bind \
      usr/lib/lua/luci/controller/tkbind.lua \
      usr/lib/lua/luci/view/tkbind.htm; do
    if [ ! -f "${SRC_DIR}/files/${tkf}" ]; then
      echo "ERROR: TK 文件缺失 files/${tkf}"
      exit 1
    fi
  done
  echo "${TK_COUNT}" > "${SRC_DIR}/files/etc/tk-count"
  # 网页上传丢执行位：tk 脚本必须 +x
  chmod +x "${SRC_DIR}/files/usr/bin/tk-setup" "${SRC_DIR}/files/usr/bin/tk-bind"
  echo ">>> TK 手动生成已注入: ${DEVICE} 默认 TK 数量 ${TK_COUNT}"
  echo ">>> 自定义 files 已复制到源码"
else
  echo "ERROR: 找不到自定义 files 目录 ${BASE_DIR}/files"
  exit 1
fi

# Mihomo 核心写回：part1 把编好的 clash_meta 放在源码根目录，
# 这里在 files 覆盖之后再放回去（全机型一致，含 NX30 Pro）。
if [ -f "${SRC_DIR}/clash_meta" ]; then
  mkdir -p "${SRC_DIR}/files/etc/openclash/core"
  cp "${SRC_DIR}/clash_meta" "${SRC_DIR}/files/etc/openclash/core/clash_meta"
  chmod 0755 "${SRC_DIR}/files/etc/openclash/core/clash_meta"
  echo ">>> Mihomo 核心已写回 files"
else
  echo "ERROR: 找不到 ${SRC_DIR}/clash_meta，part1 的 Mihomo 编译可能失败"
  exit 1
fi

# iStore 中文语言文件（仅九台光猫装 luci-app-store，非光猫跳过）：
# 商店前端语言由 store.lua 的 vue_lang() 查翻译键 istore_vue_lang
# 决定，查不到回退英文，与 luci.main.lang 无关（2026-12-03
# lede-istore X30E 实测，2026-12-19 Master-Bin 040G-MF 复现）。
# istore feed 不生成 iStore.zh-cn.lmo（无 luci-i18n-store-zh-cn
# 符号），中文 zh-cn.json 在固件里却从未被选中。lmo 已用官方
# po2lmo 预编译、base64 随仓库携带（scripts/istore-i18n-*.b64），
# 这里解码放入 files/，校验不过终止构建，绝不静默出英文版。
if [ "${IS_AIROHA}" = "1" ]; then
  if ! grep -q '^CONFIG_PACKAGE_luci-app-store=y' "${DEVICE_CONFIG}"; then
    echo "ERROR: 光猫机型 ${DEVICE} 的设备配置未选 luci-app-store，iStore 注入前提不成立"
    exit 1
  fi
  ISTORE_LMO_DIR="${SRC_DIR}/files/usr/lib/lua/luci/i18n"
  mkdir -p "${ISTORE_LMO_DIR}"
  base64 -d "${BASE_DIR}/scripts/istore-i18n-zh-cn.b64" > "${ISTORE_LMO_DIR}/iStore.zh-cn.lmo"
  base64 -d "${BASE_DIR}/scripts/istore-i18n-zh-tw.b64" > "${ISTORE_LMO_DIR}/iStore.zh-tw.lmo"
  if [ -s "${ISTORE_LMO_DIR}/iStore.zh-cn.lmo" ] && grep -a -q 'zh-cn' "${ISTORE_LMO_DIR}/iStore.zh-cn.lmo"; then
    echo ">>> iStore.zh-cn.lmo 已放入（$(wc -c < "${ISTORE_LMO_DIR}/iStore.zh-cn.lmo") 字节）"
  else
    echo "ERROR: iStore.zh-cn.lmo 解码失败或内容异常，终止构建"
    exit 1
  fi
fi

# apk 默认放行无签名/第三方 .apk（全机型）：
# apk-tools v3 原生机制，启动时读 /etc/apk/config 作为默认全局
# 选项（一行一个长选项名，不带 --），命令行 apk add 与 LuCI
# 软件包页上传（package-manager-call 调 PATH 里的 apk）都生效，
# 不再报 UNTRUSTED signature。配置文件随仓库 files/etc/apk/config
# 预置，这里硬校验它进了固件 files/，丢了就终止构建，
# 绝不静默出还要手动加 --allow-untrusted 的版本。
if grep -qx 'allow-untrusted' "${SRC_DIR}/files/etc/apk/config" 2>/dev/null; then
  echo ">>> apk allow-untrusted 默认配置已放入（files/etc/apk/config）"
else
  echo "ERROR: files/etc/apk/config 缺失或无 allow-untrusted 行，终止构建"
  exit 1
fi

#=================================================
# 版本显示写死进固件（构建时，不再用首启脚本）
# LuCI 页脚显示的是 /etc/openwrt_release 里的
# DISTRIB_ID + DISTRIB_REVISION。旧做法生成首启 uci-defaults
# 脚本改写它，但 uci-defaults 首启后被删、overlay 留 whiteout，
# 保留配置升级时同名新脚本被遮蔽永不执行，日期就丢了
#（2026-12-16 XR30 保留配置升级实测）。
# 改法：构建时直接改 base-files 的 openwrt_release 模板，
# 把 ID / REVISION / DESCRIPTION 写死成 CCWrt-Master-TK-Bin-<构建日期 YYMMDD>；
# RELEASE(%V) / TARGET(%S) / ARCH(%A) / TAINTS(%t) 占位符原样保留，
# 仍由构建系统按机型填（include/version.mk 的 VERSION_SED_SCRIPT）。
# /etc/openwrt_release 不在 conffiles / keep.d 里，保留配置与
# 不保留配置升级都以新固件 squashfs 里的为准，同日重编也一样。
#=================================================
BUILD_YYMMDD="$(date +%y%m%d)"
case "${BUILD_YYMMDD}" in
  [0-9][0-9][0-9][0-9][0-9][0-9]) ;;
  *) echo "ERROR: 构建日期异常: ${BUILD_YYMMDD}"; exit 1 ;;
esac
VERSION_NAME="CCWrt-Master-TK-Bin-${BUILD_YYMMDD}"
RELEASE_TEMPLATE="${SRC_DIR}/package/base-files/files/etc/openwrt_release"
if [ ! -f "${RELEASE_TEMPLATE}" ]; then
  echo "ERROR: 找不到 ${RELEASE_TEMPLATE}，上游 base-files 结构可能变了"
  exit 1
fi
# 上游模板必须还是预期形状，否则宁可停编也不静默写错
for _expected in \
  "DISTRIB_ID='%D'" \
  "DISTRIB_RELEASE='%V'" \
  "DISTRIB_REVISION='%R'" \
  "DISTRIB_TARGET='%S'" \
  "DISTRIB_ARCH='%A'" \
  "DISTRIB_DESCRIPTION='%D %V %C'" \
  "DISTRIB_TAINTS='%t'"
do
  if ! grep -qxF "${_expected}" "${RELEASE_TEMPLATE}"; then
    echo "ERROR: openwrt_release 模板缺少预期行: ${_expected}"
    echo "上游模板可能已变更，检查 ${RELEASE_TEMPLATE} 后再改 part2"
    exit 1
  fi
done
sed -i \
  -e "s|^DISTRIB_ID=.*|DISTRIB_ID='${VERSION_NAME}'|" \
  -e "s|^DISTRIB_REVISION=.*|DISTRIB_REVISION=''|" \
  -e "s|^DISTRIB_DESCRIPTION=.*|DISTRIB_DESCRIPTION='${VERSION_NAME}'|" \
  "${RELEASE_TEMPLATE}"
# 写死结果 + 每机型占位符原样保留，逐行核对
for _expected in \
  "DISTRIB_ID='${VERSION_NAME}'" \
  "DISTRIB_RELEASE='%V'" \
  "DISTRIB_REVISION=''" \
  "DISTRIB_TARGET='%S'" \
  "DISTRIB_ARCH='%A'" \
  "DISTRIB_DESCRIPTION='${VERSION_NAME}'" \
  "DISTRIB_TAINTS='%t'"
do
  if ! grep -qxF "${_expected}" "${RELEASE_TEMPLATE}"; then
    echo "ERROR: 版本写死后模板缺少预期行: ${_expected}"
    exit 1
  fi
done
# 旧首启改写脚本不许再进固件（仓库 files 里若有残留也删掉）
rm -f "${SRC_DIR}/files/etc/uci-defaults/99z-frp-gdq-version" \
      "${SRC_DIR}/files/etc/uci-defaults/99z-ccwrt-gdq-version"
# LEDE 自带 default-settings 首启脚本（装成 99-default-settings）
# 会在首启时把上面写死的 DISTRIB_REVISION / DISTRIB_DESCRIPTION
# 改回 LEDE、把 os-release 的 OPENWRT_RELEASE 改成 "LEDE R<日期>"
#（2026-12-16 CCWrt-New（现 CCWrt-Master-Bin）全新刷实测显示 LEDE R26.12.16；旧 99z
# 脚本靠文件名顺序排在它后面才没暴露）。只删它改版本显示的
# 那几行，时区/NTP/软件源/root 密码等其余设置原样保留；
# 删完首启不再有人覆盖写死值，保留配置（keep 时 uci-defaults
# 全部重跑，见下）与全新刷两条路显示一致。
# 时区/zonename/NTP 行一并删除：99-default-settings 无 marker，
# keep 升级时 uci-defaults 全部重跑（新 overlay + sysupgrade.tgz，
# 旧 whiteout 不随备份），不删会把用户改过的时区/NTP 重置回默认。
# 默认值改由 files/etc/uci-defaults/99-custom-settings 的 marker
# 预置写入（CST-8/Asia/Shanghai + 同一份 NTP 列表），全新刷不变，
# 已有用户 marker 已存在、现值原样保留。其余行（软件源/root 空密码
# 兜底/dnsmasq/firewall.user 清理）保留，每次升级对新 rom 文件仍需执行。
DEFAULT_SETTINGS="${SRC_DIR}/package/lean/default-settings/files/zzz-default-settings"
if [ ! -f "${DEFAULT_SETTINGS}" ]; then
  echo "ERROR: 找不到 ${DEFAULT_SETTINGS}，上游 default-settings 结构可能变了"
  exit 1
fi
sed -i \
  -e '/DISTRIB_REVISION/d' \
  -e '/DISTRIB_DESCRIPTION/d' \
  -e '/OPENWRT_RELEASE/d' \
  -e '/system\.@system\[0\]\.timezone/d' \
  -e '/system\.@system\[0\]\.zonename/d' \
  -e '/system\.ntp\.server/d' \
  "${DEFAULT_SETTINGS}"
# 改版本显示的行必须删净，其余关键设置必须还在，否则停编
if grep -qE 'DISTRIB_REVISION|DISTRIB_DESCRIPTION|OPENWRT_RELEASE|system\.@system\[0\]\.timezone|system\.@system\[0\]\.zonename|system\.ntp\.server' "${DEFAULT_SETTINGS}"; then
  echo "ERROR: ${DEFAULT_SETTINGS} 仍有改版本显示的行，首启会覆盖写死值"
  exit 1
fi
for _expected in \
  "check_signature" \
  "exit 0"
do
  if ! grep -qF "${_expected}" "${DEFAULT_SETTINGS}"; then
    echo "ERROR: ${DEFAULT_SETTINGS} 缺少预期内容: ${_expected}"
    echo "上游脚本可能已变更，检查后同步 part2 的删除规则"
    exit 1
  fi
done
echo ">>> default-settings 首启改版本显示的行已删除"

# LuCI 概览“固件版本”读的是 /usr/lib/os-release 的
# OPENWRT_RELEASE + BUILD_ID（无分隔符拼接，procd system board），
# Argon 页脚读 NAME + VERSION + "-" + BUILD_ID；只写死
# openwrt_release 概览仍会显示品牌+版本号+revision 重复拼接
# 且无日期。os-release 模板同样构建时写死：OPENWRT_RELEASE
# 写成 "<前缀>-"、BUILD_ID 写日期，概览拼出完整版号
# "<前缀>-<YYMMDD>"；NAME 写前缀、VERSION 保留 %V，页脚显示
# "<前缀> <版本号>-<YYMMDD>"；PRETTY_NAME 写完整版号。
# 代价：单独读 OPENWRT_RELEASE 的地方（如 OpenClash 调试页）
# 只看到 "<前缀>-"，属拼接设计取舍。
OS_RELEASE_TEMPLATE="${SRC_DIR}/package/base-files/files/usr/lib/os-release"
VERSION_PREFIX="${VERSION_NAME%-${BUILD_YYMMDD}}"
if [ ! -f "${OS_RELEASE_TEMPLATE}" ]; then
  echo "ERROR: 找不到 ${OS_RELEASE_TEMPLATE}，上游 base-files 结构可能变了"
  exit 1
fi
for _expected in \
  'NAME="%D"' \
  'VERSION="%V"' \
  'PRETTY_NAME="%D %V"' \
  'BUILD_ID="%R"' \
  'OPENWRT_RELEASE="%D %V %C"'
do
  if ! grep -qxF "${_expected}" "${OS_RELEASE_TEMPLATE}"; then
    echo "ERROR: os-release 模板缺少预期行: ${_expected}"
    echo "上游模板可能已变更，检查后同步 part2 的写死规则"
    exit 1
  fi
done
sed -i \
  -e "s|^NAME=.*|NAME=\"${VERSION_PREFIX}\"|" \
  -e "s|^PRETTY_NAME=.*|PRETTY_NAME=\"${VERSION_NAME}\"|" \
  -e "s|^BUILD_ID=.*|BUILD_ID=\"${BUILD_YYMMDD}\"|" \
  -e "s|^OPENWRT_RELEASE=.*|OPENWRT_RELEASE=\"${VERSION_PREFIX}-\"|" \
  "${OS_RELEASE_TEMPLATE}"
for _expected in \
  "NAME=\"${VERSION_PREFIX}\"" \
  'VERSION="%V"' \
  "PRETTY_NAME=\"${VERSION_NAME}\"" \
  "BUILD_ID=\"${BUILD_YYMMDD}\"" \
  "OPENWRT_RELEASE=\"${VERSION_PREFIX}-\""
do
  if ! grep -qxF "${_expected}" "${OS_RELEASE_TEMPLATE}"; then
    echo "ERROR: os-release 模板写死失败，缺少: ${_expected}"
    exit 1
  fi
done
echo ">>> os-release 版本显示已写死（概览 ${VERSION_NAME}）"
echo ">>> 版本显示已写死进固件（${VERSION_NAME}）"


#=================================================
# [3/5] 生成最终 .config
#=================================================

echo "==== [3/5] 执行 make defconfig ===="

cd "${SRC_DIR}"
make defconfig

echo ">>> defconfig 完成"

#=================================================
# [4/5] 硬性校验（核心部分，失败即终止）
#=================================================

echo "==== [4/5] 校验最终 .config ===="

FINAL_CONFIG="${SRC_DIR}/.config"

# ---- 4a. 按拼接顺序计算每个 CONFIG_PACKAGE_* 符号的最终意图 ----
# 拼接语义是「后面的行覆盖前面的行」，所以逐行扫描 base + 设备配置，
# 记住每个符号最后一次出现的指令（=y 或 is not set）及其来源文件。
#   最终意图 =y           → .config 里必须恰好是 =y
#   最终意图 = 关、且最后一次指令来自「设备配置」
#                         → .config 里必须不是 =y
# base.config 里自己的禁用行不做反向校验：有些组件（如 chinadns-ng）
# 是 PassWall 的硬依赖，会被依赖关系重新选上，main 的禁用块里这类
# 历史行不少，逐行反查只会误报；真正要防的漂移由 4c 的黑名单兜底。
EFFECTIVE="$(mktemp)"
trap 'rm -f "${EFFECTIVE}"' EXIT

awk '
  FNR == 1 { src = (FILENAME ~ /devices/) ? "device" : ((FILENAME ~ /usb\.config/) ? "usb" : "base") }
  /^# (CONFIG_[A-Za-z0-9_-]+) is not set[[:space:]]*$/ {
    line = $0
    sub(/^# /, "", line); sub(/ is not set.*$/, "", line)
    state[line] = "unset"; from[line] = src; next
  }
  /^(CONFIG_[A-Za-z0-9_-]+)=y[[:space:]]*$/ {
    line = $0; sub(/=y.*$/, "", line)
    state[line] = "y"; from[line] = src; next
  }
  END { for (s in state) print state[s], from[s], s }
' "${BASE_CONFIG}" ${USB_FRAGMENT} "${DEVICE_CONFIG}" > "${EFFECTIVE}"

if [ ! -s "${EFFECTIVE}" ]; then
  echo "ERROR: 配置符号清单为空，校验无法进行（base/usb/设备配置拼接异常）"
  exit 1
fi

MISSING=""
WRONGLY_ON=""
while read -r st src sym; do
  case "${sym}" in
    CONFIG_PACKAGE_*|CONFIG_KERNEL_*) ;;
    *) continue ;;
  esac
  if [ "${st}" = "y" ]; then
    # airoha 豁免: mediatek/mt76/TurboACC/wpad 类符号在光猫上
    # 本就不该存在, 缺失不算丢包 (base.config 目前无此类 =y,
    # 这是防以后往 base 加 MTK 专属包时误伤光猫的兜底)
    if [ "${IS_AIROHA}" = "1" ]; then
      case "${sym}" in
        *mediatek*|*mt76*|*turboacc*) continue ;;
      esac
    fi
    if ! grep -qx "${sym}=y" "${FINAL_CONFIG}"; then
      MISSING="${MISSING} ${sym}"
    fi
  elif [ "${st}" = "unset" ] && { [ "${src}" = "device" ] || case "${sym}" in CONFIG_PACKAGE_*) false;; *) true;; esac; }; then
    if grep -qx "${sym}=y" "${FINAL_CONFIG}"; then
      WRONGLY_ON="${WRONGLY_ON} ${sym}"
    fi
  fi
done < "${EFFECTIVE}"

if [ -n "${MISSING}" ]; then
  echo "ERROR: 以下要求编入的软件包在 defconfig 后丢失（符号不存在或依赖不满足）："
  for s in ${MISSING}; do echo "  - ${s}"; done
  exit 1
fi
echo ">>> 要求编入的软件包全部在 .config 中确认 =y"

if [ -n "${WRONGLY_ON}" ]; then
  echo "ERROR: 以下被设备配置明确关掉的软件包仍被选上了："
  for s in ${WRONGLY_ON}; do echo "  - ${s}"; done
  exit 1
fi
echo ">>> 设备配置关掉的软件包确认均未选上"

# LOG_BUF_SHIFT 等数值符号 defconfig 可能改值，不做硬校验

# ---- 4a2. 目标符号存活校验 ----
# 设备配置里的 CONFIG_TARGET_*（板/子目标/设备）若被 defconfig 丢弃，
# 说明树里根本没有这台设备（part1 注入没生效、或上游压根不存在，
# 如 Airoha 光猫），4a 的软件包校验发现不了这类问题——符号不在
# CONFIG_PACKAGE_* 里。这里逐个核对：设备配置写了 =y 的每个
# CONFIG_TARGET_* 符号，最终 .config 里必须仍是 =y，缺一个就报错。
TARGET_SYMS="$(mktemp)"
trap 'rm -f "${EFFECTIVE}" "${TARGET_SYMS}"' EXIT
grep -oE '^CONFIG_TARGET_[A-Za-z0-9_-]+=y' "${DEVICE_CONFIG}" | sed 's/=y$//' | sort -u > "${TARGET_SYMS}" || true
if [ ! -s "${TARGET_SYMS}" ]; then
  echo "ERROR: 设备配置里没有任何 CONFIG_TARGET_*=y 符号，校验无法进行"
  exit 1
fi
DEVICE_SYMS="$(grep -E '^CONFIG_TARGET_.*_DEVICE_.+$' "${TARGET_SYMS}" || true)"
DEVICE_COUNT="$(printf '%s\n' "${DEVICE_SYMS}" | grep -c . || true)"
if [ "${DEVICE_COUNT}" != "1" ]; then
  echo "ERROR: 设备配置里 DEVICE 符号数量为 ${DEVICE_COUNT}，应恰好为 1"
  exit 1
fi
DEVICE_SYM_NAME="${DEVICE_SYMS##*_DEVICE_}"
if [ "${DEVICE_SYM_NAME}" != "${DEVICE}" ]; then
  echo "ERROR: 设备配置的 DEVICE 符号 ${DEVICE_SYM_NAME} 与 DEVICE=${DEVICE} 不一致（配置拷错机型？）"
  exit 1
fi
TARGET_MISSING=""
while read -r sym; do
  [ -n "${sym}" ] || continue
  if ! grep -qx "${sym}=y" "${FINAL_CONFIG}"; then
    TARGET_MISSING="${TARGET_MISSING} ${sym}"
  fi
done < "${TARGET_SYMS}"
if [ -n "${TARGET_MISSING}" ]; then
  echo "ERROR: 以下目标符号在 defconfig 后丢失（树缺少该设备支持，检查 part1 的设备注入是否生效）："
  for s in ${TARGET_MISSING}; do echo "  - ${s}"; done
  exit 1
fi
echo ">>> 目标板/子目标/设备符号全部存活"

# ---- 4b. 固定校验 ----
# 内核版本：最新树 mediatek 与 airoha 内核都必须是 6.18（2026-12-14 核对两边 KERNEL_PATCHVER:=6.18）
if ! grep -qx 'CONFIG_LINUX_6_18=y' "${FINAL_CONFIG}"; then
  echo "ERROR: 最终内核不是 6.18（最新树内核漂移，检查 part2 校验是否需更新）"
  grep -E '^CONFIG_LINUX_[0-9_]+=y' "${FINAL_CONFIG}" || true
  exit 1
fi
echo ">>> 内核 6.18 已确认"

# 品牌名：base.config 的 CONFIG_VERSION_DIST 必须真的生效
if ! grep -qx 'CONFIG_VERSION_DIST="CCWrt-Master-TK-Bin"' "${FINAL_CONFIG}"; then
  echo "ERROR: 固件版本名不是 CCWrt-Master-TK-Bin（CONFIG_VERSION_DIST 未生效）"
  exit 1
fi
echo ">>> 固件版本名 CCWrt-Master-TK-Bin 已确认"


# ZRAM：zram-swap 的内核模块必须在（256MB 机型的内存兜底）
if ! grep -qx 'CONFIG_PACKAGE_kmod-zram=y' "${FINAL_CONFIG}"; then
  echo "ERROR: kmod-zram 没有被选上，zram-swap 无法工作"
  exit 1
fi
echo ">>> ZRAM 已确认"

# PassWall 启用时，sing-box 内核必须真的在（PassWall 的唯一内核）。
# 其余内核组件在下方黑名单里反向校验，防被 feed 默认/依赖偷偷带回。
if grep -qx 'CONFIG_PACKAGE_luci-app-passwall=y' "${FINAL_CONFIG}"; then
  if ! grep -qx 'CONFIG_PACKAGE_sing-box=y' "${FINAL_CONFIG}"; then
    echo "ERROR: PassWall 已启用，但 sing-box 没有被选上"
    exit 1
  fi
  echo ">>> PassWall + sing-box 已确认（唯一内核）"
fi

# dnsmasq-full：OpenClash / PassWall 的 DNS 基础。
# 单独点名校验一次——这个符号就是当年被 NX30 Pro 设备配置
# 一行「is not set」静默关掉、导致过故障的那个。
if ! grep -qx 'CONFIG_PACKAGE_dnsmasq-full=y' "${FINAL_CONFIG}"; then
  echo "ERROR: dnsmasq-full 没有被选上（检查设备配置里是否有它的禁用行）"
  exit 1
fi
echo ">>> dnsmasq-full 已确认"

# bin 格式反向校验：rax3000me / rax3000m-nand 已改 bin（NMBM），
# 定义里不再带 fitblk；仍被选上说明 part1 bin 定义没生效，停编。
case "${DEVICE:-}" in
  cmcc_rax3000me-nand|cmcc_rax3000m-nand)
    if grep -qx 'CONFIG_PACKAGE_fitblk=y' "${FINAL_CONFIG}"; then
      echo "ERROR: bin 机型 ${DEVICE} 仍选了 fitblk，bin 定义可能没生效"
      exit 1
    fi
    echo ">>> bin 格式已确认（${DEVICE}，无 fitblk）" ;;
esac
# fitblk：Airoha 光猫 itb 机型系统内升级靠它释放 /dev/fit0。
case "${DEVICE:-}" in
  nokia_xg-040g-md-ubi|nokia_xg-040g-mf-ubi|nokia_xg-040g-tf-ubi|fiberhome_hg5382a|fiberhome_hg5585f-ct|fiberhome_hg5585f-cu|h3c_hm2004-du|znxt_zn515xg-d|znxt_zn504xg-d)
    if ! grep -qx 'CONFIG_PACKAGE_fitblk=y' "${FINAL_CONFIG}"; then
      echo "ERROR: itb 机型 ${DEVICE} 的 fitblk 没有被选上，系统内升级删 fit 卷可能 EBUSY"
      exit 1
    fi
    echo ">>> fitblk 已确认（${DEVICE}）" ;;
esac

# Airoha 光猫 PON 包硬校验: 设备 config 已显式写 =y (4a 会查),
# 这里再点名一次核心四件套, 防 DEVICE_PACKAGES/符号改名静默丢 PON
if [ "${IS_AIROHA}" = "1" ]; then
  for pon_sym in CONFIG_PACKAGE_kmod-airoha-xpon CONFIG_PACKAGE_airoha-ponctl \
      CONFIG_PACKAGE_airoha-pond CONFIG_PACKAGE_luci-app-pon; do
    if ! grep -qx "${pon_sym}=y" "${FINAL_CONFIG}"; then
      echo "ERROR: 光猫 PON 包 ${pon_sym} 没有被选上 (packages feed 的 pon/ 类别是否还在?)"
      exit 1
    fi
  done
  echo ">>> Airoha PON 包已确认 (xpon/ponctl/pond/luci-app-pon)"
fi

# ---- 4c. 黑名单：这些包不许出现在固件里 ----
# 2026-12-08 用户点名启用 luci-app-wol 与独立 SmartDNS，已移出黑名单；
# PassWall 除 SingBox 外的 INCLUDE 组件全在黑名单里，与独立包无关。
UNWANTED="
CONFIG_PACKAGE_luci-app-ssr-plus
CONFIG_PACKAGE_luci-app-vlmcsd
CONFIG_PACKAGE_luci-app-filetransfer
CONFIG_PACKAGE_luci-app-nlbwmon
CONFIG_PACKAGE_vsftpd
CONFIG_PACKAGE_luci-app-accesscontrol
CONFIG_PACKAGE_luci-theme-design
CONFIG_PACKAGE_luci-app-design-config
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Libev_Client
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Libev_Server
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Server
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_ShadowsocksR_Libev_Client
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_ShadowsocksR_Libev_Server
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Trojan_Plus
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Hysteria
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_NaiveProxy
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_tuic_client
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadow_TLS
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Simple_Obfs
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Plugin
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray_Plugin
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_V2ray_Geodata
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Geoview
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Haproxy
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SmartDNS
CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray
CONFIG_PACKAGE_xray-core
CONFIG_PACKAGE_trojan-plus
CONFIG_PACKAGE_haproxy
CONFIG_PACKAGE_shadowsocks-libev-ss-local
CONFIG_PACKAGE_shadowsocks-libev-ss-redir
CONFIG_PACKAGE_shadowsocks-libev-ss-server
CONFIG_PACKAGE_shadowsocks-rust-sslocal
CONFIG_PACKAGE_shadowsocks-rust-ssserver
CONFIG_PACKAGE_shadowsocksr-libev-ssr-local
CONFIG_PACKAGE_shadowsocksr-libev-ssr-redir
CONFIG_PACKAGE_shadowsocksr-libev-ssr-server
CONFIG_PACKAGE_simple-obfs
CONFIG_PACKAGE_v2ray-plugin
CONFIG_PACKAGE_trojan
"
FOUND_UNWANTED=""
for sym in ${UNWANTED}; do
  if grep -qx "${sym}=y" "${FINAL_CONFIG}"; then
    FOUND_UNWANTED="${FOUND_UNWANTED} ${sym}"
  fi
done
if [ -n "${FOUND_UNWANTED}" ]; then
  echo "ERROR: 以下不想要的软件包被选上了（多半是 LEDE 树默认项漏网）："
  for s in ${FOUND_UNWANTED}; do echo "  - ${s}"; done
  exit 1
fi
echo ">>> 黑名单软件包确认均未出现"

#=================================================
# [5/5] 完成
#=================================================

echo "==== [5/5] part2 完成 ===="
grep -E '^CONFIG_TARGET.*DEVICE.*=y' "${FINAL_CONFIG}" || true
grep -E 'CONFIG_PACKAGE_(luci-app-passwall|luci-app-openclash|luci-theme-argon|luci-app-package-manager|airconnect|zram-swap)=y' "${FINAL_CONFIG}" || true

echo "==============================================="
echo "       part2.sh 执行完毕"
echo "==============================================="
