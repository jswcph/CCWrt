# CCwrt-new

个人实验性开发 Lede 固件，谢绝分享。

本分支：基于最新 LEDE master（不再钉版，内核 6.18、LuCI openwrt-25.12）的固件线，
设备/插件/设置与 Frp-GDQ 一致，另含 Tenda BE12 Pro（MT7987，最新树上游已有支持）。
构建时 workflow 的 lede_commit 留空 = 拉最新 master；填哈希可钉版复现。
固件版本名是 **CCwrt-GDQ**（分支名 CCwrt-new 不进固件名），
在 `config/base.config` 顶部的 `CONFIG_VERSION_DIST` 处修改。

## 命名规则（所有 GDQ 分支通用）

带全套插件（PassWall、OpenClash、SmartDNS、网络唤醒、AirConnect
隔空播放、frpc 客户端、UU 加速器等）的固件，名字一律
`<前缀>-GDQ-<年月日>-<机型>`，前缀按固件线取（Frp / Itb / CCwrt），
不按分支名取：

- 固件文件：`CCwrt-GDQ-<YYMMDD>-<机型>.bin/.itb`
- 系统内版本显示（DISTRIB_ID）：`CCwrt-GDQ-<YYMMDD>`
- Release 标题：`CCwrt-GDQ-<YYYYMMDD>-<构建号>`，tag `ccwrt-gdq-<YYYYMMDD>-<构建号>`
- 新建分支时照此改三处：`config/base.config` 的
  `CONFIG_VERSION_DIST`、`scripts/part2.sh` 的版本改写与品牌校验、
  `.github/workflows/Build-CCwrt.yml` 的产物/artifact/Release 前缀。

另含九台 Airoha 光猫（最新树 airoha target 全部带 PON 栈的型号）：
Nokia XG-040G-MD/TF、XG-040G-MF（AN7583）、烽火 HG5382A、HG5585F-CT/CU、
H3C HM2004-DU、ZNXT ZN515XG-D/ZN504XG-D（其余 AN7581），
产物 sysupgrade.itb，带 PON（luci-app-pon），部分带 MT7916 WiFi。
注意：PON 驱动只测过 XG-PON / 10G-EPON，GPON 线路注册不上；
刷机走 an758x 自己的 preloader/bl31-uboot + UBI 布局，
身份分区（bosa/ri/factory）不能动。
