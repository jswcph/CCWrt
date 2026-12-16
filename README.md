# CCWrt-Master-Bin

个人实验性开发 Lede 固件，谢绝分享。

本分支：基于最新 LEDE master（不再钉版，内核 6.18、LuCI openwrt-25.12）的固件线，
设备/插件/设置与 CCWrt-GDQ-Bin 一致，另含 Tenda BE12 Pro（MT7987，最新树上游已有支持）。
原名 CCWrt-New，2026-12-17 改名 CCWrt-Master-Bin；cmcc_rax3000m-nand / cmcc_rax3000me-nand
同步改 bin（NMBM，配 Ai-Uboot bin-114m），不再出 itb（Airoha 光猫九台仍 itb）。
构建时 workflow 的 lede_commit 留空 = 拉最新 master；填哈希可钉版复现。

## 命名

- 固件文件：`CCWrt-Master-Bin-<YYMMDD>-<机型>.bin/.itb`
- 系统内版本显示（DISTRIB_ID）：`CCWrt-Master-Bin-<YYMMDD>`
- Release 标题：`CCWrt-Master-Bin-<YYYYMMDD>-<构建号>`，tag `ccwrt-master-bin-<YYYYMMDD>-<构建号>`
- 改名改三处：`config/base.config` 的 `CONFIG_VERSION_DIST`、
  `scripts/part2.sh` 的版本改写与品牌校验、
  `.github/workflows/Build-CCwrt.yml` 的产物/artifact/Release 前缀。

另含九台 Airoha 光猫（最新树 airoha target 全部带 PON 栈的型号）：
Nokia XG-040G-MD/TF、XG-040G-MF（AN7583）、烽火 HG5382A、HG5585F-CT/CU、
H3C HM2004-DU、ZNXT ZN515XG-D/ZN504XG-D（其余 AN7581），
产物 sysupgrade.itb，带 PON（luci-app-pon），部分带 MT7916 WiFi。
注意：PON 驱动只测过 XG-PON / 10G-EPON，GPON 线路注册不上；
刷机走 an758x 自己的 preloader/bl31-uboot + UBI 布局，
身份分区（bosa/ri/factory）不能动。
