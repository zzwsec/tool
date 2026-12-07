# Realm 一键安装脚本

支持 Debian/Ubuntu（`apt`）、RHEL/Rocky/Fedora（`dnf`）以及 Alpine Linux（`apk` + OpenRC）。

## 使用方法

### 1. 传参直接配置转发

指定本地监听端口与转发目标，安装后立即可用（`-l` 支持只传端口号如 `5001`，自动补全为 `0.0.0.0:5001`）：

```sh
curl -sSfL https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/realm/install.sh | sh -s -- \
  -l 5001 -r 1.2.3.4:443 -u
```

### 2. 默认模板安装

无参数运行，安装并写入默认示例配置 `/etc/realm/realm.toml`（后续手动编辑目标地址并重启服务）：

```sh
curl -sSfL https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/realm/install.sh | sh
```

## 参数说明

| 参数 | 说明 |
| --- | --- |
| `-l` | 监听端口或 `地址:端口`（可选，默认 `0.0.0.0:5001`；传纯端口如 `8080` 自动补全为 `0.0.0.0:8080`；双栈可传 `[::]:8080`） |
| `-r` | 转发目标 `地址:端口`（不传时写入示例值 `192.0.2.2:443`；传入 `-l` 时必填 `-r`） |
| `-u` | 同时开启 UDP 转发（可选，默认仅转发 TCP） |
| `-h` | 显示帮助信息 |

## 多端口转发与服务管理

如需配置多条转发规则，在 `/etc/realm/realm.toml` 末尾继续追加 `[[endpoints]]` 段并重启服务即可：

```toml
[[endpoints]]
listen = "0.0.0.0:5002"
remote = "1.2.3.4:8443"
```

- **systemd（Debian / Ubuntu / RHEL 等）**：
  ```sh
  systemctl restart realm
  journalctl -u realm -n 30 --no-pager -l
  ```
- **OpenRC（Alpine Linux）**：
  ```sh
  rc-service realm restart
  tail -n 30 /var/log/realm.log
  ```
