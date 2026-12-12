# sing-box 1.14 · systemd

Debian / Ubuntu · [服务单元](sing-box.service) · [主配置](config.json) · [模板](templates/)

## 📦 安装

以下命令在同一终端以 root 执行。

```bash
apt update && apt install -y curl jq openssl dnsutils
BASE=https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd

(
    set -euo pipefail
    api=https://api.github.com/repos/SagerNet/sing-box/releases/latest
    tag=$(curl -fsSL -m 15 "$api" | jq -er .tag_name)
    arch=$(dpkg --print-architecture)
    asset="sing-box-${tag#v}-linux-${arch}"
    url=https://github.com/SagerNet/sing-box/releases/download/$tag

    curl -fsSL --connect-timeout 10 -Y 1024 "$url/$asset.tar.gz" |
        tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 \
            "$asset/sing-box"
    sing-box version
)
```

```bash
groupadd -rf sing-box
id sing-box >/dev/null 2>&1 || useradd -r -g sing-box \
    -d /var/lib/sing-box -M -s /usr/sbin/nologin sing-box
install -d -o root -g sing-box -m 0750 /etc/sing-box /etc/sing-box/conf.d
curl -fsSL -Y 1024 "$BASE/sing-box.service" \
    -o /etc/systemd/system/sing-box.service
systemctl daemon-reload
```

## ⚙️ 配置

主配置与公共策略在每台机器上安装一次。`10` / `20` 为入站，`30` 为可选落地出站，`90` 选择出口。默认直出。

```bash
template() (
    set -eu
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL -Y 1024 "$BASE/$1.json" -o "$tmp"
    install -o root -g sing-box -m 0640 "$tmp" "/etc/sing-box/$2.json"
)

template config config
template templates/80-common-policy conf.d/80-common-policy
template templates/90-direct conf.d/90-egress
```

## 🧩 部署方案

A 为入口，B 为落地。单机部署只配置入站。

<details>
<summary>VLESS + REALITY · 64935/tcp</summary>

```bash
template templates/10-reality conf.d/10-reality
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

</details>

<details>
<summary>Hysteria 2 自签证书 · 54367/udp</summary>

替换 `<SERVER_IP>`。使用 HTTP-01 时改用 [ACME 模板](templates/20-hysteria2-acme.json)，填写域名、邮箱和密码并开放 `80/tcp`，跳过自签步骤。

```bash
template templates/20-hysteria2-files conf.d/20-hysteria2
HY2_PASSWORD=$(openssl rand -hex 24)
sed -i "s|<HY2_PASSWORD>|${HY2_PASSWORD}|g" /etc/sing-box/conf.d/20-hysteria2.json

SERVER_IP="<SERVER_IP>"
install -d -o root -g sing-box -m 0750 /etc/sing-box/tls
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -noenc -days 3650 \
  -keyout /etc/sing-box/tls/privkey.pem -out /etc/sing-box/tls/fullchain.pem \
  -subj "/CN=${SERVER_IP}" \
  -addext "subjectAltName=IP:${SERVER_IP}"
chown root:sing-box /etc/sing-box/tls/fullchain.pem /etc/sing-box/tls/privkey.pem
chmod 0640 /etc/sing-box/tls/fullchain.pem /etc/sing-box/tls/privkey.pem

echo "HY2_PASSWORD=${HY2_PASSWORD}"
openssl x509 -in /etc/sing-box/tls/fullchain.pem -noout -fingerprint -sha256
```

</details>

<details>
<summary>B 节点 · Shadowsocks 2022 · 39080/tcp+udp</summary>

```bash
template templates/10-shadowsocks conf.d/10-shadowsocks
B_SS_PASSWORD=$(sing-box generate rand --base64 16)
sed -i "s|<B_SS_PASSWORD>|${B_SS_PASSWORD}|g" /etc/sing-box/conf.d/10-shadowsocks.json
echo "B_SS_PASSWORD=${B_SS_PASSWORD}"
```

</details>

<details>
<summary>A 节点 · 经 B 转发</summary>

先配置两种入站。下例仅让 Hysteria 2 经 B 转发。全部流量走 B 时，将 `90-hy2-via-b` 换成 `90-all-via-b`。其他出站见 [REALITY](templates/30-landing-reality.json) 和 [SOCKS5](templates/30-landing-socks.json)。

```bash
template templates/30-landing-ss conf.d/30-landing
template templates/90-hy2-via-b conf.d/90-egress
B_SERVER="<B_IP>"
B_SS_PASSWORD="<B_SS_PASSWORD>"
sed -i \
  -e "s|<B_SERVER>|${B_SERVER}|g" \
  -e "s|<B_SS_PASSWORD>|${B_SS_PASSWORD}|g" \
  /etc/sing-box/conf.d/30-landing.json
```

</details>

## 🚀 启动与日常运维

首次启动并查看监听状态：

```bash
systemctl enable --now sing-box

systemctl status sing-box --no-pager
journalctl -u sing-box -n 50 --no-pager
ss -lntupH | grep sing-box
```

修改配置后先校验再重载：

```bash
sing-box check -D /var/lib/sing-box \
    -c /etc/sing-box/config.json -C /etc/sing-box/conf.d &&
    systemctl reload sing-box
```

## 🔍 REALITY 握手目标检测

检查 TLS 1.3、密钥交换、ALPN 和证书链。

```bash
DOMAIN="music.apple.com"
dig +short "${DOMAIN}"
curl -4 --http2 -sI "https://${DOMAIN}/" |\
    grep -iE '^(http/|server:|cf-ray:|cf-cache-status:)'
openssl s_client -connect "${DOMAIN}:443" -servername "${DOMAIN}" \
  -tls1_3 -alpn 'h2,http/1.1' \
  </dev/null 2>/dev/null | grep -Ei 'Protocol|Cipher|Server Temp Key|ALPN|Verify return'
```

## ⚙️ 客户端与 DNS

- Mihomo 节点模板位于 [templates/mihomo.yaml](templates/mihomo.yaml)；自签 IP 证书节点省略 `sni`，仅需配置 `fingerprint` 固定 SHA-256 指纹；REALITY 目标支持 `X25519MLKEM768` 时可将 `support-x25519mlkem768` 改为 `true`。
- `config.json` 的 `dns.strategy` 默认 `prefer_ipv4`。改用 `prefer_ipv6` 或 `ipv4_only` 时，同步修改 `90-egress.json` 中已有的 `strategy`。
- 屏蔽中国 IP 时，在 `config.json` 的 `route.rule_set` 追加 `geoip-cn`，并在 `90-egress.json` 最后一个 `resolve` 后插入 `{"rule_set":["geoip-cn"],"action":"reject"}`：

```json
{
  "type": "remote",
  "tag": "geoip-cn",
  "format": "binary",
  "url": "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
  "update_interval": "1d"
}
```
