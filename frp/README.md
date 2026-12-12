# frp

[官方文档](https://gofrp.org/zh-cn/docs/) · [服务端](frps.toml) · [客户端](frpc.toml)

```text
VPS:47001 (frps) → frpc → 127.0.0.1:22
VPS:47000        ← frpc
```

## 📦 安装

两端以 root 执行，VPS 设 `role=frps`，内网主机设 `role=frpc`。下文在同一终端执行。

```sh
# Debian
apt update && apt install -y curl jq tar gzip ca-certificates openssl
```

```sh
# Alpine
apk add --no-cache curl jq ca-certificates openssl busybox-openrc
```

```bash
role=frps
base=https://raw.githubusercontent.com/zzwsec/tool/main/frp

(
    set -euo pipefail
    case "$(uname -m)" in
        x86_64) arch=amd64 ;;
        aarch64) arch=arm64 ;;
        *) exit 1 ;;
    esac
    api=https://api.github.com/repos/fatedier/frp/releases/latest
    tag=$(curl -fsSL -m 15 "$api" | jq -er .tag_name)
    pkg="frp_${tag#v}_linux_$arch"
    url="https://github.com/fatedier/frp/releases/download/$tag"

    curl -fsSL --connect-timeout 10 -Y 1024 "$url/$pkg.tar.gz" |
        tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 \
            "$pkg/$role"
    "$role" --version
)
```

## ⚙️ 配置

首次安装下载对应模板。

```sh
mkdir -p /etc/frp
conf="/etc/frp/$role.toml"
curl -fsSL -Y 1024 "$base/$role.toml" -o "$conf"
chmod 600 "$conf"
```

- `auth.token` 用 `openssl rand -hex 32` 生成一次，两端相同。
- `frpc.toml` 的 `serverAddr` 填 VPS 地址，`localIP` 和 `localPort` 指向内网服务。
- 模板强制 TLS，默认不校验服务端证书，见 [TLS 配置](https://gofrp.org/zh-cn/docs/features/common/network/network-tls/)。

## 🚀 启动

改好配置后执行 `"$role" verify -c "$conf"`，先启动 frps，再启动 frpc。

### systemd

```sh
curl -fsSL -Y 1024 "$base/systemd/$role.service" \
    -o "/etc/systemd/system/$role.service"
systemctl daemon-reload
systemctl enable --now "$role"
journalctl -u "$role" -f
```

### OpenRC

```sh
curl -fsSL -Y 1024 "$base/openrc/$role" -o "/etc/init.d/$role"
chmod 755 "/etc/init.d/$role"
rc-update add syslog boot
rc-service syslog start
rc-update add "$role" default
rc-service "$role" start
tail -f /var/log/messages | grep "$role"
```
