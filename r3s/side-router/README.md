# NanoPi R3S 旁路由模式

基于 Debian / Ubuntu，以下命令以 root 执行。R3S 只运行 Mihomo，拨号和 DHCP 继续交给主路由。

## 🌐 网络约定

| 项目 | 示例值 |
| --- | --- |
| 主路由 | `192.168.5.1` |
| R3S | `192.168.5.2/24`，`eth0` 接主路由 LAN，另一个网口留空 |
| R3S 默认网关 | `192.168.5.1` |
| 需要代理的客户端 | IPv4 网关和 DNS 都设为 `192.168.5.2` |

主路由 DHCP 地址池需排除 `192.168.5.2`。本方案只接管 IPv4，客户端若收到主路由的 IPv6 RA，IPv6 仍走主路由。

## 🔌 网络接口

通过本地控制台修改网络，下面使用 ifupdown 管理 `eth0`。如果镜像使用 Netplan 或 systemd-networkd，应在现有管理工具中设置同样的静态地址、网关和 DNS，不要让多个服务同时管理网口。

```bash
apt update
apt install -y ifupdown curl ca-certificates jq gzip unzip dnsutils nftables

cp -a /etc/network/interfaces /tmp/interfaces.bak
cat <<'EOF' >/etc/network/interfaces
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
    address 192.168.5.2/24
    gateway 192.168.5.1
EOF

# Disable NetworkManager before switching to ifupdown.
systemctl is-active --quiet NetworkManager && systemctl disable --now NetworkManager
systemctl restart networking
```

R3S 本机保留公共 DNS 用于下载程序和订阅，默认网关指向主路由，不能填自己。手动管理 `/etc/resolv.conf` 时：

```bash
cp -a /etc/resolv.conf /tmp/resolv.conf.bak
# Unlock with chattr -i if needed.
rm -f /etc/resolv.conf
cat <<'EOF' >/etc/resolv.conf
nameserver 223.5.5.5
nameserver 119.29.29.29
EOF
chattr +i /etc/resolv.conf
```

若由 resolvconf 或 systemd-resolved 管理 DNS，则在对应服务中设置上述公共 DNS，不执行这段覆盖和锁定命令。

## ⚙️ sysctl

开启 IPv4 转发，关闭 ICMP Redirect，避免同网口转发时提示客户端改走主路由；同时关闭反向路径过滤和 IPv6。

```bash
cat <<'EOF' >/etc/sysctl.d/99-side-router.conf
net.ipv4.ip_forward = 1
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.eth0.send_redirects = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.eth0.accept_redirects = 0
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
net.ipv4.conf.eth0.rp_filter = 0
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
EOF

sysctl --system
```

## 🧩 Mihomo

[安装脚本](../install-mihomo.sh) · [配置模板](mihomo.yaml) · [上游文档](https://wiki.metacubex.one/)

首次安装 ARM64 程序、systemd 单元和 Zashboard。已有配置时跳过最后一条命令。

```bash
base=https://raw.githubusercontent.com/zzwsec/tool/main/r3s
curl -fsSL -Y 1024 "$base/install-mihomo.sh" | bash
curl -fsSL -Y 1024 "$base/side-router/mihomo.yaml" -o /etc/mihomo/config.yaml
```

在 `/etc/mihomo/config.yaml` 中替换订阅地址、面板密钥和 WireGuard 参数。本机 DNS 监听 `192.168.5.2:1053`，客户端的 53 端口查询由 TUN 接管。

```bash
mihomo -t -d /etc/mihomo && systemctl enable --now mihomo
systemctl status mihomo --no-pager
```

面板地址为 `http://192.168.5.2:9090/ui/zashboard/`。防火墙需放行 LAN 到 DNS（TCP/UDP 53）、面板（TCP 9090）和 TUN 的流量。

## 📱 客户端

只修改需要代理的设备，主路由的 DHCP 默认网关和 DNS 保持原样。

| 设置 | 示例值 |
| --- | --- |
| IPv4 地址 | `192.168.5.100`，在主路由中预留，避免地址冲突 |
| 子网掩码 / 前缀长度 | `255.255.255.0` / `24` |
| 默认网关 | `192.168.5.2` |
| DNS | `192.168.5.2` |
| 备用 DNS | 留空，不填主路由或公共 DNS |
| IPv6 | 在主路由关闭 IPv6 |

客户端的私人 DNS 和浏览器 DoH 会绕过普通 DNS 劫持，按需关闭。

## 🔧 验证

先在 R3S 上确认 Mihomo 的 DNS 可用：

```bash
dig @192.168.5.2 -p 1053 example.com A +short
dig +tcp @192.168.5.2 -p 1053 example.com A +short
dig @192.168.5.2 -p 1053 example.com AAAA +short
```

前两项应返回 `198.18.0.0/16` 内的 Fake-IP，最后一项不应返回 AAAA 地址。

客户端检查：

```bash
nslookup example.com 192.168.5.2
curl -4 -I https://www.google.com
```

恢复直连时，将网关和 DNS 改回主路由或自动获取，重连网络。
