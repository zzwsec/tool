# sing-box 1.14 · OpenRC

Alpine Linux · [服务脚本](sing-box.initd) · [主配置](config.json) · [入站](10-reality.json)

## 📦 安装

以下命令在同一终端以 root 执行。

```sh
apk add --no-cache curl jq openssl
BASE=https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/openrc

(
    set -euo pipefail
    api=https://api.github.com/repos/SagerNet/sing-box/releases/latest
    tag=$(curl -fsSL -m 15 "$api" | jq -er .tag_name)
    case "$(uname -m)" in
        x86_64) arch=amd64 ;;
        aarch64) arch=arm64 ;;
        *) exit 1 ;;
    esac
    asset="sing-box-${tag#v}-linux-${arch}-musl"
    url=https://github.com/SagerNet/sing-box/releases/download/$tag

    curl -fsSL --connect-timeout 10 -Y 1024 "$url/$asset.tar.gz" |
        tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 \
            "$asset/sing-box"
    sing-box version
)
```

```sh
getent group sing-box >/dev/null || addgroup -S sing-box
id sing-box >/dev/null 2>&1 || adduser -S -D -H -h /var/lib/sing-box \
    -s /sbin/nologin -G sing-box sing-box
install -d -o root -g sing-box -m 0750 /etc/sing-box /etc/sing-box/conf.d
```

## ⚙️ VLESS + REALITY

按需修改 `REALITY_SNI`，记录输出的客户端参数。

```sh
curl -fsSL -Y 1024 "$BASE/config.json" -o /etc/sing-box/config.json
curl -fsSL -Y 1024 "$BASE/10-reality.json" -o /etc/sing-box/conf.d/10-reality.json
chgrp sing-box /etc/sing-box/config.json /etc/sing-box/conf.d/10-reality.json
chmod 640 /etc/sing-box/config.json /etc/sing-box/conf.d/10-reality.json

REALITY_SNI="music.apple.com"
UUID=$(sing-box generate uuid)
KP=$(sing-box generate reality-keypair)
PRIV_KEY=$(echo "${KP}" | awk '/PrivateKey:/{print $2}')
PUB_KEY=$(echo "${KP}" | awk '/PublicKey:/{print $2}')
SHORT_ID=$(openssl rand -hex 8)

sed -i \
  -e "s|<UUID>|${UUID}|g" \
  -e "s|<REALITY_SNI>|${REALITY_SNI}|g" \
  -e "s|<REALITY_PRIVATE_KEY>|${PRIV_KEY}|g" \
  -e "s|<SHORT_ID>|${SHORT_ID}|g" \
  /etc/sing-box/conf.d/10-reality.json

printf 'UUID=%s\nPUBLIC_KEY=%s\nSHORT_ID=%s\n' "${UUID}" "${PUB_KEY}" "${SHORT_ID}"
```

## 🚀 服务

```sh
curl -fsSL -Y 1024 "$BASE/sing-box.initd" -o /etc/init.d/sing-box
chmod 755 /etc/init.d/sing-box
rc-update add sing-box default
rc-service sing-box start
```

```sh
rc-service sing-box checkconfig && rc-service sing-box reload
rc-service sing-box status
```
