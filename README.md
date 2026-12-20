# CCWrt-TK-Bin

个人实验性开发Lede固件，谢绝分享。

本分支：由 CCWrt-GDQ-Bin 复制，基于 LEDE 19ee13283（内核 6.12.93）的全插件固件线，
固件版本名 CCWrt-TK-Bin-<YYMMDD>，自带 TK 多 WiFi 节点绑定功能（手动生成）。

## TK 功能

开机不自动生成。进 LuCI 服务 → TK 节点绑定，点「一键生成 5 套 WiFi
链路」或「一键生成 10 套 WiFi 链路」（256MB 机型建议 5 套，512MB
机型建议 10 套，页面有本机型默认提示），立即生成 TK01 起的多个 WiFi
（密码 password），每个 SSID 对应一个接口（wifi1 起，静态
192.168.11.1 起）、独立 DHCP、都在 lan 区域；PassWall 访问控制生成
对应条数规则（代理模式、访问控制主开关默认开，PassWall 主开关不需要
打开）。默认 SSID 保留作管理口。生成 10 套后再生成 5 套，TK06~TK10
停用但配置和绑定保留，再生成 10 套恢复。

用法：生成后在 PassWall 里导入节点（手动单条或订阅都可以），回 TK
节点绑定页点「按顺序绑定节点」按导入顺序填入（分流总节点/负载均衡
自动排除）；也可以逐行下拉手动选择，或「取消全部绑定」重排。每条访问
控制规则代理模式为全局代理。连哪个 WiFi，就走哪个节点。SSID、接口名
可改，对照表动态跟随，绑定按序号对应不受改名影响。

## 机型分组

256MB 机型 5 个 TK（TK01~TK02 在 2.4G，TK03~TK05 在 5G）：
abt_asr3000、h3c_magic-nx30-pro、jcg_q30-pro、netcore_n60、
nokia_ea0326gmp、qihoo_360t7、ruijie_rg-x30e、ruijie_rg-x30e-pro、
xiaomi_mi-router-ax3000t、xiaomi_mi-router-wr30u

512MB 机型 10 个 TK（TK01~TK05 在 2.4G，TK06~TK10 在 5G）：
cmcc_rax3000m-nand、cmcc_rax3000m-emmc、cmcc_rax3000me-nand、
cmcc_xr30-nand、cmcc_xr30-emmc、cudy_tr3000-mod、netcore_n60-pro、
ruijie_ew-6000gx-pro、ruijie_rg-x60-107m、ruijie_rg-x60-pro、
xiaomi_redmi-router-ax6000

清除所有 WiFi 链路：LuCI 同页面顶部点「清除所有 WiFi 链路」（有确认框），或终端 `tk-setup --clear` 后 reload 服务——TK 的 SSID、接口、DHCP、访问控制规则全部删除，恢复到未生成状态；默认 SSID 和已导入节点保留。区别于「取消全部绑定」（只清节点、规则保留禁用）和生成 5 套缩减（TK06~TK10 停用保留）。
