# CCWrt-Master-TK-Bin

个人实验性开发 Lede 固件，谢绝分享。

本分支：由 CCWrt-Master-Bin 复制，只编 Tenda BE12 Pro（MT7987）单机型，
基于最新 LEDE master（内核 6.18、LuCI openwrt-25.12），插件/设置与
Master-Bin 一致，自带 TK 多 WiFi 节点绑定功能（手动生成）。
构建时 workflow 的 lede_commit 留空 = 拉最新 master；填哈希可钉版复现。

## 命名

- 固件文件：`CCWrt-Master-TK-Bin-<YYMMDD>-tenda_be12-pro.bin`
- 系统内版本显示（DISTRIB_ID）：`CCWrt-Master-TK-Bin-<YYMMDD>`
- Release 标题：`CCWrt-Master-TK-Bin-<YYYYMMDD>-<构建号>`，tag `ccwrt-master-tk-bin-<YYYYMMDD>-<构建号>`
- 主机名 TikTok-OpenWrt，Argon 主色 #244566。

## TK 功能

开机不自动生成。进 LuCI 服务 → TK 节点绑定，点「一键生成 10 套 WiFi
链路」，生成 TK01~TK10（密码 password）：**TK01~TK05 在 5G，
TK06~TK10 在 2.4G**。每个 SSID 对应一个接口（wifi1 起，静态
192.168.11.1 起）、独立 DHCP、都在 lan 区域；PassWall 访问控制生成
对应规则（代理模式、访问控制主开关默认开，PassWall 主开关不需要
打开）。默认 SSID 保留作管理口。生成 5 套时 TK01~TK03 在 5G、
TK04~TK05 在 2.4G，TK06~TK10 停用但配置和绑定保留。

用法：生成后在 PassWall 里导入节点，回 TK 节点绑定页点「按顺序绑定
节点」按导入顺序填入（分流总节点/负载均衡自动排除）；也可以逐行
下拉手动选择，或「取消全部绑定」重排。每条访问控制规则代理模式为
全局代理。连哪个 WiFi，就走哪个节点。

清除所有 WiFi 链路：LuCI 同页面顶部点「清除所有 WiFi 链路」（有确认
框），或终端 `tk-setup --clear` 后 reload 服务——TK 的 SSID、接口、
DHCP、访问控制规则全部删除，恢复到未生成状态；默认 SSID 和已导入
节点保留。
