# sing-box 1.14 服务端与落地部署

适用环境：sing-box 1.14.x、Debian / Ubuntu + `systemd`、Mihomo 客户端。

## 📦 安装与服务单元

安装依赖并下载对应架构的二进制：

```bash
# 安装依赖
apt update && apt install -y wget curl jq openssl dnsutils

# 获取最新版本号与系统架构
VER=$(wget -qO- https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r '.tag_name[1:]')
ARCH=$(dpkg --print-architecture)
ASSET="sing-box-${VER}-linux-${ARCH}"

# 下载并解压主程序到 /usr/local/bin
wget -qO- "https://github.com/SagerNet/sing-box/releases/download/v${VER}/${ASSET}.tar.gz" \
  | tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 "${ASSET}/sing-box"

# 查看版本
sing-box version
```

创建 `sing-box` 系统用户、配置目录并安装 `sing-box.service`：

> `sing-box.service` 仅保留 `CAP_NET_BIND_SERVICE` 供 ACME 监听 `80/tcp`，启动前自动执行 `sing-box check`。

```bash
# 创建系统组与运行用户
groupadd -rf sing-box
id sing-box &>/dev/null || useradd -r -g sing-box -d /var/lib/sing-box -M -s /usr/sbin/nologin sing-box

# 初始化配置目录
install -d -o root -g sing-box -m 0750 /etc/sing-box /etc/sing-box/conf.d

# 拉取 systemd 服务单元
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/sing-box.service" \
  | install -o root -g root -m 0644 /dev/stdin /etc/systemd/system/sing-box.service
systemctl daemon-reload
```

## 📄 模板说明

主配置 `config.json`（`/etc/sing-box/config.json`）定义日志（`/var/log/sing-box/access.log`）、`local-dns`（默认 `prefer_ipv4`）、`http_clients`、`direct-out`、`geosite-meituan` 规则集与 `cache_file`；分片按编号加载：

| 模板文件 | 安装目标 | 用途 |
| --- | --- | --- |
| `templates/10-reality.json` | `/etc/sing-box/conf.d/10-reality.json` | VLESS + REALITY + Vision 入站（`64935/tcp`） |
| `templates/10-shadowsocks.json` | `/etc/sing-box/conf.d/10-shadowsocks.json` | B 节点 Shadowsocks 2022 落地入站（`39080/tcp+udp`） |
| `templates/20-hysteria2-acme.json` | `/etc/sing-box/conf.d/20-hysteria2.json` | Hysteria2 入站（`54367/udp`，ACME HTTP-01） |
| `templates/20-hysteria2-files.json` | `/etc/sing-box/conf.d/20-hysteria2.json` | Hysteria2 入站（`54367/udp`，已有证书或自签 IP 证书） |
| `templates/30-landing-ss.json` | `/etc/sing-box/conf.d/30-landing.json` | A -> B Shadowsocks 2022 落地出站（`landing-out`） |
| `templates/30-landing-reality.json` | `/etc/sing-box/conf.d/30-landing.json` | A -> B VLESS + REALITY 落地出站（`landing-out`） |
| `templates/30-landing-socks.json` | `/etc/sing-box/conf.d/30-landing.json` | A -> B SOCKS5 落地出站（`landing-out`） |
| `templates/80-common-policy.json` | `/etc/sing-box/conf.d/80-common-policy.json` | 公共策略（嗅探、拒绝 BT、`ping0.cc`、美团） |
| `templates/90-direct.json` | `/etc/sing-box/conf.d/90-egress.json` | 全部直出（`local-dns` + 私网拒绝） |
| `templates/90-hy2-via-b.json` | `/etc/sing-box/conf.d/90-egress.json` | 仅 Hysteria2 经 B 出口（含经 B 的 DoH），VLESS 直出 |
| `templates/90-all-via-b.json` | `/etc/sing-box/conf.d/90-egress.json` | 全部入站经 B 出口（含经 B 的 DoH） |
| `templates/mihomo.yaml` | 客户端本地配置 | Mihomo 节点模板（VLESS + REALITY、HY2 CA/自签） |

## 🧩 组合部署示例

### 单机直出 VLESS

```bash
# 拉取主配置、VLESS 入站、公共策略与直出路由
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/config.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/config.json
wget -qO- "${BASE}/templates/10-reality.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/10-reality.json
wget -qO- "${BASE}/templates/80-common-policy.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/80-common-policy.json
wget -qO- "${BASE}/templates/90-direct.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/90-egress.json

# 生成参数并写入 10-reality.json（按需替换 REALITY_SNI）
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

# 输出客户端参数
printf 'UUID=%s\nPUBLIC_KEY=%s\nSHORT_ID=%s\n' "${UUID}" "${PUB_KEY}" "${SHORT_ID}"
```

### 单机直出 Hysteria2 自签 IP 证书

双栈节点可将 SAN 写为 `IP:<IPv4>,IP:<IPv6>`；ACME HTTP-01 模式改拉 `20-hysteria2-acme.json`（需开放 `80/tcp`）：

