# WireGuard

## 📦 安装

### Debian / Ubuntu

```sh
apt update
apt install -y wireguard-tools iptables curl ca-certificates
```

### Alpine

```sh
apk add --no-cache wireguard-tools wireguard-tools-openrc iptables curl ca-certificates
```

## ⚙️ 服务端

### 生成服务端密钥

```sh
install -d -m 700 /etc/wireguard
umask 077
wg genkey | tee /etc/wireguard/privatekey | wg pubkey > /etc/wireguard/publickey
```

### 生成配置文件

获取默认出口网卡并生成 `/etc/wireguard/wg0.conf`：

```sh
privatekey=$(cat /etc/wireguard/privatekey)
cni=$(ip -4 r s default | awk 'NR == 1 {print $5}')

cat <<EOF >/etc/wireguard/wg0.conf
[Interface]
PrivateKey = ${privatekey}
Address = 10.8.0.1/24
ListenPort = 30020
PostUp = iptables -I FORWARD 1 -i %i -j ACCEPT
PostUp = iptables -I FORWARD 1 -o %i -j ACCEPT
PostUp = iptables -t nat -A POSTROUTING -o ${cni} -j MASQUERADE
PostDown = iptables -D FORWARD -i %i -j ACCEPT
PostDown = iptables -D FORWARD -o %i -j ACCEPT
PostDown = iptables -t nat -D POSTROUTING -o ${cni} -j MASQUERADE
EOF
chmod 600 /etc/wireguard/wg0.conf
```

### 开启 IPv4 转发

```sh
echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/99-wireguard.conf
sysctl -p /etc/sysctl.d/99-wireguard.conf
```

### 启动服务

Debian：

```sh
systemctl enable --now wg-quick@wg0
systemctl status wg-quick@wg0 --no-pager -l
```

Alpine：

```sh
ln -s /etc/init.d/wg-quick /etc/init.d/wg-quick.wg0
rc-update add wg-quick.wg0 default
rc-service wg-quick.wg0 start
rc-service wg-quick.wg0 status
```

云服务器安全组或路由器端口映射需放行 **UDP 30020**。

## ➕ 添加 Peer

### 生成客户端密钥

在服务端（或客户端本地）执行：

```sh
umask 077
wg genkey | tee /etc/wireguard/client1-privatekey | wg pubkey > /etc/wireguard/client1-publickey
```

### 服务端追加 Peer

```sh
client_publickey=$(cat /etc/wireguard/client1-publickey)

cat <<EOF >>/etc/wireguard/wg0.conf

[Peer]
PublicKey = ${client_publickey}
AllowedIPs = 10.8.0.2/32
EOF
```

> 新增多个客户端时依次分配不同的隧道地址，如 `10.8.0.3/32`、`10.8.0.4/32`。

### 热加载配置

使用 `syncconf` 更新 Peer，保留现有连接。

```sh
wg-quick strip wg0 | wg syncconf wg0 /dev/stdin
```

## 📱 客户端

Windows / macOS / Android / iOS 可直接导入此配置，Linux 客户端保存至 `/etc/wireguard/wg0.conf`：

```ini
[Interface]
PrivateKey = <CLIENT_PRIVATE_KEY>
Address = 10.8.0.2/24
MTU = 1400

[Peer]
PublicKey = <SERVER_PUBLIC_KEY>
Endpoint = <SERVER_IP>:30020
AllowedIPs = 10.8.0.0/24, 10.46.96.0/22
PersistentKeepalive = 15
```

示例仅转发隧道与指定内网网段。全部 IPv4 流量走隧道时改为 `AllowedIPs = 0.0.0.0/0`。

[客户端下载](https://www.wireguard.com/install/)

## 🔧 验证与管理

在客户端测试握手与连通性：

```sh
wg show
ping -c 3 10.8.0.1
```

服务管理命令：

```sh
# Debian
systemctl restart wg-quick@wg0
journalctl -u wg-quick@wg0 -n 100 -f

# Alpine
rc-service wg-quick.wg0 restart
rc-service wg-quick.wg0 status
```
