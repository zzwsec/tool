# Mihomo

[官方文档](https://wiki.metacubex.one/) · [上游示例](https://github.com/MetaCubeX/mihomo/blob/Meta/docs/config.yaml)

| 文件 | 用途 |
| --- | --- |
| [config.yaml.client](config.yaml.client) | 局域网客户端，默认绑定 `192.168.5.1` |
| [config.yaml.server](config.yaml.server) | VLESS + REALITY 入站和出站规则 |
| [mihomo.service](mihomo.service) | systemd，工作目录 `/etc/mihomo` |

选一份配置保存为 `/etc/mihomo/config.yaml`，按本机网络修改地址和占位符。

```sh
mihomo -t -d /etc/mihomo && systemctl restart mihomo
```
