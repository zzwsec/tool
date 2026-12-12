# NanoPi R3S 主路由模式

Debian / Ubuntu · [固件下载](https://dl.friendlyelec.com/nanopir3s) · [旁路由](../side-router/)

在本地控制台以 root 执行，先用 `ip -br link` 确认网口。

## 🌐 网络约定

| 项目 | 示例值 |
| --- | --- |
| WAN / PPPoE | `eth0` / `ppp0` |
| LAN | `eth1`，`192.168.5.1/24` |
| LAN IPv6 ULA | `fd00:1234:5678:5::1/64`，部署时换成自建前缀 |
| dnsmasq | 本机与 LAN 的 `53` 端口 |
| SmartDNS | `127.0.0.1:6053` |
| Mihomo DNS | `127.0.0.1:1053` |

先验证 dnsmasq → SmartDNS → DoH，再启用 Mihomo 并将 dnsmasq 上游切到 `1053`。

## 📦 前置准备

```bash
modprobe nf_conntrack
echo nf_conntrack > /etc/modules-load.d/r3s.conf
timedatectl set-timezone Asia/Shanghai
passwd root
```

<details>
<summary>可选：删除默认用户 pi、配置国内时间源</summary>

确认其他管理员账号可登录后，再删除 `pi`。

```bash
deluser --remove-home pi
```

```bash
apt update
apt install -y chrony
mkdir -p /etc/chrony/sources.d
cp -a /etc/chrony/chrony.conf /tmp/chrony.conf.bak
sed -i 's#^pool#\# pool#' /etc/chrony/chrony.conf

cat <<EOF >/etc/chrony/sources.d/r3s.sources
server ntp.aliyun.com iburst
server ntp.tencent.com iburst
pool ntp.ntsc.ac.cn iburst
EOF

systemctl restart chrony
systemctl status chrony --no-pager -l

chronyc sources -v
```

</details>

## 🔌 网络接口

初始化阶段先使用阿里云和腾讯公共 DNS；后面 dnsmasq 验证通过后，再切换到 `127.0.0.1`。

```bash
apt update
apt install -y ifupdown
cat <<'EOF' >/etc/network/interfaces
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

allow-hotplug eth0
iface eth0 inet dhcp

allow-hotplug eth1
iface eth1 inet static
address 192.168.5.1
netmask 255.255.255.0
EOF

systemctl is-active --quiet NetworkManager && systemctl disable --now NetworkManager
systemctl restart networking

# Replace the NetworkManager symlink.
cp -a /etc/resolv.conf /tmp/resolv.conf.before-router
rm -f /etc/resolv.conf
cat <<'EOF' >/etc/resolv.conf
nameserver 223.5.5.5
nameserver 119.29.29.29
EOF
```

<details>
<summary>可选：常用诊断工具</summary>

```sh
apt install -y bash-completion file tree fastfetch zstd tar bridge-utils \
    nmap iperf3 iftop tmux sysstat
```

</details>

## 🔗 PPPoE

先将下面的 `<PPPOE_USERNAME>`、`<PPPOE_PASSWORD>` 换成宽带账号和密码。已有账号时修改原记录，避免重复追加。

```bash
apt install -y ppp pppoe curl gzip ca-certificates nftables jq unzip dnsutils

cat >/etc/ppp/peers/dsl-provider <<'EOF'
plugin rp-pppoe.so eth0

noauth
hide-password

defaultroute
replacedefaultroute

persist
maxfail 0
holdoff 5

mtu 1492
mru 1492

+ipv6

user "<PPPOE_USERNAME>"

# Local dnsmasq owns resolv.conf.
EOF

cat >> /etc/ppp/chap-secrets <<'EOF'
"<PPPOE_USERNAME>" * "<PPPOE_PASSWORD>"
EOF

cat >> /etc/ppp/pap-secrets <<'EOF'
"<PPPOE_USERNAME>" * "<PPPOE_PASSWORD>"
EOF

chmod 600 /etc/ppp/chap-secrets /etc/ppp/pap-secrets
```

由 ifupdown 管理拨号，LAN 不设 IPv6 网关。

```bash
cp -a /etc/network/interfaces /tmp/interfaces.bak

cat <<'EOF' >/etc/network/interfaces
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto eth0
iface eth0 inet manual

auto eth1
iface eth1 inet static
    address 192.168.5.1
    netmask 255.255.255.0

iface eth1 inet6 static
    address fd00:1234:5678:5::1/64

auto dsl-provider
iface dsl-provider inet ppp
    pre-up /bin/ip link set eth0 up
    provider dsl-provider
EOF

systemctl restart networking
```

拨号成功后检查 `ppp0` 和默认路由。IPv6 默认路由由运营商通过 RA 下发。

```bash
journalctl -t pppd -n 20 --no-pager
ip -br addr show dev ppp0
ip -4 route show default
ip -6 route show default
```

## 🔍 SmartDNS

[路由配置](smartdns.conf) · [systemd 单元](smartdns.service) · [上游示例](https://github.com/pymumu/smartdns/blob/master/etc/smartdns/smartdns.conf)

`server` 使用 UDP；带 `-bootstrap-dns -exclude-default-group` 的两个地址只解析 DoH 服务器域名。正常查询走公共 `dns.alidns.com` 和 `doh.pub`。

```bash
base=https://raw.githubusercontent.com/zzwsec/tool/main/r3s/main-router
apt install -y smartdns
systemctl stop smartdns

id smartdns 2>/dev/null || useradd -M -r -s /usr/sbin/nologin smartdns
id -u smartdns # tun.exclude-uid

cp -a /etc/smartdns/smartdns.conf /tmp/smartdns.conf.bak
curl -fsSL -Y 1024 "$base/smartdns.conf" -o /etc/smartdns/smartdns.conf
curl -fsSL -Y 1024 "$base/smartdns.service" \
    -o /etc/systemd/system/smartdns.service

systemctl daemon-reload
systemctl restart smartdns
systemctl status smartdns --no-pager -l
systemctl show smartdns -p FragmentPath

ps -o user,uid,pid,cmd -C smartdns
ss -tunlp 'sport = 6053'
```

## 📡 dnsmasq

```bash
apt install dnsmasq -y

[ ! -f /etc/dnsmasq.d/lan.conf ] || cp -a /etc/dnsmasq.d/lan.conf /tmp/lan.conf.bak
cat <<'EOF' >/etc/dnsmasq.d/lan.conf
interface=eth1
bind-interfaces
listen-address=127.0.0.1,192.168.5.1,fd00:1234:5678:5::1

# DHCPv4
dhcp-range=192.168.5.10,192.168.5.200,12h

# IPv4 gateway
dhcp-option=3,192.168.5.1

# IPv4 DNS
dhcp-option=6,192.168.5.1

# IPv6 RA + SLAAC
enable-ra
dhcp-range=::,constructor:eth1,ra-stateless,64,12h

# IPv6 DNS / RDNSS
dhcp-option=option6:dns-server,[fd00:1234:5678:5::1]

# DNS -> SmartDNS
no-resolv
server=127.0.0.1#6053

# Static lease example
# dhcp-host=02:00:00:00:00:02,192.168.5.2,lan-device,infinite
EOF
```

```bash
dnsmasq --test -C /etc/dnsmasq.d/lan.conf && systemctl restart dnsmasq
systemctl status dnsmasq --no-pager -l
ss -lntup 'sport = :53'

dig @127.0.0.1 -p 6053 example.com A +short
dig @127.0.0.1 example.com A +short
```

两次查询都返回地址后，若 `/etc/resolv.conf` 是手动维护的普通文件，写入本机 DNS 并锁定。

```bash
cp -a /etc/resolv.conf /tmp/resolv.conf.bak
cat <<'EOF' >/etc/resolv.conf
nameserver 127.0.0.1
EOF

chattr +i /etc/resolv.conf
```

后续修改前先执行 `chattr -i /etc/resolv.conf` 解锁。若由 resolvconf、systemd-resolved 或 NetworkManager 管理，则在对应服务配置中将 DNS 设为 `127.0.0.1`，不要直接覆盖或锁定该文件。

## 🧩 Mihomo

[安装脚本](../install-mihomo.sh) · [配置模板](mihomo.yaml) · [上游文档](https://wiki.metacubex.one/)

首次安装 ARM64 程序、systemd 单元和 Zashboard。已有配置时跳过最后一条命令。

```bash
base=https://raw.githubusercontent.com/zzwsec/tool/main/r3s
curl -fsSL -Y 1024 "$base/install-mihomo.sh" | bash
curl -fsSL -Y 1024 "$base/main-router/mihomo.yaml" -o /etc/mihomo/config.yaml
```

在 `/etc/mihomo/config.yaml` 中替换订阅地址、面板密钥和 WireGuard 参数。将 `<SMARTDNS_UID>` 替换为 `id -u smartdns` 的输出，避免 DNS 回环。

```bash
mihomo -t -d /etc/mihomo && systemctl enable --now mihomo
systemctl status mihomo --no-pager
```

打开 `http://192.168.5.1:9090/ui/zashboard/`，在面板连接设置中填写自己配置的密钥。

### 切换 DNS

```text
dnsmasq :53 → Mihomo :1053
              ├─ 代理域名 → Cloudflare / Google
              └─ 直连与节点域名 → SmartDNS :6053 → DoH
```

```bash
sed -i \
  -e 's|127\.0\.0\.1#6053|127.0.0.1#1053|' \
  -e 's|^# DNS -> SmartDNS$|# DNS -> mihomo|' \
  /etc/dnsmasq.d/lan.conf
dnsmasq --test -C /etc/dnsmasq.d/lan.conf && systemctl restart dnsmasq
```

SmartDNS 返回真实地址。Mihomo 的 A 记录通常在 `198.18.0.0/16`，匹配 `fake-ip-filter` 的域名除外。

```bash
runuser -u smartdns -- dig @127.0.0.1 -p 6053 example.com A +short
runuser -u smartdns -- dig @127.0.0.1 -p 1053 example.com A +short
runuser -u smartdns -- dig @127.0.0.1 -p 1053 example.com AAAA +short
runuser -u smartdns -- dig @127.0.0.1 example.com A +short
runuser -u smartdns -- dig @127.0.0.1 example.com AAAA +short
```

## 🧱 nftables

```bash
cat <<'EOF' >/etc/nftables.conf
#!/usr/sbin/nft -f

table inet router_guard
delete table inet router_guard

table inet router_guard {
    chain input {
        type filter hook input priority filter; policy drop;

        ct state invalid drop
        ct state established,related accept

        # Local
        iifname "lo" accept

        # Trusted LAN
        iifname "eth1" accept

        # mihomo TUN
        iifname "mihomo-tun" accept

        # ICMP / IPv6 ND, RA, PMTU
        meta l4proto icmp accept
        meta l4proto ipv6-icmp accept
    }
}
EOF

nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
nft list tables
systemctl enable nftables
```

> [!WARNING]
> Mihomo 运行时用 `nft -f /etc/nftables.conf` 重载。重启 nftables 或执行 `flush ruleset` 会清空 Mihomo 的动态规则。

## ⚙️ sysctl

[99-router.conf](99-router.conf) 启用双栈转发、BBR 和 fq，关闭反向路径过滤以支持策略路由。

```bash
curl -fsSL -Y 1024 \
    https://raw.githubusercontent.com/zzwsec/tool/main/r3s/main-router/99-router.conf \
    -o /etc/sysctl.d/99-router.conf &&
    /usr/lib/systemd/systemd-sysctl /etc/sysctl.d/99-router.conf
```
