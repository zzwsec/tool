# Sing-Box

开箱即用的 VLESS + Vision + REALITY 容器镜像，支持 `linux/amd64` 与 `linux/arm64`。

## 快速启动

```sh
curl -fsSLO https://raw.githubusercontent.com/zzwsec/tool/refs/heads/main/sing-box/docker-compose.yaml
docker compose up -d
docker compose logs -n 50
```

首次启动会自动生成凭证并持久化到命名卷 `sing-box-data`（容器内 `/sing-box/data/`），节点配置直接输出在日志中：

| 文件 | 说明 |
| --- | --- |
| `credentials.json` | 持久化的 UUID、REALITY 密钥对与 Short ID |
| `mihomo.yaml` | 可直接贴入 Mihomo `proxies:` 的节点配置 |
| `link.txt` | 标准 `vless://` 分享链接 |

## 常用调整

- **修改伪装域名**：调整 `docker-compose.yaml` 中的 `SNI` 后执行 `docker compose up -d`，会沿用 `sing-box-data` 卷中的凭证重新生成配置。
- **出站 IP 优先级**：通过 `IP_PREFER` 控制，`ipv4`（默认，对应 `prefer_ipv4`）或 `ipv6`（对应 `prefer_ipv6`）。
- **使用自定义配置**：将配置文件挂载到容器内 `/sing-box/config.json`，entrypoint 会跳过自动生成并直接校验启动。

## 手动构建

```sh
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t zzwsec/sing-box:latest \
  -t zzwsec/sing-box:v1.14.7 \
  --push .
```
