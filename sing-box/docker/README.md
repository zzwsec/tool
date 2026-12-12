# sing-box

[![sing-box](https://github.com/zzwsec/tool/actions/workflows/sing-box.yaml/badge.svg?branch=main)](https://github.com/zzwsec/tool/actions/workflows/sing-box.yaml)

VLESS + Vision + REALITY 容器镜像，支持 `linux/amd64` 与 `linux/arm64`。

## 🚀 启动

```sh
curl -fsSLO -Y 1024 https://raw.githubusercontent.com/zzwsec/tool/main/sing-box/docker/docker-compose.yaml
docker compose up -d
docker compose logs -n 50
```

首次启动生成凭证，日志输出客户端配置。`/sing-box/data/` 挂载的卷默认为 `<项目名>_sing-box-data`。

| 文件 | 说明 |
| --- | --- |
| `credentials.json` | 持久化的 UUID、REALITY 密钥对与 Short ID |
| `mihomo.yaml` | 可直接贴入 Mihomo `proxies:` 的节点配置 |
| `link.txt` | 标准 `vless://` 分享链接 |

## ⚙️ 配置

- **伪装域名**：修改 `SNI` 后，在同一项目执行 `docker compose up -d`，沿用原凭证。
- **出站 IP 优先级**：通过 `IP_PREFER` 控制，`ipv4`（默认，对应 `prefer_ipv4`）或 `ipv6`（对应 `prefer_ipv6`）。
- **使用自定义配置**：将配置文件挂载到容器内 `/sing-box/config.json`，entrypoint 会跳过自动生成并直接校验启动。

## 🔨 构建

```sh
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t zzwsec/sing-box:latest \
  -t zzwsec/sing-box:v1.14.9 \
  --push .
```
