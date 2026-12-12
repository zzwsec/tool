# Hysteria 2

[服务端配置](https://v2.hysteria.network/zh/docs/advanced/Full-Server-Config/) · [安装脚本](install.sh) · amd64 / arm64

## 📦 安装

支持 apt、dnf 和 apk。默认生成公网 IP 自签证书，监听 `443/udp`，安装后输出 Mihomo 配置和分享链接。

```sh
curl -fsSL -Y 1024 https://raw.githubusercontent.com/zzwsec/tool/main/hy2/install.sh | sh
```

### Cloudflare ACME

脚本会创建或更新域名的 A 记录，指向本机公网 IPv4 并关闭代理。`-d`、`-t`、`-e` 需同时传入。

```sh
curl -fsSL -Y 1024 https://raw.githubusercontent.com/zzwsec/tool/main/hy2/install.sh |
    sh -s -- -d hy.example.com -t "$CF_API_TOKEN" -e admin@example.com
```

## ⚙️ 参数

| 参数 | 含义 | 默认值 |
| --- | --- | --- |
| `-P` | UDP 端口 | `443` |
| `-p` | 连接密码 | 随机生成 |
| `-U` / `-D` | 服务端上行 / 下行，Mbps | 不限 |
| `-d` | 证书域名 | — |
| `-t` | Cloudflare API Token | — |
| `-e` | ACME 邮箱 | — |
| `-z` | Cloudflare Zone | 去掉域名的第一段 |

## 📋 日志

配置文件为 `/etc/hysteria/config.yaml`。ACME 首次签发结果见服务日志。

```sh
# systemd
journalctl -u hysteria-server -f
```

```sh
# OpenRC
tail -f /var/log/hysteria-server.log
```