```bash
# 拉取主配置、Hysteria2 入站、公共策略与直出路由
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/config.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/config.json
wget -qO- "${BASE}/templates/20-hysteria2-files.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/20-hysteria2.json
wget -qO- "${BASE}/templates/80-common-policy.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/80-common-policy.json
wget -qO- "${BASE}/templates/90-direct.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/90-egress.json

# 生成密码并写入 20-hysteria2.json
HY2_PASSWORD=$(openssl rand -hex 24)
sed -i "s|<HY2_PASSWORD>|${HY2_PASSWORD}|g" /etc/sing-box/conf.d/20-hysteria2.json

# 生成 EC P-256 自签 IP 证书并设置权限
SERVER_IP="<SERVER_IP>"
install -d -o root -g sing-box -m 0750 /etc/sing-box/tls
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -noenc -days 3650 \
  -keyout /etc/sing-box/tls/privkey.pem -out /etc/sing-box/tls/fullchain.pem \
  -subj "/CN=${SERVER_IP}" \
  -addext "subjectAltName=IP:${SERVER_IP}"
chown root:sing-box /etc/sing-box/tls/fullchain.pem /etc/sing-box/tls/privkey.pem
chmod 0640 /etc/sing-box/tls/fullchain.pem /etc/sing-box/tls/privkey.pem

# 输出密码与 SHA-256 指纹（取等号后内容填入客户端 fingerprint）
echo "HY2_PASSWORD=${HY2_PASSWORD}"
openssl x509 -in /etc/sing-box/tls/fullchain.pem -noout -fingerprint -sha256
```

### B 节点 Shadowsocks 2022 落地

```bash
# 在 B 节点拉取主配置、SS-2022 入站、公共策略与直出路由
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/config.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/config.json
wget -qO- "${BASE}/templates/10-shadowsocks.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/10-shadowsocks.json
wget -qO- "${BASE}/templates/80-common-policy.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/80-common-policy.json
wget -qO- "${BASE}/templates/90-direct.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/90-egress.json

# 生成 16 字节 Base64 密钥并写入 10-shadowsocks.json
B_SS_PASSWORD=$(sing-box generate rand --base64 16)
sed -i "s|<B_SS_PASSWORD>|${B_SS_PASSWORD}|g" /etc/sing-box/conf.d/10-shadowsocks.json
echo "B_SS_PASSWORD=${B_SS_PASSWORD}"
```

### A 中转分流仅 HY2 走 B

在 A 节点已按前两节配好 VLESS 与 Hysteria2 入站的基础上，叠加落地出站并切换为分流路由：

```bash
# 拉取 SS-2022 落地出站与 HY2 分流路由
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/templates/30-landing-ss.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/30-landing.json
wget -qO- "${BASE}/templates/90-hy2-via-b.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/90-egress.json

# 写入 B 节点地址与 SS-2022 密钥
B_SERVER="<B_IP>"
B_SS_PASSWORD="<从 B 节点输出的 B_SS_PASSWORD>"
sed -i \
  -e "s|<B_SERVER>|${B_SERVER}|g" \
  -e "s|<B_SS_PASSWORD>|${B_SS_PASSWORD}|g" \
  /etc/sing-box/conf.d/30-landing.json
```

B 使用 REALITY 或 SOCKS5 落地时，`30-landing.json` 改拉 `30-landing-reality.json` 或 `30-landing-socks.json`。

### A 中转全部流量走 B

在 A 节点已配好任意入站的基础上，叠加落地出站并将全部流量切到 B：

```bash
# 拉取 SS-2022 落地出站与全走 B 路由
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/systemd"
wget -qO- "${BASE}/templates/30-landing-ss.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/30-landing.json
wget -qO- "${BASE}/templates/90-all-via-b.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/90-egress.json

# 写入 B 节点地址与 SS-2022 密钥
B_SERVER="<B_IP>"
B_SS_PASSWORD="<从 B 节点输出的 B_SS_PASSWORD>"
sed -i \
  -e "s|<B_SERVER>|${B_SERVER}|g" \
  -e "s|<B_SS_PASSWORD>|${B_SS_PASSWORD}|g" \
  /etc/sing-box/conf.d/30-landing.json
```

## 🚀 启动与日常运维

首次启动并查看监听状态：

```bash
# 启用并启动服务
systemctl enable --now sing-box

# 查看状态、日志与监听端口
systemctl status sing-box --no-pager
journalctl -u sing-box -n 50 --no-pager
ss -lntupH | grep sing-box
```

修改配置后先校验再重载：

```bash
# 校验配置并重载服务
sing-box check -D /var/lib/sing-box -c /etc/sing-box/config.json -C /etc/sing-box/conf.d
systemctl reload sing-box
```

## 🔍 REALITY 握手目标检测

优先选择支持 TLS 1.3、`X25519`（或 `X25519MLKEM768`）、`h2`、证书链校验通过且无第三方 CDN 特征的域名：

```bash
# 检查解析、HTTP/2 响应头与 TLS 1.3 握手信息
DOMAIN="music.apple.com"
dig +short "${DOMAIN}"
curl -4 --http2 -sI "https://${DOMAIN}/" | grep -iE '^(http/|server:|cf-ray:|cf-cache-status:)'
openssl s_client -connect "${DOMAIN}:443" -servername "${DOMAIN}" -tls1_3 -alpn 'h2,http/1.1' \
  </dev/null 2>/dev/null | grep -Ei 'Protocol|Cipher|Server Temp Key|ALPN|Verify return'
```

## 🛠️ 客户端与调优

- Mihomo 节点模板位于 `templates/mihomo.yaml`；自签 IP 证书节点省略 `sni`，仅需配置 `fingerprint` 固定 SHA-256 指纹；REALITY 目标支持 `X25519MLKEM768` 时可将 `support-x25519mlkem768` 改为 `true`。
- DNS 策略默认 `prefer_ipv4`；需要优先 IPv6 时改 `config.json` 与 `90-egress.json` 为 `prefer_ipv6`，纯 IPv4 节点改 `ipv4_only`。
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
