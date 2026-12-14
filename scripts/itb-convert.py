#!/usr/bin/env python3
# Itb-GDQ: 把当前 DEVICE 的 filogic.mk 定义转换为 FIT(sysupgrade.itb) 配方，
# 并把其 DTS 的 nmbm 改为裸 NAND ubi。仅 NAND 机型调用（eMMC 不走这里）。
# 原则：锚点/定义/DTS 任一找不到直接失败，绝不静默跳过（Frp-GDQ 教训）。
import pathlib, re, sys

src = pathlib.Path(sys.argv[1]); device = sys.argv[2]
mk = src / "target/linux/mediatek/image/filogic.mk"
dtsdir = src / "target/linux/mediatek/dts"
if not mk.is_file():
    sys.exit(f"ERROR: 找不到 {mk}")
s = mk.read_text()
m = re.search(rf"^define Device/{re.escape(device)}\n(.*?)^endef$", s, re.S | re.M)
if not m:
    sys.exit(f"ERROR: filogic.mk 无 Device/{device} 定义，无法转 itb")
body = m.group(1)

# ubi 大小表（KiB，按 Ai-Uboot 合并布局核对 layouts-all.txt + patches DTS）；
# IMAGE_SIZE = ubi - 2MiB 坏块余量（X30E/Pro 用户定 110MiB，余量 1.5MiB）。
# 表外机型且定义无 IMAGE_SIZE 时拒绝出 itb（见下方 exit）。
UBI = {
    "abt_asr3000": 113152,              # 110.5MiB
    "cmcc_rax3000m-nand": 116736,        # 114MiB
    "cmcc_rax3000me-nand": 116736,       # 114MiB
    "cmcc_xr30": 116736,                 # 114MiB
    "cmcc_xr30-nand": 116736,            # 114MiB（手动选项）
    "cudy_tr3000-mod": 114688,           # 112MiB
    "h3c_magic-nx30-pro": 114688,        # itb-112m
    "jcg_q30-pro": 113152,               # 110.5MiB
    "netcore_n60": 117248,               # 114.5MiB
    "netcore_n60-pro": 117248,           # 114.5MiB
    "nokia_ea0326gmp": 112640,           # 110MiB
    "qihoo_360t7": 110592,               # 108MiB
    "ruijie_ew-6000gx-pro": 109568,      # 107MiB
    "ruijie_rg-x30e": 114176,            # 111.5MiB 合并布局
    "ruijie_rg-x30e-pro": 114176,        # 111.5MiB 合并布局
    "ruijie_rg-x60-107m": 109568,        # 107MiB
    "ruijie_rg-x60-pro": 109568,         # ubi-107m 布局
    "xiaomi_mi-router-ax3000t": 114688,  # itb-112m
    "xiaomi_mi-router-wr30u": 114688,    # 112MiB
    "xiaomi_redmi-router-ax6000": 112640,# 110MiB
    "tenda_be12-pro": 106496,           # 104MiB itb-104m 合并布局
}
CAP = {d: u - 2048 for d, u in UBI.items()}
CAP["ruijie_rg-x30e"] = CAP["ruijie_rg-x30e-pro"] = 112640  # 110MiB，用户定版
# 已是 FIT 的三台不重复转换
ALREADY_ITB = "sysupgrade.itb" in body
if ALREADY_ITB:
    # 已 itb 也核 IMAGE_SIZE：超 ubi-2MiB 压回（如 116736k=ubi 全量无余量）
    if device in CAP:
        nb, n = re.subn(r"IMAGE_SIZE\s*:=\s*\d+k", f"IMAGE_SIZE := {CAP[device]}k", body)
        if n and nb != body:
            s = s[:m.start(1)] + nb + s[m.end(1):]; mk.write_text(s)
            print(f"{device} IMAGE_SIZE 压到 {CAP[device]}k")
    print(f"{device} 已是 itb 定义，跳过转换")
else:
    lines = []
    for ln in body.splitlines():
        if re.match(r"\s*(IMAGES|IMAGE/|KERNEL|KERNEL_INITRAMFS|KERNEL_IN_UBI|UBOOTENV_IN_UBI|FACTORY|SYSUPGRADE)", ln):
            continue
        if "IMAGE_SIZE" in ln and device in CAP:
            ln = f"  IMAGE_SIZE := {CAP[device]}k"
        lines.append(ln)
    if not any("IMAGE_SIZE" in ln for ln in lines):
        if device not in CAP:
            sys.exit(f"ERROR: {device} 无 IMAGE_SIZE 且不在 ubi 表，拒绝无上限出 itb（先人工核分区）")
        lines.append(f"  IMAGE_SIZE := {CAP[device]}k")
        print(f"{device} 定义无 IMAGE_SIZE，按 ubi 表补 {CAP[device]}k")
    if not any("SUPPORTED_DEVICES" in ln for ln in lines):
        lines.append("  SUPPORTED_DEVICES := $(DEVICE_NAME)")  # 占位，下方按 DTS compatible 修正
    lines += [
        "  KERNEL := kernel-bin | gzip",
        "  KERNEL_INITRAMFS := kernel-bin | lzma | \\",
        "\tfit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k",
        "  KERNEL_INITRAMFS_SUFFIX := -recovery.itb",
        "  KERNEL_IN_UBI := 1",
        "  IMAGES := sysupgrade.itb",
        "  IMAGE/sysupgrade.itb := append-kernel | \\",
        "\tfit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-static-with-rootfs | \\",
        "\tpad-rootfs | append-metadata | check-size $$$$(IMAGE_SIZE)",
    ]
    s = s[:m.start(1)] + "\n".join(lines) + "\n" + s[m.end(1):]
    mk.write_text(s)
    print(f"{device} 已转 sysupgrade.itb 配方")

