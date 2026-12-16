#!/usr/bin/env python3
# CCWrt-Empty-itb: 把当前 DEVICE 的 filogic.mk 定义转换为 FIT(sysupgrade.itb) 配方，
# 并把其 DTS 的 nmbm 改为裸 NAND ubi。仅 NAND 机型调用（eMMC 不走这里）。
# 原则：锚点/定义/DTS 任一找不到直接失败，绝不静默跳过（CCWrt-GDQ-Bin 教训）。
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
    "qihoo_360t7": 116224,               # 113.5MiB itb-113m
    "ruijie_ew-6000gx-pro": 115712,      # 113MiB itb-113m
    "ruijie_rg-x30e": 114176,            # 111.5MiB 合并布局
    "ruijie_rg-x30e-pro": 114176,        # 111.5MiB 合并布局
    "ruijie_rg-x60-107m": 115712,        # 113MiB itb-113m（机型名保留，布局已扩）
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
    if "fitblk" not in body:
        lines.append("  DEVICE_PACKAGES += fitblk")  # 系统内升级释放 /dev/fit0
    if "BLOCKSIZE" not in body:
        lines.append("  BLOCKSIZE := 128k")
    if "PAGESIZE" not in body:
        lines.append("  PAGESIZE := 2048")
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
# 递归跟 include（.dts/.dtsi 都跟）：nmbm 可能藏在二级 include 里
# （cudy include 的是 v1.dts，x30e 的 nmbm 在 x30-base.dtsi），只扫一层会漏删。
files, _seen, _queue = [], set(), [dts]
while _queue:
    _f = _queue.pop(0)
    if _f in _seen or not _f.is_file():
        continue
    _seen.add(_f); files.append(_f)
    for _inc in re.findall(r'#include\s+"([^"]+\.dtsi?)"', _f.read_text()):
        if (dtsdir / _inc).is_file():
            _queue.append(dtsdir / _inc)
board = None
for f in files:
    t = f.read_text(); orig = t
    # spi-nand 去 nmbm（FIT U-Boot 裸 NAND，内核开 NMBM 会映射不一致 panic）
    t = t.replace('"mediatek,nmbm", ', "").replace(', "mediatek,nmbm"', "")
    t = re.sub(r'compatible\s*=\s*"mediatek,nmbm";\n', "", t)
    t = re.sub(r'\n\s*mediatek,nmbm;', "", t)
    # bmt-* 是 NMBM 参数，去 nmbm 后一并删，避免残留误导/内核误读
    t = re.sub(r'\n\s*mediatek,bmt-max-(?:ratio|reserved-blocks)\s*=\s*<[^>]*>;', "", t)
    if f == dts:
        # 锚定行首：注释里也有 compatible = "linux,ubi" 字样，不能命中
        cm = re.search(r'^\s*compatible\s*=\s*"([^"]+)"', t, re.M)
        if cm: board = cm.group(1)
    if t != orig:
        f.write_text(t); print(f"DTS 去 nmbm: {f.name}")
# ubi 分区注入 linux,ubi + fit 卷；chosen 注入 rootdisk（对齐 rax3000me 实测写法）
# DTS 语法：属性必须在子节点之前。注入的属性一律放节点开头，子节点放节点末尾；
# 已有 compatible 的分区（如 Nokia part1 已注入）不重复注入，否则 duplicate compatible。
def _node_end(t, open_idx):
    """t[open_idx] == '{'，返回配对 '}' 的下标（跳过字符串与注释）。"""
    depth, i = 0, open_idx
    while i < len(t):
        c = t[i]
        if c == '"':
            i += 1
            while i < len(t) and t[i] != '"':
                i += 2 if t[i] == '\\' else 1
        elif t.startswith('//', i):
            i = t.find('\n', i)
            if i < 0: break
        elif t.startswith('/*', i):
            i = t.find('*/', i)
            if i < 0: break
            i += 1
        elif c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1

def _top_level(block):
    """只保留节点自身层级的文本（去掉子节点内容），用于查本层属性。"""
    out, depth, i = [], 0, 0
    while i < len(block):
        c = block[i]
        if c == '"':
            j = i + 1
            while j < len(block) and block[j] != '"':
                j += 2 if block[j] == '\\' else 1
            if depth == 0: out.append(block[i:j + 1])
            i = j + 1; continue
        if c == '{': depth += 1
        elif c == '}': depth -= 1
        elif depth == 0: out.append(c)
        i += 1
    return "".join(out)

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
        for m in re.finditer(r'partition@[0-9a-fA-F]+\s*\{', t):
            end = _node_end(t, m.end() - 1)
            if end < 0:
                continue
            block = t[m.end():end]
            if 'label = "ubi";' not in _top_level(block):
                continue
            # compatible 放节点开头（已有则不重复）；volumes 子节点放节点末尾
            if not re.search(r'(?m)^\s*compatible\s*=', _top_level(block)):
                block = '\n\t\t\t\tcompatible = "linux,ubi";' + block
            vm = re.search(r'\bvolumes\s*\{', block)
            if vm:  # 已有 volumes 子节点：fit 卷注入其内部，不再建第二个 volumes
                block = (block[:vm.end()] +
                         ' ubi_rootdisk: ubi-volume-fit { volname = "fit"; };' +
                         block[vm.end():])
            else:
                block += '\n\t\t\t\tvolumes { ubi_rootdisk: ubi-volume-fit { volname = "fit"; }; };\n\t\t\t'
            f.write_text(t[:m.end()] + block + t[end:]); done = True
            print(f"ubi fit 卷注入: {f.name}"); break
        if done:
            break
    if not done:
        sys.exit("ERROR: DTS 找不到 label=ubi 分区，无法注入 fit 卷")
