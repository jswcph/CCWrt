#!/usr/bin/env python3
# Itb-GDQ: 把当前 DEVICE 的 filogic.mk 定义转换为 FIT(sysupgrade.itb) 配方，
# 并把其 DTS 的 nmbm 改为裸 NAND ubi。仅 NAND 机型调用（eMMC/BE12 不走这里）。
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

# IMAGE_SIZE 上限表（KiB）：X30E/Pro 原 114688k > ubi 111.5MiB，压到 108MiB 留坏块余量
CAP = {"ruijie_rg-x30e": 110592, "ruijie_rg-x30e-pro": 110592}
# 已是 FIT 的三台不重复转换
if "sysupgrade.itb" in body:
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
        sys.exit(f"ERROR: {device} 无 IMAGE_SIZE，拒绝无上限出 itb（先人工核分区）")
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
dts_name = re.search(r"DEVICE_DTS\s*:=\s*(\S+)", mk.read_text().split(f"define Device/{device}")[1]).group(1)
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
    if f == dts:
        cm = re.search(r'compatible\s*=\s*"([^"]+)"', t)
        if cm: board = cm.group(1)
    if t != orig:
        f.write_text(t); print(f"DTS 去 nmbm: {f.name}")
# ubi 分区注入 linux,ubi + fit 卷；chosen 注入 rootdisk（对齐 rax3000me 实测写法）
joined = "".join(f.read_text() for f in files)
if 'volname = "fit"' not in joined:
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
if "rootdisk =" not in dts.read_text():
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