# DTS：去 nmbm、ubi 分区确保 linux,ubi；board_name 取 compatible 首项
# DEVICE_DTS 只从本机型定义块取：子串 split 会先命中 cmcc_xr30-nand 等同前缀定义
_dm = re.search(r"DEVICE_DTS\s*:=\s*(\S+)", body)
if not _dm:
    sys.exit(f"ERROR: Device/{device} 无 DEVICE_DTS")
dts_name = _dm.group(1)
dts = dtsdir / f"{dts_name}.dts"
if not dts.is_file():
    sys.exit(f"ERROR: 找不到 DTS {dts}")
# 本机型 DTS 及其 include 的 dtsi（单机型构建，改共享 dtsi 不影响其他机型产物）
files = [dts] + [dtsdir / inc for inc in re.findall(r'#include\s+"([^"]+\.dtsi)"', dts.read_text())
                 if (dtsdir / inc).is_file()]
board = None
for f in files:
    t = f.read_text(); orig = t
    # spi-nand 去 nmbm（FIT U-Boot 裸 NAND，内核开 NMBM 会映射不一致 panic）
    t = t.replace('"mediatek,nmbm", ', "").replace(', "mediatek,nmbm"', "")
    t = re.sub(r'compatible\s*=\s*"mediatek,nmbm";\n', "", t)
    t = re.sub(r'\n\s*mediatek,nmbm;', "", t)
    if f == dts:
        # 锚定行首：注释里也有 compatible = "linux,ubi" 字样，不能命中
        cm = re.search(r'^\s*compatible\s*=\s*"([^"]+)"', t, re.M)
        if cm: board = cm.group(1)
    if t != orig:
        f.write_text(t); print(f"DTS 去 nmbm: {f.name}")
# ubi 分区注入 linux,ubi + fit 卷；chosen 注入 rootdisk（对齐 rax3000me 实测写法）
joined = "".join(f.read_text() for f in files)
if ALREADY_ITB:
    # 已 itb 机型 DTS 自带 fit 卷/rootdisk，只核对不注入
    if 'volname = "fit"' not in joined or "rootdisk =" not in joined:
        sys.exit(f"ERROR: {device} 已是 itb 定义但 DTS 缺 fit 卷/rootdisk，拒绝静默出厂")
    print(f"{device} DTS 已含 fit 卷/rootdisk，跳过注入")
elif 'volname = "fit"' not in joined:
    done = False
    for f in files:
        t = f.read_text()
        m = re.search(r'(partition@[0-9a-fA-F]+ \{[^}]*?label = "ubi";[^}]*?reg = <[^>]*>;)', t, re.S)
        if m:
            ins = m.group(1) + '\n\t\t\t\tcompatible = "linux,ubi";\n\t\t\t\tvolumes { ubi_rootdisk: ubi-volume-fit { volname = "fit"; }; };'
            f.write_text(t[:m.start(1)] + ins + t[m.end(1):]); done = True
            print(f"ubi fit 卷注入: {f.name}"); break
    if not done:
        sys.exit("ERROR: DTS 找不到 label=ubi 分区，无法注入 fit 卷")
if not ALREADY_ITB and "rootdisk =" not in dts.read_text():
    t = dts.read_text()
    t = re.sub(r'(compatible\s*=\s*"[^"]+"[^;]*;)',
               r'\1\n\tchosen { bootargs-override = "root=/dev/fit0 rootwait"; rootdisk = <&ubi_rootdisk>; };',
               t, count=1)
    dts.write_text(t); print("chosen rootdisk 已注入")
if not board:
    sys.exit(f"ERROR: {dts.name} 无 compatible，无法确定 board_name")
# SUPPORTED_DEVICES 修正为真实 board_name
s = mk.read_text()
s = re.sub(rf"(define Device/{re.escape(device)}\n(?:.*\n)*?\s*SUPPORTED_DEVICES\s*:=\s*).*",
           rf"\g<1>{board}", s, count=1)
mk.write_text(s)
(src / ".itb-board").write_text(board)
print(f"{device} board_name={board}，SUPPORTED_DEVICES 已对齐")
