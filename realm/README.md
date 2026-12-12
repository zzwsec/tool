# Realm

[上游](https://github.com/zhboner/realm) · [安装脚本](install.sh) · amd64 / arm64

## 📦 安装

将本机 `5001` 转发到 `192.0.2.2:443`。替换目标地址，去掉 `-u` 则只转发 TCP。

```sh
curl -fsSL -Y 1024 https://raw.githubusercontent.com/zzwsec/tool/main/realm/install.sh |
    sh -s -- -l 5001 -r 192.0.2.2:443 -u
```

支持 apt、dnf 和 apk。无参数运行会写入示例配置并启动服务。再次运行会覆盖 `/etc/realm/realm.toml`。

| 参数 | 用法 |
| --- | --- |
| `-l` | 端口或 `地址:端口`，默认 `0.0.0.0:5001` |
| `-r` | 目标 `地址:端口`，指定 `-l` 时必填 |
| `-u` | 同时转发 UDP |

## ⚙️ 多端口

在 `/etc/realm/realm.toml` 末尾追加。

```toml
[[endpoints]]
listen = "0.0.0.0:5002"
remote = "192.0.2.2:8443"
```

## 🔧 重启与日志

```sh
# systemd
systemctl restart realm
journalctl -u realm -n 30
```

```sh
# OpenRC
rc-service realm restart
tail -n 30 /var/log/realm.log
```
