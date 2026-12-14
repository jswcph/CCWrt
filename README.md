# CCwrt-new

个人实验性开发 Lede 固件，谢绝分享。

本分支：基于最新 LEDE master（不再钉版，内核 6.18、LuCI openwrt-25.12）的固件线，
设备/插件/设置与 Frp-GDQ 一致，另含 Tenda BE12 Pro（MT7987，最新树上游已有支持）。
构建时 workflow 的 lede_commit 留空 = 拉最新 master；填哈希可钉版复现。
固件版本名在 `config/base.config` 顶部的 `CONFIG_VERSION_DIST` 处修改。

另含三台 Airoha 光猫：Nokia XG-040G-MD（AN7581）、XG-040G-MF（AN7583）、
烽火 HG5382A（AN7581），产物 sysupgrade.itb，带 PON（luci-app-pon）。
注意：PON 驱动只测过 XG-PON / 10G-EPON，GPON 线路注册不上；
刷机走 an758x 自己的 preloader/bl31-uboot + UBI 布局，
身份分区（bosa/ri/factory）不能动。
