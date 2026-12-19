# CCWrt-Master-Empty-Bin

个人实验性开发Lede固件，谢绝分享。

本分支：基于最新 LEDE master（内核 6.18、LuCI openwrt-25.12）的空固件线，
固件版本名 CCWrt-Master-Empty-Bin-<YYMMDD>，机型与 CCWrt-Master-Bin 一致
（含 Tenda BE12 Pro 与九台 Airoha 光猫）。
NAND 机型为 bin 格式，需 Ai-Uboot 盲刷（光猫仍为 itb，eMMC 机型为 bin）。
不含 PassWall、OpenClash、SmartDNS、UU 加速器、frpc、网络唤醒、AirConnect，
ubi 可用空间最大化，可自行安装需要的插件（apk 默认放行无签名包；
九台光猫保留 iStore 商店）。
固件版本名在 `config/base.config` 顶部的 `CONFIG_VERSION_DIST` 处修改。
