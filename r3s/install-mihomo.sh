#!/bin/bash
set -euo pipefail

# https://github.com/MetaCubeX/mihomo/releases
# https://github.com/Zephyruso/zashboard
tmp=$(mktemp -d /usr/bin/mihomo.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

fetch() {
    curl -fsSL --connect-timeout 10 -Y 1024 "https://${PROXY_GITHUB:-}$1"
}

api=api.github.com/repos/MetaCubeX/mihomo/releases/latest
tag=$(curl -fsSL -m 15 "https://${PROXY_GITHUB:-}$api" | jq -er .tag_name)
release=github.com/MetaCubeX/mihomo/releases/download/$tag
fetch "$release/mihomo-linux-arm64-$tag.gz" | gzip -dc > "$tmp/mihomo"
chmod 755 "$tmp/mihomo"
"$tmp/mihomo" -v

fetch raw.githubusercontent.com/MetaCubeX/mihomo/Meta/.github/release/mihomo.service \
    > "$tmp/mihomo.service"
fetch github.com/Zephyruso/zashboard/archive/refs/heads/gh-pages.zip > "$tmp/ui.zip"
unzip -q "$tmp/ui.zip" -d "$tmp"
test -s "$tmp/zashboard-gh-pages/index.html"

mkdir -p /etc/mihomo/ui/zashboard
cp -a "$tmp/zashboard-gh-pages/." /etc/mihomo/ui/zashboard/
install -m 644 "$tmp/mihomo.service" /etc/systemd/system/mihomo.service
mv -f "$tmp/mihomo" /usr/bin/mihomo
systemctl daemon-reload
