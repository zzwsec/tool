# sing-box 1.14 OpenRC 部署

适用环境：Alpine Linux + OpenRC。

## 📦 安装与基础目录

下载并安装 Alpine 对应的 `musl` 发行包：

```sh
# 安装依赖
apk add --no-cache jq libcap openssl

# 获取最新版本号并映射架构
VER=$(wget -qO- https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r '.tag_name[1:]')
case "$(uname -m)" in
  x86_64) ARCH="amd64" ;;
  aarch64) ARCH="arm64" ;;
esac
ASSET="sing-box-${VER}-linux-${ARCH}-musl"

# 下载并解压主程序到 /usr/local/bin
wget -qO- "https://github.com/SagerNet/sing-box/releases/download/v${VER}/${ASSET}.tar.gz" \
  | tar -xz -C /usr/local/bin --no-same-owner --strip-components=1 "${ASSET}/sing-box"

# 授予非 root 监听低端口能力（供 ACME HTTP-01 使用 80/tcp）
setcap cap_net_bind_service=+ep /usr/local/bin/sing-box

# 查看安装版本
sing-box version
```

创建 `sing-box` 系统用户与配置目录：

```sh
# 创建系统组与运行用户
addgroup -S sing-box 2>/dev/null || true
adduser -S -D -H -h /var/lib/sing-box -s /sbin/nologin -G sing-box sing-box 2>/dev/null || true

# 初始化配置目录权限
install -d -o root -g sing-box -m 0750 /etc/sing-box /etc/sing-box/conf.d
```

拉取主配置：

> `config.json` 包含日志、`local-dns`（`prefer_ipv4`）、`http_clients`、`direct-out`、协议嗅探、BitTorrent/`ping0.cc`/美团/私网屏蔽与 `cache_file`。

```sh
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/openrc"
wget -qO- "${BASE}/config.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/config.json
```

## 🌐 VLESS + REALITY 入站配置

拉取 `10-reality.json` 入站分片：

```sh
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/openrc"
wget -qO- "${BASE}/10-reality.json" \
  | install -o root -g sing-box -m 0640 /dev/stdin /etc/sing-box/conf.d/10-reality.json
```

生成 UUID、REALITY 密钥对与 `short_id`，按需修改 `REALITY_SNI` 后写入配置并输出客户端参数：

```sh
# 生成 REALITY 参数（按需替换 REALITY_SNI）
REALITY_SNI="music.apple.com"
UUID=$(sing-box generate uuid)
KP=$(sing-box generate reality-keypair)
PRIV_KEY=$(echo "${KP}" | awk '/PrivateKey:/{print $2}')
PUB_KEY=$(echo "${KP}" | awk '/PublicKey:/{print $2}')
SHORT_ID=$(openssl rand -hex 8)

# 写入 10-reality.json
sed -i \
  -e "s|<UUID>|${UUID}|g" \
  -e "s|<REALITY_SNI>|${REALITY_SNI}|g" \
  -e "s|<REALITY_PRIVATE_KEY>|${PRIV_KEY}|g" \
  -e "s|<SHORT_ID>|${SHORT_ID}|g" \
  /etc/sing-box/conf.d/10-reality.json

# 输出客户端连接参数
printf 'UUID=%s\nPUBLIC_KEY=%s\nSHORT_ID=%s\n' "${UUID}" "${PUB_KEY}" "${SHORT_ID}"
```

## 🔧 OpenRC 服务管理

安装服务脚本并设为开机自启：

```sh
# 拉取 OpenRC 服务脚本
BASE="https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/openrc"
wget -qO- "${BASE}/sing-box.initd" \
  | install -o root -g root -m 0755 /dev/stdin /etc/init.d/sing-box

# 加入开机自启并启动服务
rc-update add sing-box default
rc-service sing-box start
```

日常校验、重载与状态检查：

```sh
# 检查合并配置
rc-service sing-box checkconfig

# 热重载配置并查看服务状态
rc-service sing-box reload
rc-service sing-box status
```