if not ALREADY_ITB and "rootdisk =" not in joined:
    t = dts.read_text()
    props = ""
    if "bootargs-override =" not in joined:
        props += '\n\t\tbootargs-override = "root=/dev/fit0 rootwait";'
    props += '\n\t\trootdisk = <&ubi_rootdisk>;'
    cm = re.search(r'(?m)^[ \t]*chosen\s*\{', t)
    if cm:
        # 已有 chosen：属性注入节点开头（在任何子节点之前）
        t = t[:cm.end()] + props + t[cm.end():]
    else:
        # 无 chosen：在根节点末尾建 chosen 子节点。绝不能插在 root 的
        # compatible 之后——model 等属性还在后面，会报
        # "Properties must precede subnodes"（x60-107m/ew-6000gx-pro #46 实测）。
        rm = re.search(r'(?m)^/\s*\{', t)
        rend = _node_end(t, rm.end() - 1) if rm else -1
        node = f'\n\tchosen {{{props}\n\t}};\n'
        t = t[:rend] + node + t[rend:] if rend >= 0 else t + f'\n/ {{{node}}};\n'
    dts.write_text(t); print("chosen rootdisk 已注入")
# 已是 itb 的机型也要保证 fitblk 在（part1 的 CMCC 定义已带，这里兜底）
s = mk.read_text()
m = re.search(rf"^define Device/{re.escape(device)}\n(.*?)^endef$", s, re.S | re.M)
if m and "fitblk" not in m.group(1):
    s = s[:m.end(1)] + "  DEVICE_PACKAGES += fitblk\n" + s[m.end(1):]
    mk.write_text(s)
    print(f"{device} 补 DEVICE_PACKAGES += fitblk")
# 硬校验：DTS ubi 分区大小必须与 Ai-Uboot 布局表一致。
# 2026-12-16 实机教训：360t7/q30/nokia 等 6 台 DTS 与 U-Boot ubi 大小
# 不一致，U-Boot 按 layout 写 UBI、内核按 DTS attach，卷表对不上不启动。
# 以后任一机型对不上直接停编，不许静默出厂。
if device in UBI:
    _joined = "".join(f.read_text() for f in files)
    _um = re.search(r'label = "ubi";\s*reg = <0x[0-9a-fA-F]+ (0x[0-9a-fA-F]+)>;', _joined)
    if not _um:
        sys.exit(f"ERROR: {device} DTS 找不到 ubi reg，无法核对 ubi 大小")
    _dts_kib = int(_um.group(1), 16) // 1024
    if _dts_kib != UBI[device]:
        sys.exit(f"ERROR: {device} DTS ubi {_dts_kib}KiB != Ai-Uboot 布局 {UBI[device]}KiB，"
                 "先对齐 DTS/part1 扩容再编")
    _nc = re.sub(r"//[^\n]*", "", _joined)  # 注释里提到 nmbm 不算残留
    if "mediatek,nmbm" in _nc or "mediatek,bmt-" in _nc:
        sys.exit(f"ERROR: {device} DTS 仍残留 nmbm/bmt 属性，裸 NAND 映射不一致")
    print(f"{device} ubi 大小核对通过: {_dts_kib}KiB")
if not board:
    sys.exit(f"ERROR: {dts.name} 无 compatible，无法确定 board_name")
# SUPPORTED_DEVICES 修正为真实 board_name，只在本机型定义块内改
# （无界正则会越过 endef 污染下一个机型的 SUPPORTED_DEVICES）；
# 原有备选名保留在 board 之后。
s = mk.read_text()
m = re.search(rf"^define Device/{re.escape(device)}\n(.*?)^endef$", s, re.S | re.M)
if not m:
    sys.exit(f"ERROR: filogic.mk 无 Device/{device} 定义，SUPPORTED_DEVICES 无法对齐")
body = m.group(1)
sm = re.search(r"(?m)^(\s*SUPPORTED_DEVICES\s*:=\s*)(.*)$", body)
alts = []
if sm:
    alts = [x for x in sm.group(2).split() if x not in (board, "$(DEVICE_NAME)")]
    body = body[:sm.start()] + sm.group(1) + " ".join([board] + alts) + body[sm.end():]
else:
    body = body.rstrip("\n") + f"\n  SUPPORTED_DEVICES := {board}\n"
s = s[:m.start(1)] + body + s[m.end(1):]
mk.write_text(s)
(src / ".itb-board").write_text(board)
print(f"{device} board_name={board}，SUPPORTED_DEVICES 已对齐")
