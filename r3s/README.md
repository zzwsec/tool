# NanoPi R3S

Debian / Ubuntu 手动部署 · [FriendlyELEC 固件](https://dl.friendlyelec.com/nanopir3s)

| 方案 | 接入方式 |
| --- | --- |
| [主路由](main-router/) | 直连光猫，负责 PPPoE、DHCP、DNS 和透明代理 |
| [旁路由](side-router/) | 保留现有网关和 DHCP，按设备接入 Mihomo |

直接写卡启动见 [Alpine 主路由镜像](https://github.com/zzwsec/r3s)。
