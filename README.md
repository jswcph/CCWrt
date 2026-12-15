# CCWrt-Empty-itb

个人实验性开发Lede固件，谢绝分享。

本分支：基于 LEDE 19ee13283（内核 6.12.93）的空固件线，固件版本名 CCWrt-Empty-itb-<YYMMDD>。
NAND 机型为 itb 格式，需 Ai-Uboot 盲刷（eMMC 机型仍为 bin）。
不含 PassWall、OpenClash、SmartDNS、UU 加速器、frpc、网络唤醒、AirConnect，
ubi 可用空间最大化，可自行安装需要的插件。
固件版本名在 `config/base.config` 顶部的 `CONFIG_VERSION_DIST` 处修改。
