#!/bin/bash
#=================================================
# part1.sh（Lede-lite 轻量线）
# 准备编译环境 + 拉取最新 LEDE 源码 + 规范 Feeds + 工具链更新
#
# 底子（已实测，MemTotal 239100 kB / 256MB 可用约 107M）：
#   LEDE 最新 master（2026-12-11 核对：4c99a1b）+ luci feed openwrt-25.12 + 内核 6.18
# 插件选择与设备支持来自 Mt7981-Lede main；插件版本一律拉最新，不钉版。
# 
#=================================================
set -eo pipefail

REPO_URL="${REPO_URL:-https://github.com/coolsnowwolf/lede}"
REPO_BRANCH="${REPO_BRANCH:-master}"
LEDE_COMMIT="${LEDE_COMMIT:-}"  # 空 = 最新 master；填哈希可钉版
# Go 工具链更新：树内 golang 从 coolsnowwolf/packages 的这个提交取
#（已核对：该提交的 lang/golang 是 Go 1.27.4；最新版 sing-box 的
# go.mod 要求新 Go，2026-06 时代的 packages feed 只有 1.26.4，编不过）。
GOLANG_OVERRIDE_COMMIT="${GOLANG_OVERRIDE_COMMIT:-57fb205855a52899b79b51cfb02ea7d5d8dc94b7}"
GOLANG_OVERRIDE_REPO="${GOLANG_OVERRIDE_REPO:-https://github.com/coolsnowwolf/packages}"
# AirConnect 注入源：kenzok8/small-package 的这个提交
#（airconnect 1.12.4-1 + luci-app-airconnect 1.0.3-1，已核对依赖齐全）。
SMALL_PACKAGE_COMMIT="${SMALL_PACKAGE_COMMIT:-307b556e468aa1cb6580917104eac4e7de5d457e}"
SMALL_PACKAGE_REPO="${SMALL_PACKAGE_REPO:-https://github.com/kenzok8/small-package}"
# TurboACC 注入源：coolsnowwolf/luci 的 openwrt-24.10 分支
#（与 Frp-GDQ 同版；luci feed 的 openwrt-25.12 分支没有
# luci-app-turboacc，默认包引用会被 defconfig 静默丢弃）。
TURBOACC_LUCI_REPO="${TURBOACC_LUCI_REPO:-https://github.com/coolsnowwolf/luci}"
TURBOACC_LUCI_BRANCH="${TURBOACC_LUCI_BRANCH:-openwrt-24.10}"
# 宿主机 Go（编译 Mihomo 用；main 原来装 1.25.1，这里升到当前稳定版）
HOST_GO_VERSION="${HOST_GO_VERSION:-1.27.4}"
SRC_DIR="${SRC_DIR:-$(pwd)/openwrt}"
# 设备支持文件（DTS/DTSI）目录：仓库根目录下的 patches/
# 按脚本自身位置推导（工作流里仓库被复制到 /workdir、GITHUB_WORKSPACE 指向
# runner 默认根目录，不能用它定位；本地运行可用 PATCHES_DIR 覆盖）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES_DIR="${PATCHES_DIR:-${SCRIPT_DIR}/../patches}"

echo "==============================================="
echo "      Lede-lite Build Environment"
echo "==============================================="
echo ">>> LEDE 源码: ${REPO_URL} @ ${LEDE_COMMIT:-最新 master}"
echo ">>> 插件 feed: 最新（passwall / passwall_packages / openclash / istore，不钉版）"
echo ">>> 树内 Go 覆盖: ${GOLANG_OVERRIDE_REPO} @ ${GOLANG_OVERRIDE_COMMIT}"
echo ">>> 编译设备: ${DEVICE:-未指定}"

#=================================================
# [1/8] 安装编译依赖
#=================================================

echo "==== [1/8] 安装编译依赖 ===="

sudo -E apt-get -qq update

sudo -E apt-get -qq install -y \
  ack \
  antlr3 \
  aria2 \
  asciidoc \
  autoconf \
  automake \
  autopoint \
  binutils \
  bison \
  build-essential \
  bzip2 \
  ccache \
  cmake \
  cpio \
  curl \
  device-tree-compiler \
  fastjar \
  flex \
  gawk \
  gettext \
  gcc-multilib \
  g++-multilib \
  git \
  gperf \
  haveged \
  help2man \
  intltool \
  libc6-dev-i386 \
  libelf-dev \
  libglib2.0-dev \
  libgmp3-dev \
  libltdl-dev \
  libmpc-dev \
  libmpfr-dev \
  libncurses5-dev \
  libncursesw5-dev \
  libreadline-dev \
  libssl-dev \
  libtool \
  lrzsz \
  mkisofs \
  msmtp \
  ninja-build \
  p7zip \
  p7zip-full \
  patch \
  pkgconf \
  python3 \
  python3-pip \
  libpython3-dev \
  python3-ply \
  python3-docutils \
  qtbase5-dev \
  rsync \
  scons \
  squashfs-tools \
  subversion \
  swig \
  texinfo \
  unzip \
  vim \
  wget \
  xmlto \
  xxd \
  zlib1g-dev

sudo timedatectl set-timezone "Asia/Shanghai" || true

#=================================================
# [2/8] 安装宿主机 Go（编译 Mihomo 用，不用发行版自带的旧 Go）
#=================================================

echo "==== [2/8] 安装宿主机 Go ${HOST_GO_VERSION} ===="

GO_TARBALL="go${HOST_GO_VERSION}.linux-amd64.tar.gz"
rm -f "/tmp/${GO_TARBALL}"
wget -q "https://go.dev/dl/${GO_TARBALL}" -O "/tmp/${GO_TARBALL}"
sudo rm -rf /usr/local/go
sudo tar -C /usr/local -xzf "/tmp/${GO_TARBALL}"
rm -f "/tmp/${GO_TARBALL}"
export PATH="/usr/local/go/bin:${PATH}"
if [ "$(which go)" != "/usr/local/go/bin/go" ]; then
  echo "ERROR: 当前使用的不是 /usr/local/go/bin/go"
  exit 1
fi
go version
echo ">>> 宿主机 Go 环境就绪"

#=================================================
# [3/8] 拉取 LEDE 源码（默认最新 master；LEDE_COMMIT 填哈希可钉版）
#=================================================

echo "==== [3/8] 拉取源码: ${REPO_URL} ===="

rm -rf "${SRC_DIR}"

if [ -n "${LEDE_COMMIT}" ]; then
  echo ">>> 钉住提交 ${LEDE_COMMIT}"
  mkdir -p "${SRC_DIR}"
  cd "${SRC_DIR}"
  git init -q
  git remote add origin "${REPO_URL}"
  git fetch -q --depth 1 origin "${LEDE_COMMIT}"
  git checkout -q FETCH_HEAD
else
  git clone \
    --depth=1 \
    --single-branch \
    --branch "${REPO_BRANCH}" \
    "${REPO_URL}" \
    "${SRC_DIR}"
  cd "${SRC_DIR}"
fi

echo ">>> LEDE 源码目录: ${SRC_DIR}"
git log -1 --format='>>> HEAD: %H %ci %s'

#=================================================
# [4/8] 设备支持注入 + 按机型应用 DTS 分区补丁（ubi 扩容）
# 只有 DEVICE 匹配才执行，其他机型直接跳过，互不影响
# 前半段：老树没有设备定义/DTS 的机型，从 patches/ 注入
# （移植自 Mt7981-Lede main，细节见下方横幅注释）
# 后半段：ubi 扩容按内容检索替换，不依赖 patches/ 目录
# （整段沿用 Mt7981-Lede main，已在 main 上实测无问题）
#=================================================

echo "==== [4/8] 设备专属分区补丁检查: ${DEVICE:-未指定} ===="

#-------------------------------------------------
# 设备支持注入（移植自 Mt7981-Lede main 的 part1.sh）
# 最新树仍没有这几台设备的定义/DTS（X30E/X30E Pro/X60-107m/EW-6000GX Pro/XR30-itb），按 main 的机制注入：
# 复制 patches/ 里的 DTS/DTSI、往 filogic.mk 追加镜像定义、
# 按锚点修改 02_network 与 11_fix_wifi_mac（锚点计数断言保留，
# 漂移会在这里直接报错）。路径 ${GITHUB_WORKSPACE}/patches
# 在本线统一改为 ${PATCHES_DIR}；CMCC 块的适配见块内注释。
#-------------------------------------------------

