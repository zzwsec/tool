# Xray

[![xray](https://github.com/zzwsec/tool/actions/workflows/xray.yaml/badge.svg?branch=main)](https://github.com/zzwsec/tool/actions/workflows/xray.yaml)

VLESS + Vision + REALITY 容器镜像，支持 `linux/amd64` 与 `linux/arm64`。

## 🚀 启动

```sh
curl -fsSLO -Y 1024 https://raw.githubusercontent.com/zzwsec/tool/main/xray/docker-compose.yaml
docker compose up -d
docker compose logs -n 50
```

首次启动会自动生成凭证并持久化到命名卷 `xray-data`（容器内 `/xray/data/`），节点配置直接输出在日志中：

| 文件 | 说明 |
| --- | --- |
| `credentials.json` | 持久化的 UUID、X25519 私钥与 Short ID |
| `mihomo.yaml` | 可直接贴入 Mihomo `proxies:` 的节点配置（含 `support-x25519mlkem768: true`） |
| `link.txt` | 标准 `vless://` 分享链接 |

## ⚙️ 配置

- **修改伪装域名**：调整 `docker-compose.yaml` 中的 `SNI` 后执行 `docker compose up -d`，会沿用 `xray-data` 卷中的凭证重新生成配置。
- **出站 IP 优先级**：通过 `IP_PREFER` 控制，`ipv4`（默认，对应 `UseIPv4v6`）或 `ipv6`（对应 `UseIPv6v4`）。
- **使用自定义配置**：将配置文件挂载到容器内 `/xray/config.json`，entrypoint 会跳过自动生成并直接校验启动。

## 🔨 构建

```sh
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t zzwsec/xray:latest \
  -t zzwsec/xray:v26.11.9 \
  --push .
```
