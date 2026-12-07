# Hysteria 2 一键安装脚本

支持 Debian/Ubuntu（`apt`）、RHEL/Rocky/Fedora（`dnf`）以及 Alpine Linux（`apk` + OpenRC）。

## 使用方法

### 1. 默认模式：IP 自签证书

无参数直接运行，自动获取公网 IP 生成自签 IP 证书并启动服务：

```sh
curl -sSfL https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/hy2/install.sh | sh
```

也支持通过参数自定义密码（`-p`）、监听端口（`-P`）、带宽限制（`-U` / `-D`）：

```sh
curl -sSfL https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/hy2/install.sh | sh -s -- -P 8443
```

### 2. Cloudflare ACME 模式：自动签发真实证书

当传入 `-d` / `-t` / `-e` 时自动启用 Cloudflare DNS 验证并签发真实证书（三者必填）：

```sh
curl -sSfL https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/hy2/install.sh | sh -s -- \
  -d abc.example.com -t cf_token -e example@gmail.com
```

## 参数说明

| 参数 | 说明 |
| --- | --- |
| `-d` | ACME 签发域名（传入后启用 CF ACME 模式） |
| `-t` | Cloudflare API Token（传入后启用 CF ACME 模式） |
| `-e` | ACME 邮箱（传入后启用 CF ACME 模式） |
| `-z` | Cloudflare Zone 名称（可选，默认取 `-d` 的主域名） |
| `-p` | 连接密码（可选，默认随机生成 16 位十六进制字符串） |
| `-P` | 监听端口（可选，默认 `443`） |
| `-U` | 服务端上行 / 客户端下行带宽上限，单位 Mbps（可选，默认不限制） |
| `-D` | 服务端下行 / 客户端上行带宽上限，单位 Mbps（可选，默认不限制） |
| `-h` | 显示帮助信息 |

## 验证证书签发 / 查看日志

Cloudflare ACME 模式首次启动时，证书签发通常需要 10~30 秒。看到日志中出现 `certificate obtained successfully` 与 `server up and running` 即表示签发完成：

- **systemd（Debian / Ubuntu / RHEL 等）**：
  ```sh
  journalctl -u hysteria-server -n 30 --no-pager -l
  ```
- **OpenRC（Alpine Linux）**：
  ```sh
  tail -n 30 /var/log/hysteria-server.log
  ```