#=================================================
# CMCC RAX3000Me NAND：镜像定义改为 FIT + UBI .itb
# 仅在选择该设备时修改拉取的 LEDE 源码，不影响其他机型
# （Lede-lite 适配：老树无此定义与 DTS，改为追加定义 + 注入 DTS/overlay，见块内注释）
# 参考 ImmortalWrt 的 cmcc_rax3000m_common 镜像布局
#=================================================
if [ "${DEVICE:-}" = "cmcc_rax3000me-nand" ]; then
  echo "==== 应用 CMCC RAX3000Me NAND FIT + UBI 镜像补丁 ===="
  IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"

  if [ ! -f "${IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${IMAGE_MK}"
    exit 1
  fi

  # Lede-lite 适配：老树没有 RAX3000Me 的 DTS 与 nousb overlay
  #（新版 master 才有），从 patches/ 注入；DTS 内容与上游一致，
  # 它 include 的 mt7981b-cmcc-rax3000m.dts 在老树里存在。
  # RAX3000Me 有带 USB / 不带 USB 两种硬件，同一固件通吃：
  # 不再注入 nousb overlay 关 usb_phy/xhci——无口版控制器空转无害，
  # 带口版插上就能用（USB 包由设备 config 的 # @usb 标记带入）。
  install -D -m 0644 "${PATCHES_DIR}/mt7981b-cmcc-rax3000me.dts" \
    "${SRC_DIR}/target/linux/mediatek/dts/mt7981b-cmcc-rax3000me.dts"

  python3 - "${IMAGE_MK}" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
content = path.read_text()

replacement = """define Device/cmcc_rax3000me-nand
  DEVICE_VENDOR := CMCC
  DEVICE_MODEL := RAX3000Me (NAND version)
  SUPPORTED_DEVICES := cmcc,rax3000me
  DEVICE_DTS := mt7981b-cmcc-rax3000me
  DEVICE_DTS_DIR := ../dts
  DEVICE_DTC_FLAGS := --pad 4096
  DEVICE_DTS_LOADADDR := 0x43f00000
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware kmod-usb3
  KERNEL_LOADADDR := 0x44000000
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \\
\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 116736k
  KERNEL_IN_UBI := 1
  UBOOTENV_IN_UBI := 1
  IMAGES := sysupgrade.itb
  IMAGE/sysupgrade.itb := append-kernel | \\
\tfit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | \\
\tpad-rootfs | append-metadata
endef
TARGET_DEVICES += cmcc_rax3000me-nand"""

# CCwrt-new 适配：最新树已有 cmcc_rax3000me-nand 定义，但上游是
# NMBM + sysupgrade.bin 链路（带 nousb overlay），与我们的 FIT U-Boot
# 不匹配。定义不存在则追加；已存在但不是 itb 配方则整体替换；
# 已是 itb 则跳过。绝不能因"定义已存在"就放行 bin 定义配 FIT DTS。
import re
pattern = re.compile(r"^define Device/cmcc_rax3000me-nand\n.*?^endef$", re.MULTILINE | re.DOTALL)
match = pattern.search(content)
if not match:
    if not content.endswith("\n"):
        content += "\n"
    content += "\n" + replacement + "\n"
    path.write_text(content)
    print("已追加 cmcc_rax3000me-nand 镜像定义（FIT + UBI sysupgrade.itb）")
elif "IMAGE/sysupgrade.itb :=" in match.group(0):
    print("cmcc_rax3000me-nand 已是 FIT + UBI 定义，跳过替换")
else:
    # replacement 末尾带 TARGET_DEVICES 行，替换时去掉（原文件已有该行）
    repl = replacement.rsplit("\nTARGET_DEVICES +=", 1)[0]
    content = content[:match.start()] + repl + content[match.end():]
    path.write_text(content)
    print("已替换上游 cmcc_rax3000me-nand bin 定义为 FIT + UBI sysupgrade.itb")
check = pattern.search(path.read_text())
if not check or "IMAGE/sysupgrade.itb :=" not in check.group(0) or "sysupgrade.bin" in check.group(0):
    print("ERROR: cmcc_rax3000me-nand 定义校验失败（不是 itb 配方）")
    sys.exit(1)
PY

  echo ">>> 检查补丁后的设备定义"
  grep -A28 -B1 'define Device/cmcc_rax3000me-nand' "${IMAGE_MK}"

  # 校验只看本机型定义块（全文件 grep 会被其他机型的 itb 行误放行）
  python3 - "${IMAGE_MK}" <<'PY'
import pathlib, re, sys
content = pathlib.Path(sys.argv[1]).read_text()
m = re.search(r"^define Device/cmcc_rax3000me-nand\n.*?^endef$", content, re.MULTILINE | re.DOTALL)
if not m or "IMAGES := sysupgrade.itb" not in m.group(0) or "IMAGE/sysupgrade.itb := append-kernel" not in m.group(0):
    print("ERROR: cmcc_rax3000me-nand FIT + UBI .itb 补丁校验失败")
    sys.exit(1)
PY
  echo ">>> CMCC RAX3000Me NAND FIT + UBI 补丁应用成功"
fi

#=================================================
# CMCC RAX3000M NAND：镜像定义改为 FIT + UBI .itb
# 本机刷的是 FIT 链路 U-Boot（裸 NAND 分区、ubi 114M、fit 卷，
# 2026-12-10 解包 U-Boot 分区表确认），与 RAX3000Me 同款；
# LEDE 自带定义是 NMBM + factory.bin/sysupgrade.bin 链路，
# 配 FIT U-Boot 起不来，故整体替换定义并注入裸 NAND 版 DTS。
# 仅在选择该设备时修改拉取的 LEDE 源码，不影响其他机型。
#=================================================
if [ "${DEVICE:-}" = "cmcc_rax3000m-nand" ]; then
  echo "==== 应用 CMCC RAX3000M NAND FIT + UBI 镜像补丁 ===="
  IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"

  if [ ! -f "${IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${IMAGE_MK}"
    exit 1
  fi

  # 用 patches/ 里的裸 NAND 版 DTS 覆盖 LEDE 自带同名文件
  #（LEDE 版带 mediatek,nmbm，与 FIT U-Boot 不匹配）。
  install -D -m 0644 "${PATCHES_DIR}/mt7981b-cmcc-rax3000m-nand.dts" \
    "${SRC_DIR}/target/linux/mediatek/dts/mt7981b-cmcc-rax3000m-nand.dts"

  python3 - "${IMAGE_MK}" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
content = path.read_text()

replacement = """define Device/cmcc_rax3000m-nand
  DEVICE_VENDOR := CMCC
  DEVICE_MODEL := RAX3000M (NAND version)
  DEVICE_DTS := mt7981b-cmcc-rax3000m-nand
  DEVICE_DTS_DIR := ../dts
  DEVICE_DTC_FLAGS := --pad 4096
  DEVICE_DTS_LOADADDR := 0x43f00000
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware kmod-usb3
  KERNEL_LOADADDR := 0x44000000
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \\
\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 116736k
  KERNEL_IN_UBI := 1
  UBOOTENV_IN_UBI := 1
  IMAGES := sysupgrade.itb
  IMAGE/sysupgrade.itb := append-kernel | \\
\tfit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | \\
\tpad-rootfs | append-metadata
endef"""

pattern = re.compile(
    r"^define Device/cmcc_rax3000m-nand\n.*?^endef$",
    re.MULTILINE | re.DOTALL,
)
match = pattern.search(content)
if not match:
    print("ERROR: filogic.mk 里找不到 cmcc_rax3000m-nand 定义，无法替换")
    sys.exit(1)
if "sysupgrade.itb" in match.group(0):
    print("cmcc_rax3000m-nand 已是 FIT + UBI 定义，跳过替换")
else:
    content = content[:match.start()] + replacement + content[match.end():]
    path.write_text(content)
    print("已替换 cmcc_rax3000m-nand 镜像定义（FIT + UBI sysupgrade.itb）")

# 校验：替换后的定义必须含 itb 配方且不再含 append-ubi
check = pattern.search(path.read_text())
if not check or "IMAGE/sysupgrade.itb :=" not in check.group(0) \
        or "append-ubi" in check.group(0):
    print("ERROR: cmcc_rax3000m-nand 定义校验失败")
    sys.exit(1)
PY

  echo ">>> 检查补丁后的设备定义"
  grep -A24 -B1 'define Device/cmcc_rax3000m-nand' "${IMAGE_MK}"

  echo ">>> CMCC RAX3000M NAND FIT + UBI 补丁应用成功"
fi


#=================================================
# CMCC XR30 ITB：新增 FIT + UBI .itb 机型（与 cmcc_xr30-nand 的
# bin 链路并存）。配合 Ai-Uboot 盲刷 U-Boot 的 itb-114m 布局
# （裸 NAND、ubi 114M、fit 卷）测试 bin/itb 双格式盲刷；
# DTS 写法同 RAX3000M NAND 版（无 nmbm、linux,ubi + fit 卷、
# rootdisk + bootargs-override），基础版换 XR30 的 dtsi（LED 不同）。
# 老树无此机型定义，追加定义 + 注入 DTS；02_network 补 board 名。
# 仅在选择该设备时修改拉取的 LEDE 源码，不影响其他机型。
#=================================================
if [ "${DEVICE:-}" = "cmcc_xr30-itb" ]; then
  echo "==== 应用 CMCC XR30 ITB FIT + UBI 镜像补丁 ===="
  IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"
  NETWORK_02="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"

  if [ ! -f "${IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${IMAGE_MK}"
    exit 1
  fi

  install -D -m 0644 "${PATCHES_DIR}/mt7981b-cmcc-xr30-itb.dts" \
    "${SRC_DIR}/target/linux/mediatek/dts/mt7981b-cmcc-xr30-itb.dts"

  python3 - "${IMAGE_MK}" "${NETWORK_02}" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
content = path.read_text()

replacement = """define Device/cmcc_xr30-itb
  DEVICE_VENDOR := CMCC
  DEVICE_MODEL := XR30 (ITB version)
  DEVICE_DTS := mt7981b-cmcc-xr30-itb
  DEVICE_DTS_DIR := ../dts
  DEVICE_DTC_FLAGS := --pad 4096
  DEVICE_DTS_LOADADDR := 0x43f00000
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware kmod-usb3
  KERNEL_LOADADDR := 0x44000000
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \\
\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 116736k
  KERNEL_IN_UBI := 1
  UBOOTENV_IN_UBI := 1
  IMAGES := sysupgrade.itb
  IMAGE/sysupgrade.itb := append-kernel | \\
\tfit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | \\
\tpad-rootfs | append-metadata
endef
TARGET_DEVICES += cmcc_xr30-itb"""

if "define Device/cmcc_xr30-itb" in content:
    print("cmcc_xr30-itb 定义已存在，跳过追加")
else:
    if not content.endswith("\n"):
        content += "\n"
    content += "\n" + replacement + "\n"
    path.write_text(content)
    print("已追加 cmcc_xr30-itb 镜像定义（FIT + UBI sysupgrade.itb）")

# 02_network：cmcc,xr30-itb 与 cmcc,xr30-nand 同组 LAN/WAN 口
net = pathlib.Path(sys.argv[2])
ncontent = net.read_text()
if "cmcc,xr30-itb" in ncontent:
    print("02_network 已含 cmcc,xr30-itb，跳过")
elif "\tcmcc,xr30-nand|\\\n" in ncontent:
    ncontent = ncontent.replace(
        "\tcmcc,xr30-nand|\\\n",
        "\tcmcc,xr30-nand|\\\n\tcmcc,xr30-itb|\\\n",
        1,
    )
    net.write_text(ncontent)
    print("02_network 已加入 cmcc,xr30-itb")
else:
    print("ERROR: 02_network 里找不到 cmcc,xr30-nand 锚点")
    sys.exit(1)
PY

  echo ">>> 检查补丁后的设备定义"
  grep -A24 -B1 'define Device/cmcc_xr30-itb' "${IMAGE_MK}"

  grep -q 'cmcc,xr30-itb' "${NETWORK_02}" || {
    echo "ERROR: 02_network 校验失败"
    exit 1
  }
  echo ">>> CMCC XR30 ITB FIT + UBI 补丁应用成功"
fi

#=================================================
#=================================================
# 注入设备树与镜像定义；只在选择该设备时添加
#=================================================
if [ "${DEVICE:-}" = "ruijie_rg-x30e" ]; then
  echo "==== 准备 Ruijie RG-X30E 设备支持 ===="
  RUIJIE_DTS_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30e.dts"
  RUIJIE_DTSI_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30e.dtsi"
  RUIJIE_BASE_DTSI_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30-base.dtsi"
  RUIJIE_DTS_DST_DIR="${SRC_DIR}/target/linux/mediatek/dts"
  RUIJIE_IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"

  for ruijie_dts_file in "${RUIJIE_DTS_SRC}" "${RUIJIE_DTSI_SRC}" "${RUIJIE_BASE_DTSI_SRC}"; do
    if [ ! -s "${ruijie_dts_file}" ]; then
      echo "ERROR: 找不到 Ruijie RG-X30E DTS 源文件: ${ruijie_dts_file}"
      exit 1
    fi
  done
  if [ ! -f "${RUIJIE_IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${RUIJIE_IMAGE_MK}"
    exit 1
  fi

  install -D -m 0644 "${RUIJIE_DTS_SRC}" "${RUIJIE_DTS_DST_DIR}/mt7981b-ruijie-rg-x30e.dts"
  install -D -m 0644 "${RUIJIE_DTSI_SRC}" "${RUIJIE_DTS_DST_DIR}/mt7981b-ruijie-rg-x30e.dtsi"
  install -D -m 0644 "${RUIJIE_BASE_DTSI_SRC}" "${RUIJIE_DTS_DST_DIR}/mt7981b-ruijie-rg-x30-base.dtsi"

  if ! grep -q 'define Device/ruijie_rg-x30e' "${RUIJIE_IMAGE_MK}"; then
    cat >> "${RUIJIE_IMAGE_MK}" <<'RUIJIE_DEVICE_EOF'

define Device/ruijie_rg-x30e
  DEVICE_VENDOR := Ruijie
  DEVICE_MODEL := RG-X30E
  DEVICE_DTS := mt7981b-ruijie-rg-x30e
  DEVICE_DTS_DIR := ../dts
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 112640k
  KERNEL_IN_UBI := 1
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware
  IMAGES += factory.bin
  IMAGE/factory.bin := append-ubi | check-size $$$$(IMAGE_SIZE)
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += ruijie_rg-x30e
RUIJIE_DEVICE_EOF
  fi
  RUIJIE_NETWORK="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
  if [ ! -f "${RUIJIE_NETWORK}" ]; then
    echo "ERROR: 找不到 02_network: ${RUIJIE_NETWORK}"
    exit 1
  fi
  python3 - "$RUIJIE_NETWORK" <<'PY'
import pathlib
import sys

network_path = pathlib.Path(sys.argv[1])
network = network_path.read_text()
old_network = """	ruijie,rg-x60-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" eth1
		;;"""
new_network = old_network + """
	ruijie,rg-x30e|\\
	ruijie,rg-x30e-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3" wan
		;;"""
if network.count(old_network) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 网络配置，拒绝继续")
network = network.replace(old_network, new_network, 1)

old_mac = """	ruijie,rg-x60-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
new_mac = old_mac + """
	ruijie,rg-x30e|\\
	ruijie,rg-x30e-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
if network.count(old_mac) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 有线 MAC 配置，拒绝继续")
network_path.write_text(network.replace(old_mac, new_mac, 1))
print("已配置 X30E / X30E Pro 的 LAN/WAN 接口（lan1 lan2 lan3 + wan）与有线 MAC 地址")
PY

  RUIJIE_WIFI_MAC="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/hotplug.d/ieee80211/11_fix_wifi_mac"
  if [ ! -f "${RUIJIE_WIFI_MAC}" ]; then
    echo "ERROR: 找不到 11_fix_wifi_mac: ${RUIJIE_WIFI_MAC}"
    exit 1
  fi
  python3 - "$RUIJIE_WIFI_MAC" <<'PY'
import pathlib
import sys

wifi_mac_path = pathlib.Path(sys.argv[1])
wifi_mac = wifi_mac_path.read_text()
old_wifi = "\truijie,rg-x60-pro)"
new_wifi = "\truijie,rg-x60-pro|" + chr(92) + "\n\truijie,rg-x30e|" + chr(92) + "\n\truijie,rg-x30e-pro)"
if wifi_mac.count(old_wifi) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 无线 MAC 配置，拒绝继续")
wifi_mac_path.write_text(wifi_mac.replace(old_wifi, new_wifi, 1))
print("已配置 X30E / X30E Pro 的无线 MAC 地址")
PY

  echo ">>> Ruijie RG-X30E DTS 与镜像定义已准备"
fi

if [ "${DEVICE:-}" = "ruijie_rg-x30e-pro" ]; then
  echo "==== 准备 Ruijie RG-X30E Pro 设备支持 ===="
  RUIJIE_PRO_DTS_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30e-pro.dts"
  RUIJIE_PRO_DTSI_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30e-pro.dtsi"
  RUIJIE_PRO_BASE_DTSI_SRC="${PATCHES_DIR}/mt7981b-ruijie-rg-x30-base.dtsi"
  RUIJIE_PRO_DTS_DST_DIR="${SRC_DIR}/target/linux/mediatek/dts"
  RUIJIE_PRO_IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"

  for ruijie_pro_dts_file in "${RUIJIE_PRO_DTS_SRC}" "${RUIJIE_PRO_DTSI_SRC}" "${RUIJIE_PRO_BASE_DTSI_SRC}"; do
    if [ ! -s "${ruijie_pro_dts_file}" ]; then
      echo "ERROR: 找不到 Ruijie RG-X30E Pro DTS 源文件: ${ruijie_pro_dts_file}"
      exit 1
    fi
  done
  if [ ! -f "${RUIJIE_PRO_IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${RUIJIE_PRO_IMAGE_MK}"
    exit 1
  fi

  install -D -m 0644 "${RUIJIE_PRO_DTS_SRC}" "${RUIJIE_PRO_DTS_DST_DIR}/mt7981b-ruijie-rg-x30e-pro.dts"
  install -D -m 0644 "${RUIJIE_PRO_DTSI_SRC}" "${RUIJIE_PRO_DTS_DST_DIR}/mt7981b-ruijie-rg-x30e-pro.dtsi"
  install -D -m 0644 "${RUIJIE_PRO_BASE_DTSI_SRC}" "${RUIJIE_PRO_DTS_DST_DIR}/mt7981b-ruijie-rg-x30-base.dtsi"

  if ! grep -q 'define Device/ruijie_rg-x30e-pro' "${RUIJIE_PRO_IMAGE_MK}"; then
    cat >> "${RUIJIE_PRO_IMAGE_MK}" <<'RUIJIE_PRO_DEVICE_EOF'

define Device/ruijie_rg-x30e-pro
  DEVICE_VENDOR := Ruijie
  DEVICE_MODEL := RG-X30E Pro
  DEVICE_DTS := mt7981b-ruijie-rg-x30e-pro
  DEVICE_DTS_DIR := ../dts
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 112640k
  KERNEL_IN_UBI := 1
  DEVICE_PACKAGES := kmod-mt7981-firmware mt7981-wo-firmware
  IMAGES += factory.bin
  IMAGE/factory.bin := append-ubi | check-size $$$$(IMAGE_SIZE)
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += ruijie_rg-x30e-pro
RUIJIE_PRO_DEVICE_EOF
  fi
  RUIJIE_PRO_NETWORK="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
  if [ ! -f "${RUIJIE_PRO_NETWORK}" ]; then
    echo "ERROR: 找不到 02_network: ${RUIJIE_PRO_NETWORK}"
    exit 1
  fi
  python3 - "$RUIJIE_PRO_NETWORK" <<'PY'
import pathlib
import sys

network_path = pathlib.Path(sys.argv[1])
network = network_path.read_text()
old_network = """	ruijie,rg-x60-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" eth1
		;;"""
new_network = old_network + """
	ruijie,rg-x30e|\\
	ruijie,rg-x30e-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3" wan
		;;"""
if network.count(old_network) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 网络配置，拒绝继续")
network = network.replace(old_network, new_network, 1)

old_mac = """	ruijie,rg-x60-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
new_mac = old_mac + """
	ruijie,rg-x30e|\\
	ruijie,rg-x30e-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
if network.count(old_mac) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 有线 MAC 配置，拒绝继续")
network_path.write_text(network.replace(old_mac, new_mac, 1))
print("已配置 X30E / X30E Pro 的 LAN/WAN 接口（lan1 lan2 lan3 + wan）与有线 MAC 地址")
PY

  RUIJIE_PRO_WIFI_MAC="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/hotplug.d/ieee80211/11_fix_wifi_mac"
  if [ ! -f "${RUIJIE_PRO_WIFI_MAC}" ]; then
    echo "ERROR: 找不到 11_fix_wifi_mac: ${RUIJIE_PRO_WIFI_MAC}"
    exit 1
  fi
  python3 - "$RUIJIE_PRO_WIFI_MAC" <<'PY'
import pathlib
import sys

wifi_mac_path = pathlib.Path(sys.argv[1])
wifi_mac = wifi_mac_path.read_text()
old_wifi = "\truijie,rg-x60-pro)"
new_wifi = "\truijie,rg-x60-pro|" + chr(92) + "\n\truijie,rg-x30e|" + chr(92) + "\n\truijie,rg-x30e-pro)"
if wifi_mac.count(old_wifi) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 无线 MAC 配置，拒绝继续")
wifi_mac_path.write_text(wifi_mac.replace(old_wifi, new_wifi, 1))
print("已配置 X30E / X30E Pro 的无线 MAC 地址")
PY

  echo ">>> Ruijie RG-X30E Pro DTS 与镜像定义已准备"
fi

if [ "${DEVICE:-}" = "ruijie_rg-x60-107m" ]; then
  echo "==== 准备 Ruijie RG-X60 New (107M) 设备支持 ===="
  RUIJIE_X60_DTS_SRC="${PATCHES_DIR}/mt7986a-ruijie-rg-x60-107m.dts"
  RUIJIE_X60_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-rg-x60.dtsi"
  RUIJIE_X60_BASE_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-rg-x60-base.dtsi"
  RUIJIE_X60_UBI_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-ubi-107m.dtsi"
  RUIJIE_X60_DTS_DST_DIR="${SRC_DIR}/target/linux/mediatek/dts"
  RUIJIE_X60_IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"
  RUIJIE_X60_NETWORK="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
  RUIJIE_X60_WIFI_MAC="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/hotplug.d/ieee80211/11_fix_wifi_mac"

  for required in "${RUIJIE_X60_DTS_SRC}" "${RUIJIE_X60_DTSI_SRC}" "${RUIJIE_X60_BASE_DTSI_SRC}" "${RUIJIE_X60_UBI_DTSI_SRC}" "${RUIJIE_X60_IMAGE_MK}" "${RUIJIE_X60_NETWORK}" "${RUIJIE_X60_WIFI_MAC}"; do
    if [ ! -s "${required}" ]; then
      echo "ERROR: X60 New 设备支持所需文件不存在: ${required}"
      exit 1
    fi
  done

  install -D -m 0644 "${RUIJIE_X60_DTS_SRC}" "${RUIJIE_X60_DTS_DST_DIR}/mt7986a-ruijie-rg-x60-107m.dts"
  install -D -m 0644 "${RUIJIE_X60_DTSI_SRC}" "${RUIJIE_X60_DTS_DST_DIR}/mt7986a-ruijie-rg-x60.dtsi"
  install -D -m 0644 "${RUIJIE_X60_BASE_DTSI_SRC}" "${RUIJIE_X60_DTS_DST_DIR}/mt7986a-ruijie-rg-x60-base.dtsi"
  install -D -m 0644 "${RUIJIE_X60_UBI_DTSI_SRC}" "${RUIJIE_X60_DTS_DST_DIR}/mt7986a-ruijie-ubi-107m.dtsi"

  if ! grep -q 'define Device/ruijie_rg-x60-107m' "${RUIJIE_X60_IMAGE_MK}"; then
    cat >> "${RUIJIE_X60_IMAGE_MK}" <<'RUIJIE_X60_DEVICE_EOF'

define Device/ruijie_rg-x60-107m
  DEVICE_VENDOR := Ruijie
  DEVICE_MODEL := RG-X60 New (107M)
  DEVICE_DTS := mt7986a-ruijie-rg-x60-107m
  DEVICE_DTS_DIR := ../dts
  SUPPORTED_DEVICES := ruijie,rg-x60 ruijie,rg-x60-107m
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 109568k
  KERNEL_IN_UBI := 1
  DEVICE_PACKAGES := kmod-mt7986-firmware mt7986-wo-firmware airoha-en8811h-firmware kmod-phy-airoha-en8811h
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += ruijie_rg-x60-107m
RUIJIE_X60_DEVICE_EOF
  fi

  python3 - "$RUIJIE_X60_NETWORK" "$RUIJIE_X60_WIFI_MAC" <<'PY'
import pathlib
import sys

network_path = pathlib.Path(sys.argv[1])
wifi_mac_path = pathlib.Path(sys.argv[2])

network = network_path.read_text()
old_network = """	ruijie,rg-x60-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" eth1
		;;"""
new_network = old_network + """
	ruijie,rg-x60-107m)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3" eth1
		;;"""
if network.count(old_network) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 网络配置，拒绝继续")
network = network.replace(old_network, new_network, 1)

old_mac = """	ruijie,rg-x60-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
new_mac = """	ruijie,rg-x60-pro|ruijie,rg-x60-107m)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
if network.count(old_mac) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 有线 MAC 配置，拒绝继续")
network_path.write_text(network.replace(old_mac, new_mac, 1))

wifi_mac = wifi_mac_path.read_text()
old_wifi = "\truijie,rg-x60-pro)"
new_wifi = "\truijie,rg-x60-pro|" + chr(92) + "\n\truijie,rg-x60-107m)"
if wifi_mac.count(old_wifi) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 无线 MAC 配置，拒绝继续")
wifi_mac_path.write_text(wifi_mac.replace(old_wifi, new_wifi, 1))
print("已配置 X60 New 的 LAN/WAN 接口与网卡 MAC 地址")
PY

  echo ">>> Ruijie RG-X60 New DTS、镜像和网络定义已准备"
fi

if [ "${DEVICE:-}" = "ruijie_ew-6000gx-pro" ]; then
  echo "==== 准备 Ruijie EW-6000GX Pro (107M) 设备支持 ===="
  RUIJIE_EW6000_DTS_SRC="${PATCHES_DIR}/mt7986a-ruijie-ew-6000gx-pro-107m.dts"
  RUIJIE_EW6000_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-ew-6000gx-pro.dtsi"
  RUIJIE_EW6000_BASE_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-rg-x60-base.dtsi"
  RUIJIE_EW6000_UBI_DTSI_SRC="${PATCHES_DIR}/mt7986a-ruijie-ubi-107m.dtsi"
  RUIJIE_EW6000_DTS_DST_DIR="${SRC_DIR}/target/linux/mediatek/dts"
  RUIJIE_EW6000_IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"
  RUIJIE_EW6000_NETWORK="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
  RUIJIE_EW6000_WIFI_MAC="${SRC_DIR}/target/linux/mediatek/filogic/base-files/etc/hotplug.d/ieee80211/11_fix_wifi_mac"

  for required in "${RUIJIE_EW6000_DTS_SRC}" "${RUIJIE_EW6000_DTSI_SRC}" "${RUIJIE_EW6000_BASE_DTSI_SRC}" "${RUIJIE_EW6000_UBI_DTSI_SRC}" "${RUIJIE_EW6000_IMAGE_MK}" "${RUIJIE_EW6000_NETWORK}" "${RUIJIE_EW6000_WIFI_MAC}"; do
    if [ ! -s "${required}" ]; then
      echo "ERROR: EW-6000GX Pro 设备支持所需文件不存在: ${required}"
      exit 1
    fi
  done

  install -D -m 0644 "${RUIJIE_EW6000_DTS_SRC}" "${RUIJIE_EW6000_DTS_DST_DIR}/mt7986a-ruijie-ew-6000gx-pro-107m.dts"
  install -D -m 0644 "${RUIJIE_EW6000_DTSI_SRC}" "${RUIJIE_EW6000_DTS_DST_DIR}/mt7986a-ruijie-ew-6000gx-pro.dtsi"
  install -D -m 0644 "${RUIJIE_EW6000_BASE_DTSI_SRC}" "${RUIJIE_EW6000_DTS_DST_DIR}/mt7986a-ruijie-rg-x60-base.dtsi"
  install -D -m 0644 "${RUIJIE_EW6000_UBI_DTSI_SRC}" "${RUIJIE_EW6000_DTS_DST_DIR}/mt7986a-ruijie-ubi-107m.dtsi"

  if ! grep -q 'define Device/ruijie_ew-6000gx-pro' "${RUIJIE_EW6000_IMAGE_MK}"; then
    cat >> "${RUIJIE_EW6000_IMAGE_MK}" <<'RUIJIE_EW6000_DEVICE_EOF'

define Device/ruijie_ew-6000gx-pro
  DEVICE_VENDOR := Ruijie
  DEVICE_MODEL := EW-6000GX Pro
  DEVICE_VARIANT := (107m)
  DEVICE_ALT0_VENDOR := Ruijie
  DEVICE_ALT0_MODEL := RG-X60 New
  DEVICE_ALT0_VARIANT := (107m)
  DEVICE_DTS := mt7986a-ruijie-ew-6000gx-pro-107m
  DEVICE_DTS_DIR := ../dts
  SUPPORTED_DEVICES := ruijie,ew-6000gx-pro-107m ruijie,rg-x60-new-107m
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 109568k
  KERNEL_IN_UBI := 1
  DEVICE_PACKAGES := kmod-mt7986-firmware mt7986-wo-firmware airoha-en8811h-firmware kmod-phy-airoha-en8811h
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
endef
TARGET_DEVICES += ruijie_ew-6000gx-pro
RUIJIE_EW6000_DEVICE_EOF
  fi

  python3 - "$RUIJIE_EW6000_NETWORK" "$RUIJIE_EW6000_WIFI_MAC" <<'PY'
import pathlib
import sys

network_path = pathlib.Path(sys.argv[1])
wifi_mac_path = pathlib.Path(sys.argv[2])

network = network_path.read_text()
old_network = """	ruijie,rg-x60-pro)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" eth1
		;;"""
new_network = old_network + """
	ruijie,ew-6000gx-pro*)
		ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" eth1
		;;"""
if network.count(old_network) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 网络配置，拒绝继续")
network = network.replace(old_network, new_network, 1)

old_mac = """	ruijie,rg-x60-pro)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
new_mac = """	ruijie,rg-x60-pro|ruijie,ew-6000gx-pro*)
		label_mac=$(mtd_get_mac_ascii product_info ethaddr)
		wan_mac=$label_mac
		lan_mac=$(macaddr_add "$label_mac" 1)
		;;"""
if network.count(old_mac) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 有线 MAC 配置，拒绝继续")
network_path.write_text(network.replace(old_mac, new_mac, 1))

wifi_mac = wifi_mac_path.read_text()
old_wifi = "\truijie,rg-x60-pro)"
new_wifi = "\truijie,rg-x60-pro|" + chr(92) + "\n\truijie,ew-6000gx-pro*)"
if wifi_mac.count(old_wifi) != 1:
    raise SystemExit("ERROR: 无法唯一定位 RG-X60 Pro 无线 MAC 配置，拒绝继续")
wifi_mac_path.write_text(wifi_mac.replace(old_wifi, new_wifi, 1))
print("已配置 EW-6000GX Pro 的 LAN/WAN 接口与网卡 MAC 地址")
PY

  echo ">>> Ruijie EW-6000GX Pro DTS、镜像和网络定义已准备"
fi

if [ "${DEVICE:-}" = "tenda_be12-pro" ]; then
  echo "==== 准备 Tenda BE12 Pro 设备支持 ===="
  TENDA_DTS_SRC="${PATCHES_DIR}/mt7987a-tenda-be12-pro.dts"
  TENDA_DTS_DST="${SRC_DIR}/target/linux/mediatek/dts/mt7987a-tenda-be12-pro.dts"
  TENDA_IMAGE_MK="${SRC_DIR}/target/linux/mediatek/image/filogic.mk"

  if [ ! -s "${TENDA_DTS_SRC}" ]; then
    echo "ERROR: 找不到 Tenda BE12 Pro DTS: ${TENDA_DTS_SRC}"
    exit 1
  fi
  if [ ! -f "${TENDA_IMAGE_MK}" ]; then
    echo "ERROR: 找不到 Filogic 镜像定义文件: ${TENDA_IMAGE_MK}"
    exit 1
  fi
  # tenda-mkdualimageheader：最新树上游已有此函数（2026-12-14 核对），
  # 下面保留缺失时回移植的兜底（原厂 U-Boot 校验的 16 字节头）。
  if ! grep -q 'define Build/tenda-mkdualimageheader' "${TENDA_IMAGE_MK}"; then
    cat >> "${TENDA_IMAGE_MK}" <<'TENDA_BUILD_EOF'

define Build/tenda-mkdualimageheader
	printf '%b' "\x47\x6f\x64\x31\x00\x00\x00\x00" >"$@.new"
	gzip -c "$@" | tail -c8 >>"$@.new"
	cat "$@" >>"$@.new"
	mv "$@.new" "$@"
endef
TENDA_BUILD_EOF
    echo ">>> 已回移植 tenda-mkdualimageheader"
  fi

  install -D -m 0644 "${TENDA_DTS_SRC}" "${TENDA_DTS_DST}"

  if ! grep -q 'define Device/tenda_be12-pro' "${TENDA_IMAGE_MK}"; then
    cat >> "${TENDA_IMAGE_MK}" <<'TENDA_DEVICE_EOF'

define Device/tenda_be12-pro
  DEVICE_VENDOR := Tenda
  DEVICE_MODEL := BE12 Pro
  DEVICE_DTS := mt7987a-tenda-be12-pro
  DEVICE_DTS_DIR := ../dts
  DEVICE_PACKAGES := mt7987-2p5g-phy-firmware airoha-en8811h-firmware \\
	kmod-phy-airoha-en8811h kmod-phy-mediatek-2p5g kmod-mt7992-firmware
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  KERNEL_LOADADDR := 0x40000000
  KERNEL_INITRAMFS := kernel-bin | lzma | \\
	fit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  IMAGE/sysupgrade.bin := append-kernel | tenda-mkdualimageheader | sysupgrade-tar kernel=$$@ | append-metadata
endef
TARGET_DEVICES += tenda_be12-pro
TENDA_DEVICE_EOF
  fi
  echo ">>> Tenda BE12 Pro DTS 与镜像定义已准备（最新树上游已有定义/DTS，注入自动跳过）"
fi

case "${DEVICE:-}" in

  #---------------- Ruijie RG-X60 Pro: ubi 63M -> 107M ----------------
  ruijie_rg-x60-pro)
    RUIJIE_X60_PRO_DTS="${SRC_DIR}/target/linux/mediatek/dts/mt7986a-ruijie-rg-x60-pro.dts"
    if [ ! -f "${RUIJIE_X60_PRO_DTS}" ]; then
      echo "ERROR: 找不到 ${RUIJIE_X60_PRO_DTS}"
      exit 1
    fi
    echo "==== 补丁：扩大 Ruijie RG-X60 Pro 的 ubi 分区 ===="

    # 按 label 定位 ubi，改大小为 0x6b00000 (107MiB)
    perl -0pi -e 's/(label = "ubi";\s*reg = <0x680000 )0x[0-9a-fA-F]+(>;)/${1}0x6b00000${2}/' "${RUIJIE_X60_PRO_DTS}"

    echo ">>> 补丁后的分区信息："
    grep -n -E 'partition@|label =|reg = <0x' "${RUIJIE_X60_PRO_DTS}"

    grep -q 'reg = <0x680000 0x6b00000>;' "${RUIJIE_X60_PRO_DTS}" \
      || { echo "ERROR: Ruijie ubi 补丁未生效"; exit 1; }
    echo ">>> Ruijie RG-X60 Pro 107M 补丁应用成功"
    ;;

  #---------------- H3C Magic NX30 Pro: ubi 扩容 112M ----------------
  h3c_magic-nx30-pro)
    NX30_DTS="${SRC_DIR}/target/linux/mediatek/dts/mt7981b-h3c-magic-nx30-pro.dts"
    export NX30_UBI_SIZE="0x7000000"   # 112MiB，如需其他大小改这里

    if [ ! -f "${NX30_DTS}" ]; then
      echo "ERROR: 找不到 ${NX30_DTS}"
      exit 1
    fi
    echo "==== 补丁：H3C Magic NX30 Pro ubi 扩容到 ${NX30_UBI_SIZE} ===="

    # 按 label 定位 ubi，改大小
    perl -0pi -e 's/(label = "ubi";\s*reg = <0x0*580000 )0x[0-9a-fA-F]+(>;)/$1$ENV{NX30_UBI_SIZE}$2/' "${NX30_DTS}"

    # 按 label 删除 ubi 后面的 4 个分区（含前面的注释）
    perl -0pi -e 's/(?:[ \t]*\/\*[^*]*\*\/[ \t]*\n)?[ \t]*partition\@[0-9a-fA-F]+ \{\s*label = "(?:pdt_data|pdt_data_1|exp|plugin)";.*?\};\n//gs' "${NX30_DTS}"

    echo ">>> 补丁后的分区信息："
    grep -n -E 'partition@|label =|reg = <0x' "${NX30_DTS}"

    grep -q "reg = <0x0*580000 ${NX30_UBI_SIZE}>;" "${NX30_DTS}" \
      || { echo "ERROR: NX30 Pro ubi 大小未修改成功"; exit 1; }
    if grep -q -E 'label = "(pdt_data|pdt_data_1|exp|plugin)"' "${NX30_DTS}"; then
      echo "ERROR: NX30 Pro 多余分区未删除干净"; exit 1
    fi
    echo ">>> NX30 Pro ubi 扩容完成"
    ;;

  #---------------- Nokia EA0326GMP: ubi 扩容 ----------------
  # 分区表：删除 Aos-net / bvasPlugin，ubi 改为 0x980000 / 0x7680000
  nokia_ea0326gmp)
    NOKIA_DTS="$(find "${SRC_DIR}/target/linux/mediatek" -type f -name '*nokia-ea0326gmp*.dts' 2>/dev/null | head -n1)"
    if [ -z "${NOKIA_DTS}" ] || [ ! -f "${NOKIA_DTS}" ]; then
      echo "ERROR: 找不到 Nokia EA0326GMP 的 DTS"
      exit 1
    fi
    echo "==== 补丁：Nokia EA0326GMP ubi  扩容 ===="
    echo ">>> DTS: ${NOKIA_DTS}"

    # 1) 按 label 删除 Aos-net / bvasPlugin 分区
    perl -0pi -e 's/[ \t]*partition\@[0-9a-fA-F]+ \{\s*label = "(?:Aos-net|bvasPlugin)";.*?\};\n(?:[ \t]*\n)?//gs' "${NOKIA_DTS}"

    # 2) 按 label 改写 ubi：节点名、compatible、reg
    perl -0pi -e 's/partition\@[0-9a-fA-F]+ \{(\s*)(?:compatible = "linux,ubi";\s*)?label = "ubi";(\s*)reg = <[^>]*>;/partition\@980000 {$1compatible = "linux,ubi";$1label = "ubi";$2reg = <0x980000 0x7680000>;/' "${NOKIA_DTS}"

    echo ">>> 补丁后的分区信息："
    grep -n -E 'partition@|label =|compatible = "linux,ubi"|reg = <0x' "${NOKIA_DTS}"

    grep -q 'reg = <0x980000 0x7680000>;' "${NOKIA_DTS}" \
      || { echo "ERROR: Nokia ubi 大小未修改成功"; exit 1; }
    grep -q 'compatible = "linux,ubi";' "${NOKIA_DTS}" \
      || { echo "ERROR: Nokia ubi 缺少 compatible"; exit 1; }
    if grep -q -E 'label = "(Aos-net|bvasPlugin)"' "${NOKIA_DTS}"; then
      echo "ERROR: Aos-net/bvasPlugin 未删除干净"; exit 1
    fi
    [ "$(grep -c 'partition@980000' "${NOKIA_DTS}")" -eq 1 ] \
      || { echo "ERROR: partition@980000 节点数量不是 1"; exit 1; }
    echo ">>> Nokia EA0326GMP ubi 扩容完成"
    ;;
esac

#-------------------------------------------------
# Airoha 光猫（9 台）默认网口：lan1=WAN，lan2/3/4=LAN，不用 PON
# 上游默认 lan1-4 全 LAN、pon0 当 WAN；改 02_network 锚点行，
# 出厂/恢复出厂即正确，keep-config 升级不覆盖用户改动。
# 想用 PON 拨号的用户在 LuCI 把 lan1 加回 br-lan、wan 设备改 pon0。
# 断言 an7581 恰好 2 处、an7583 恰好 1 处，防上游漂移静默错改。
#-------------------------------------------------
echo "==== Airoha 光猫默认网口改 lan1=WAN ===="
python3 - "${SRC_DIR}" <<'PY'
import pathlib
import sys

src = pathlib.Path(sys.argv[1])
old = 'ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"'
new = 'ucidef_set_interfaces_lan_wan "lan2 lan3 lan4" "lan1"'
for sub, expect in (("an7581", 2), ("an7583", 1)):
    path = src / "target/linux/airoha" / sub / "base-files/etc/board.d/02_network"
    if not path.is_file():
        raise SystemExit(f"ERROR: 找不到 {path}")
    content = path.read_text()
    count = content.count(old)
    if count != expect:
        raise SystemExit(
            f"ERROR: {path} 锚点出现 {count} 处，期望 {expect} 处，上游已漂移"
        )
    path.write_text(content.replace(old, new))
    print(f">>> {sub} 02_network 已改 lan1=WAN（{count} 处）")
PY

#=================================================
# [5/8] 写入并规范化自定义 Feeds
#=================================================

echo "==== [5/8] 规范化自定义 Feeds ===="

# scripts/feeds 优先读取 feeds.conf；不存在时才读取 feeds.conf.default。
# 必须修改实际生效的文件，不能只修改 feeds.conf.default。
FEEDS_FILE="${SRC_DIR}/feeds.conf"
if [ ! -f "${FEEDS_FILE}" ]; then
  FEEDS_FILE="${SRC_DIR}/feeds.conf.default"
fi
if [ ! -f "${FEEDS_FILE}" ]; then
  echo "ERROR: 找不到 feeds.conf 或 feeds.conf.default"
  exit 1
fi

python3 - "${FEEDS_FILE}" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
lines = path.read_text().splitlines()

# 自定义 Feed（全部拉最新，不钉版；构建日志会打印实际 HEAD）：
#   passwall          —— 最新版 PassWall（只用 sing-box 内核）
#   passwall_packages —— 最新版 sing-box 等
#   openclash         —— vernesong 官方源（luci feed 里自带的是旧版
#                        0.46.137，本线用官方最新版，见后面的去重处理）
#   istore            —— linkease iStore 软件商店（仅九台光猫选包，
#                        256MB 闪存；其余机型只拉 feed 不装包）
# 不加的 Feed 及原因：
#   luci_theme_argon（jerrykuku）—— 与 luci feed 自带 Argon 重名；
#     本线用 luci feed 的 2.4.3（已核对），不加这个 feed。
#   appfilter（destan19）—— main 的插件集里没有 oaf，不需要；
#     以后若加回 oaf，必须同时恢复复刻线的 appfilter 去重逻辑。
#   kenzok8 —— main 的插件集里没有 ddnsto，不需要；它自带大量重名包，
#     加进来只会增加重复定义风险。AirConnect 改走小包注入（见 [6/8]）。
#   pon_drivers / pon_userspace（pbs05）—— 不加。2026-12-14 核实：
#     最新 LEDE 树已自带整套 Airoha 光猫支持（target/linux/airoha
#     设备定义/DTS/PON 内核补丁），pon 包在 coolsnowwolf/packages
#     feed 的 pon/ 类别里（airoha-xpon/airoha-pon-frontends/
#     airoha-ponctl/airoha-pon-daemons/luci-app-pon），feeds.conf.default
#     本就带 packages feed。再加 pbs05 两个 feed 只会同名包重复定义。
#     [8/8] 对九台光猫做 pon 包存在性校验，缺了直接报错。
managed = {
    "passwall": "https://github.com/Openwrt-Passwall/openwrt-passwall",
    "passwall_packages": "https://github.com/Openwrt-Passwall/openwrt-passwall-packages",
    "openclash": "https://github.com/vernesong/OpenClash",
    "istore": "https://github.com/linkease/istore;main",
}

# luci feed 切到 openwrt-25.12 分支：与最新 LEDE 树配套
#（25.12 默认 apk 包管理，24.10 LuCI 与新树不匹配）。
# Argon 2.4.3-r20250722 在 25.12 分支同样存在（2026-12-14 核对）。
LUCI_LINE = "src-git luci https://github.com/coolsnowwolf/luci.git;openwrt-25.12"

feed_line = re.compile(
    r"^\s*src-[\w-]+((?:\s+--\w+(?:=\S+)?)*)\s+(\w+)(?:\s+(\S.*))?$"
)

seen = set()
output = []
duplicates = []
luci_written = False

for line_number, line in enumerate(lines, 1):
    # 注释行也要识别：luci 的 24.10 备选行本身就是注释形式
    uncommented = line.lstrip()
    if uncommented.startswith("#"):
        uncommented = uncommented[1:].strip()
    match = feed_line.match(uncommented)
    if match and match.group(2) == "luci":
        # 所有 luci 行（生效的、注释的、各分支的）统一收敛成一行 24.10
        if not luci_written:
            output.append(LUCI_LINE)
            seen.add("luci")
            luci_written = True
        continue

    active = line.split("#", 1)[0].strip()
    if not active:
        output.append(line)
        continue

    match = feed_line.match(active)
    if not match:
        output.append(line)
        continue

    name = match.group(2)

    if name in managed:
        # 自定义 Feed 由下方统一写入，避免保留源码中的旧地址或重复项。
        continue

    if name in seen:
        duplicates.append((name, line_number))
        continue

    seen.add(name)
    output.append(line)

if not luci_written:
    raise SystemExit("ERROR: feeds 文件里没找到任何 luci 行，无法切换到 openwrt-25.12 分支")

for name, url in managed.items():
    output.append(f"src-git {name} {url}")

path.write_text("\n".join(output).rstrip() + "\n")

for name, line_number in duplicates:
    print(f">>> 删除重复 Feed 定义: {name}（原第 {line_number} 行，保留首次定义）")

print(f">>> 已规范化 Feed 文件: {path}")

check_seen = set()
for line_number, line in enumerate(path.read_text().splitlines(), 1):
    active = line.split("#", 1)[0].strip()
    if not active:
        continue
    match = feed_line.match(active)
    if not match:
        continue
    name = match.group(2)
    if name in check_seen:
        raise SystemExit(f"ERROR: Feed 名称仍然重复: {name}，第 {line_number} 行")
    check_seen.add(name)

for name in managed:
    if name not in check_seen:
        raise SystemExit(f"ERROR: 缺少自定义 Feed: {name}")
if "luci" not in check_seen:
    raise SystemExit("ERROR: 缺少 luci Feed")

print(">>> Feed 名称无重复，luci 已切到 openwrt-25.12，四个自定义 Feed 均已配置")
PY

echo ">>> 生效的 Feed 配置文件: ${FEEDS_FILE}"
grep -nE '^[[:space:]]*src-' "${FEEDS_FILE}" || true
unset FEEDS_FILE

#=================================================
# [6/8] 更新 Feeds + Go 工具链覆盖 + AirConnect/TurboACC 注入 + 安装 Feeds
#=================================================

echo "==== [6/8] 更新并安装所有 Feeds ===="

cd "${SRC_DIR}"

./scripts/feeds update -a

echo ">>> 本次构建实际拉取的插件 Feed 版本（不钉版，这里留痕）："
for feed_name in passwall passwall_packages openclash istore; do
  if [ -d "${SRC_DIR}/feeds/${feed_name}/.git" ]; then
    echo ">>> ${feed_name}: $(git -C "${SRC_DIR}/feeds/${feed_name}" log -1 --format='%H %ci')"
  fi
done

# ---------- Go 工具链覆盖 ----------
# packages feed 是浮动的：写这段时它已经自带 Go 1.27.4，但浮动意味着
# 哪天回退或漂移都会让 sing-box 编译结果不可控，所以这里把 lang/golang
# 明确覆盖为 GOLANG_OVERRIDE_COMMIT 的版本（已核对为 Go 1.27.4），
# 并在覆盖后断言大版本 >= 1.27，不满足直接报错。
echo "==== 覆盖树内 Go 工具链到 1.27+ ===="
GOLANG_TMP="$(mktemp -d)"
git init -q "${GOLANG_TMP}/pkg"
cd "${GOLANG_TMP}/pkg"
git remote add origin "${GOLANG_OVERRIDE_REPO}"
git fetch -q --depth 1 origin "${GOLANG_OVERRIDE_COMMIT}"
git checkout -q FETCH_HEAD
if [ ! -f "${GOLANG_TMP}/pkg/lang/golang/golang/Makefile" ]; then
  echo "ERROR: 覆盖源里找不到 lang/golang/golang/Makefile"
  exit 1
fi
rm -rf "${SRC_DIR}/feeds/packages/lang/golang"
cp -a "${GOLANG_TMP}/pkg/lang/golang" "${SRC_DIR}/feeds/packages/lang/golang"
cd "${SRC_DIR}"
rm -rf "${GOLANG_TMP}"
GO_MK="${SRC_DIR}/feeds/packages/lang/golang/golang/Makefile"
GO_MM="$(grep -E '^GO_VERSION_MAJOR_MINOR:=' "${GO_MK}" | cut -d= -f2)"
echo ">>> 覆盖后 golang 版本: $(grep -E '^GO_VERSION_(MAJOR_MINOR|PATCH):=' "${GO_MK}" | tr '\n' ' ')"
if [ "${GO_MM}" != "1.27" ]; then
  echo "ERROR: 覆盖后的 Go 大版本是 ${GO_MM}，不是要求的 1.27（sing-box 需要新 Go）"
  exit 1
fi
echo ">>> Go 工具链覆盖完成（1.27.x）"

# ---------- AirConnect 注入 ----------
# airconnect / luci-app-airconnect 在 coolsnowwolf 的 luci、packages
# 以及 passwall / openclash / kenzok8/openwrt-packages 里都没有
#（逐个查过）；只有 kenzok8/small-package 里有（sbwml 维护）。
# 不整包引入 small-package feed（重名包太多），只把这两个目录
# 复制进 package/ 作为本地包。依赖已核对齐全：jansson 在 LEDE
# 本体 package/libs，libupnp / libflac / shine 在 packages feed。
echo "==== 注入 AirConnect 本地包 ===="
AC_TMP="$(mktemp -d)"
git init -q "${AC_TMP}/sp"
cd "${AC_TMP}/sp"
git remote add origin "${SMALL_PACKAGE_REPO}"
git fetch -q --depth 1 origin "${SMALL_PACKAGE_COMMIT}"
git checkout -q FETCH_HEAD
for ac_pkg in airconnect luci-app-airconnect; do
  if [ ! -f "${AC_TMP}/sp/${ac_pkg}/Makefile" ]; then
    echo "ERROR: small-package 源里找不到 ${ac_pkg}"
    exit 1
  fi
  rm -rf "${SRC_DIR}/package/${ac_pkg}"
  cp -a "${AC_TMP}/sp/${ac_pkg}" "${SRC_DIR}/package/${ac_pkg}"
done
cd "${SRC_DIR}"
rm -rf "${AC_TMP}"
echo ">>> AirConnect 已注入 package/（airconnect + luci-app-airconnect）"

# ---------- TurboACC 注入 ----------
# luci-app-turboacc 在 luci feed 的 openwrt-25.12 分支不存在
#（24.10 / master 有，25.12 没有，2026-12-14 实测），
# LEDE DEFAULT_PACKAGES.router 虽然引用它，defconfig 也会
# 静默丢弃——BE12 实刷确认插件和预置（硬件卸载/全锥形/BBR）
# 都没生效。照 AirConnect 先例：只从 coolsnowwolf/luci
# openwrt-24.10 分支取 applications/luci-app-turboacc 一个
# 目录复制进 package/ 作为本地包。注意其 Makefile 末尾是
# 相对路径 include ../../luci.mk（feed 里指 feed 根目录的
# luci.mk），复制到 package/ 后必须改写成
# $(TOPDIR)/feeds/luci/luci.mk，否则找不到文件构建直接挂
#（2026-12-14 实测源 Makefile 确认）；中文包
# luci-i18n-turboacc-zh-cn 由 luci.mk 按 po/zh_Hans 生成。
# 不要用 master 版：配置符号和默认值都变了。
# 依赖 kmod-ipt-offload 在 LEDE 树内，kmod-tcp-bbr 随
# INCLUDE_BBR_CCA 默认 y 拉入。base.config 已显式选包，
# part2 会硬校验，注入失败不会再静默出无 TurboACC 的固件。
echo "==== 注入 TurboACC 本地包 ===="
TA_TMP="$(mktemp -d)"
git init -q "${TA_TMP}/luci"
cd "${TA_TMP}/luci"
git remote add origin "${TURBOACC_LUCI_REPO}"
git sparse-checkout init --cone
git sparse-checkout set applications/luci-app-turboacc
git fetch -q --depth 1 origin "${TURBOACC_LUCI_BRANCH}"
git checkout -q FETCH_HEAD
echo ">>> TurboACC 源: ${TURBOACC_LUCI_REPO} @ ${TURBOACC_LUCI_BRANCH} $(git rev-parse HEAD)"
if [ ! -f "${TA_TMP}/luci/applications/luci-app-turboacc/Makefile" ]; then
  echo "ERROR: luci ${TURBOACC_LUCI_BRANCH} 源里找不到 applications/luci-app-turboacc"
  exit 1
fi
rm -rf "${SRC_DIR}/package/luci-app-turboacc"
cp -a "${TA_TMP}/luci/applications/luci-app-turboacc" "${SRC_DIR}/package/luci-app-turboacc"
sed -i 's|^include ../../luci\.mk$|include $(TOPDIR)/feeds/luci/luci.mk|' \
  "${SRC_DIR}/package/luci-app-turboacc/Makefile"
if ! grep -qx 'include $(TOPDIR)/feeds/luci/luci.mk' \
    "${SRC_DIR}/package/luci-app-turboacc/Makefile"; then
  echo "ERROR: luci-app-turboacc Makefile 的 luci.mk include 路径改写失败（上游 Makefile 变了？）"
  exit 1
fi
cd "${SRC_DIR}"
rm -rf "${TA_TMP}"
echo ">>> TurboACC 已注入 package/（luci-app-turboacc，24.10 版）"

# ---------- 安装 Feeds ----------
./scripts/feeds install -a

# ---------- TurboACC 去重：保留注入的 24.10 版 ----------
# 当前 luci feed（25.12）没有 luci-app-turboacc，install -a
# 不会装它；若将来 feed 加回同名包，安装链接会与 package/
# 里的注入版重复定义，这里撤掉 feed 版、只留注入版。
if [ -e "${SRC_DIR}/package/feeds/luci/luci-app-turboacc" ]; then
  rm -rf "${SRC_DIR}/package/feeds/luci/luci-app-turboacc"
  echo ">>> luci feed 自带 luci-app-turboacc 已撤掉，保留注入的 24.10 版"
fi

# ---------- PassWall 去重：用官方 passwall feed 替换 luci feed 自带版 ----------
# luci feed（openwrt-25.12）自带一份 luci-app-passwall，install -a 按
# feeds.conf 顺序先装了 luci 的版本，官方 passwall feed 的被跳过——
# lede-lite 试点 run #7 就死在 [8/8] 的来源校验上（6m50s）。
# 处理与下面的 OpenClash 完全一致：撤掉 luci 的安装链接，强制从
# passwall feed 重装，并校验来源。
echo "==== PassWall 去重（保留官方 passwall feed 源）===="
if [ -e "${SRC_DIR}/package/feeds/luci/luci-app-passwall" ]; then
  rm -rf "${SRC_DIR}/package/feeds/luci/luci-app-passwall"
  ./scripts/feeds install -f -p passwall luci-app-passwall
fi
if [ ! -e "${SRC_DIR}/package/feeds/passwall/luci-app-passwall" ]; then
  echo "ERROR: luci-app-passwall 没有从 passwall feed 安装成功"
  exit 1
fi
grep -E '^PKG_VERSION' "${SRC_DIR}/package/feeds/passwall/luci-app-passwall/Makefile" | head -1
echo ">>> PassWall 已确认来自官方 passwall feed"

# ---------- OpenClash 去重：用 vernesong 官方源替换 luci feed 自带旧版 ----------
# luci feed（openwrt-25.12）自带 luci-app-openclash 旧版，
# vernesong 官方 feed 是最新版（核对时 0.48.002）。两个同名包不能并存：
# install -a 时 luci feed 排在前面会先占位，这里把 luci feed 的安装
# 链接撤掉，强制从 openclash feed 重新安装，并在下面校验版本来源。
echo "==== OpenClash 去重（保留 vernesong 官方源）===="
if [ -e "${SRC_DIR}/package/feeds/luci/luci-app-openclash" ]; then
  rm -rf "${SRC_DIR}/package/feeds/luci/luci-app-openclash"
  ./scripts/feeds install -f -p openclash luci-app-openclash
fi
if [ ! -e "${SRC_DIR}/package/feeds/openclash/luci-app-openclash" ]; then
  echo "ERROR: luci-app-openclash 没有从 openclash feed 安装成功"
  exit 1
fi
grep -E '^PKG_VERSION' "${SRC_DIR}/package/feeds/openclash/luci-app-openclash/Makefile" | head -1
echo ">>> OpenClash 已确认来自 vernesong 官方 feed"

# ---------- 同名包碰撞兜底扫描 ----------
# 原理与 PassWall/OpenClash 去重相同：feeds.conf 里 LEDE 自带 feeds
#（packages/luci/routing/telephony）排在自定义 feeds 前面，
# install -a 时同名包先到先得，自定义 feed 的版本会被静默跳过。
# 本线明确要从自定义 feed 取的包（尤其 passwall_packages 的
# sing-box，版本直接决定 Go 工具链要求），若发现已被
# LEDE 的 feed 占位，一律强制改从自定义 feed 安装；装不上就报错，
# 不带病继续。只处理「确实已被别的 feed 装上」的包，其余不动。
echo "==== 同名包碰撞扫描（自定义 feed 优先）===="
for cf_feed in passwall passwall_packages openclash istore; do
  [ -d "${SRC_DIR}/feeds/${cf_feed}" ] || continue
  for cf_dir in "${SRC_DIR}/feeds/${cf_feed}"/*/; do
    [ -f "${cf_dir}Makefile" ] || continue
    cf_pkg="$(basename "${cf_dir}")"
    [ -e "${SRC_DIR}/package/feeds/${cf_feed}/${cf_pkg}" ] && continue
    for cf_other in packages luci routing telephony; do
      if [ -e "${SRC_DIR}/package/feeds/${cf_other}/${cf_pkg}" ]; then
        echo ">>> 碰撞: ${cf_pkg} 已被 ${cf_other} feed 占位，强制改从 ${cf_feed} feed 安装"
        rm -rf "${SRC_DIR}/package/feeds/${cf_other}/${cf_pkg}"
        ./scripts/feeds install -f -p "${cf_feed}" "${cf_pkg}"
        if [ ! -e "${SRC_DIR}/package/feeds/${cf_feed}/${cf_pkg}" ]; then
          echo "ERROR: ${cf_pkg} 从 ${cf_feed} feed 强制安装失败"
          exit 1
        fi
      fi
    done
  done
done
echo ">>> 同名包碰撞扫描完成"

#=================================================
# [7/8] 编译 Mihomo Meta ARM64（全机型一致，含 NX30 Pro）
#=================================================

echo "==== [7/8] 准备 Mihomo Meta 核心 ===="

cd "${SRC_DIR}"

rm -rf mihomo

git clone \
  --depth=1 \
  --single-branch \
  --branch Meta \
  https://github.com/MetaCubeX/mihomo.git \
  mihomo

cd "${SRC_DIR}/mihomo"
echo ">>> Mihomo Commit: $(git rev-parse --short HEAD)"

echo "==== 下载 Mihomo Go 依赖 ===="
go mod download

echo "==== 编译 Mihomo Meta 核心（ARM64）===="
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 \
  go build -tags with_gvisor -trimpath -ldflags "-s -w" \
  -o "${SRC_DIR}/clash_meta"

if [ ! -f "${SRC_DIR}/clash_meta" ]; then
  echo "ERROR: Mihomo 编译失败，找不到 clash_meta"
  exit 1
fi
if ! file "${SRC_DIR}/clash_meta" | grep -E "ARM aarch64|ARM64" >/dev/null 2>&1; then
  echo "ERROR: clash_meta 不是 ARM64/aarch64 可执行文件"
  file "${SRC_DIR}/clash_meta"
  exit 1
fi

mkdir -p "${SRC_DIR}/files/etc/openclash/core"
cp "${SRC_DIR}/clash_meta" "${SRC_DIR}/files/etc/openclash/core/clash_meta"
chmod 0755 "${SRC_DIR}/files/etc/openclash/core/clash_meta"
echo ">>> Mihomo ARM64 核心编译并安装成功"

cd "${SRC_DIR}"

#=================================================
# [8/8] 关键包来源校验（缺了就报错，不静默丢包）
#=================================================

echo "==== [8/8] 校验关键包来源 ===="

# Argon：用 luci feed 自带的 2.4.3-r20250722（已逐字核对）
ARGON_MK="${SRC_DIR}/package/feeds/luci/luci-theme-argon/Makefile"
if [ ! -f "${ARGON_MK}" ]; then
  echo "错误：luci feed 里找不到 luci-theme-argon，feeds 安装可能不完整"
  exit 1
fi
grep -E '^PKG_VERSION|^PKG_RELEASE' "${ARGON_MK}"
if ! grep -q '^PKG_VERSION:=2.4.3' "${ARGON_MK}"; then
  echo "错误：luci feed 的 Argon 版本不是 2.4.3"
  exit 1
fi
echo ">>> Argon 2.4.3 已就位（luci feed openwrt-25.12 分支）"

# PassWall 本体
if [ ! -e "${SRC_DIR}/package/feeds/passwall/luci-app-passwall" ]; then
  echo "错误：luci-app-passwall 不在 package/feeds/passwall 下"
  exit 1
fi
grep -E '^PKG_VERSION' "${SRC_DIR}/package/feeds/passwall/luci-app-passwall/Makefile" | head -1
echo ">>> luci-app-passwall 已就位（passwall feed 最新版）"

# sing-box：PassWall 唯一内核，必须来自 passwall_packages feed，
# 不能被 packages feed 的同名包顶替（碰撞扫描已处理，这里再验来源）。
if [ ! -e "${SRC_DIR}/package/feeds/passwall_packages/sing-box" ]; then
  echo "错误：sing-box 不是从 passwall_packages feed 安装的（同名包碰撞未处理干净）"
  exit 1
fi
grep -E '^PKG_VERSION' "${SRC_DIR}/package/feeds/passwall_packages/sing-box/Makefile" | head -1
echo ">>> sing-box 已确认来自 passwall_packages feed"

# AirConnect 注入结果
for ac_pkg in airconnect luci-app-airconnect; do
  if [ ! -f "${SRC_DIR}/package/${ac_pkg}/Makefile" ]; then
    echo "错误：${ac_pkg} 注入失败，package/ 里找不到"
    exit 1
  fi
done
echo ">>> AirConnect 本地包已就位"

# TurboACC 注入结果
if [ ! -f "${SRC_DIR}/package/luci-app-turboacc/Makefile" ]; then
  echo "错误：luci-app-turboacc 注入失败，package/ 里找不到"
  exit 1
fi
if [ -e "${SRC_DIR}/package/feeds/luci/luci-app-turboacc" ]; then
  echo "错误：package/feeds/luci 下还有 luci-app-turboacc，与注入版重复定义"
  exit 1
fi
echo ">>> TurboACC 本地包已就位（注入的 24.10 版）"

# Airoha 光猫九台: pon 包必须来自 packages feed 的 pon/ 类别
# (2026-12-14 核实自带, 不加 pbs05 feed 防重名); 缺任一直接报错,
# 不让 DEVICE_PACKAGES 里的 pon 包被 defconfig 静默丢弃。
case "${DEVICE:-}" in
  nokia_xg-040g-md-ubi|nokia_xg-040g-mf-ubi|fiberhome_hg5382a|nokia_xg-040g-tf-ubi|fiberhome_hg5585f-ct|fiberhome_hg5585f-cu|h3c_hm2004-du|znxt_zn515xg-d|znxt_zn504xg-d)
    for pon_pkg in airoha-xpon airoha-pon-frontends airoha-ponctl \
        airoha-pon-daemons luci-app-pon; do
      if [ ! -e "${SRC_DIR}/package/feeds/packages/${pon_pkg}" ]; then
        echo "错误：光猫 pon 包 ${pon_pkg} 不在 package/feeds/packages 下（packages feed 的 pon/ 类别没了？）"
        exit 1
      fi
    done
    echo ">>> Airoha pon 包已就位（packages feed pon/ 类别）"
    # iStore: 九台光猫选 luci-app-store, 必须来自 istore feed
    # (碰撞扫描一层 glob 扫不到 istore 的 luci/ 子目录, 靠这里兜底;
    #  若被 luci feed 同名包占位, 这里报错, 仿 PassWall 强制重装)。
    for istore_pkg in luci-app-store luci-lib-taskd; do
      if [ ! -e "${SRC_DIR}/package/feeds/istore/${istore_pkg}" ]; then
        echo "错误：iStore 包 ${istore_pkg} 不在 package/feeds/istore 下（istore feed 没装上或被同名包占位）"
        exit 1
      fi
    done
    grep -E '^PKG_VERSION' "${SRC_DIR}/package/feeds/istore/luci-app-store/Makefile" | head -1
    echo ">>> iStore 包已就位（istore feed）"
    ;;
esac

#=================================================
# 完成
#=================================================

echo "==============================================="
echo "       part1.sh 执行完毕"
echo "==============================================="

echo ">>> LEDE 源码:"
echo "${SRC_DIR}"

echo ">>> part1.sh 完成"

# FIT 卷机型 sysupgrade 分支：rax3000me / rax3000m-nand / xr30-itb
# 必须走 fit_do_upgrade，默认 nand_do_upgrade 写不进 fit 卷
# （2026-12-12 RAX3000Me 实测刷不进去）。锚点找不到直接失败。
PLATFORM_SH="${SRC_DIR}/target/linux/mediatek/filogic/base-files/lib/upgrade/platform.sh"
if [ ! -f "${PLATFORM_SH}" ]; then
  echo "ERROR: 找不到 platform.sh，FIT 升级分支无法插入"
  exit 1
fi
if [ -f "${PLATFORM_SH}" ]; then
  python3 - "${PLATFORM_SH}" <<'PYEOF'
import pathlib, sys
p = pathlib.Path(sys.argv[1]); s = p.read_text()
boards = ["cmcc,rax3000me", "cmcc,rax3000m-nand", "cmcc,xr30-itb"]
# 精确匹配 board 名：子串匹配会被 cmcc,rax3000me-emmc 误命中，
# 导致 rax3000me 的 FIT 分支被误判已存在而跳过（最新树实测）。
import re
def has_board(text, b):
    return re.search(r"(?<![A-Za-z0-9_,-])" + re.escape(b) + r"(?![A-Za-z0-9_-])", text) is not None
missing = [b for b in boards if not has_board(s, b)]
if missing:
    anchor = "\t*)\n\t\tnand_do_upgrade \"$1\"\n\t\t;;\n\tesac"
    if anchor not in s:
        print("ERROR: platform.sh 锚点找不到，FIT 升级分支无法插入")
        sys.exit(1)
    case = "\t" + "|\\\n\t".join(missing) + ")\n\t\tfit_do_upgrade \"$1\"\n\t\t[ \"$SAVE_CONFIG\" = \"0\" ] && ubirmvol /dev/ubi0 -N rootfs_data 2>/dev/null\n\t\t;;\n"
    s = s.replace(anchor, case + anchor, 1)
    p.write_text(s)
for b in boards:
    if not has_board(p.read_text(), b):
        print(f"ERROR: platform.sh 缺 {b} 分支")
        sys.exit(1)
print("platform.sh FIT 升级分支已确认:", ", ".join(boards))
PYEOF
fi
