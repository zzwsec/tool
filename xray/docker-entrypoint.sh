#!/bin/sh
set -eu
umask 077

data=/xray/data
credentials=$data/credentials.json

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }
field() { printf '%s\n' "$1" | awk -F ': ' -v k="$2" '$1 == k {print $2; exit}'; }

check_config() {
    # Xray warns about non-443 listeners even when the config is valid.
    output=$(xray run -test -config "$1" 2>&1) || die "$output" "$?"
}

prepare_credentials() {
    if [ -e "$credentials" ]; then
        creds=$(jq -er '
            select(.shortId | test("^([0-9a-fA-F]{2}){1,8}$"))
            | [.uuid, .privateKey, .shortId]
            | select(all(type == "string" and length > 0))
            | @tsv
        ' "$credentials" 2>/dev/null) || die "Invalid credentials: $credentials"
        read -r UUID PRIVATE_KEY SHORT_ID <<EOF
$creds
EOF
        keys=$(xray x25519 -i "$PRIVATE_KEY")
    else
        UUID=$(xray uuid)
        SHORT_ID=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
        keys=$(xray x25519)
    fi

    PRIVATE_KEY=$(field "$keys" 'PrivateKey')
    PUBLIC_KEY=$(field "$keys" 'Password (PublicKey)')
    [ -n "$PRIVATE_KEY" ] && [ -n "$PUBLIC_KEY" ] || die 'Could not parse xray x25519 output.'
}

render_server_config() {
    case "$IP_PREFER" in
        ipv4) strategy=UseIPv4v6 ;;
        ipv6) strategy=UseIPv6v4 ;;
        *) die "Invalid IP_PREFER: $IP_PREFER" ;;
    esac

    # https://xtls.github.io/config/
    jq -n \
        --arg sni "$SNI" \
        --arg uuid "$UUID" \
        --arg key "$PRIVATE_KEY" \
        --arg sid "$SHORT_ID" \
        --arg strategy "$strategy" '
{
  log: {loglevel: "warning"},
  inbounds: [{
    tag: "vless-reality",
    listen: "::",
    port: 30000,
    protocol: "vless",
    settings: {
      clients: [{id: $uuid, flow: "xtls-rprx-vision"}],
      decryption: "none"
    },
    streamSettings: {
      network: "raw",
      security: "reality",
      realitySettings: {
        target: "\($sni):443",
        serverNames: [$sni],
        privateKey: $key,
        shortIds: [$sid]
      }
    },
    sniffing: {
      enabled: true,
      destOverride: ["http", "quic", "tls"],
      routeOnly: true
    }
  }],
  outbounds: [
    {tag: "direct", protocol: "freedom", streamSettings: {sockopt: {domainStrategy: $strategy}}},
    {tag: "block", protocol: "blackhole"}
  ],
  routing: {
    domainStrategy: "IPIfNonMatch",
    rules: [
      {type: "field", protocol: ["bittorrent"], outboundTag: "block"},
      {type: "field", ip: ["geoip:private"], outboundTag: "block"},
      {type: "field", domain: ["geosite:meituan", "domain:ping0.cc"], outboundTag: "block"}
    ]
  }
}'
}

save_credentials() {
    jq -n \
        --arg uuid "$UUID" \
        --arg key "$PRIVATE_KEY" \
        --arg sid "$SHORT_ID" \
        '{uuid: $uuid, privateKey: $key, shortId: $sid}' >"$credentials.tmp"
    mv -f "$credentials.tmp" "$credentials"
}

write_client_configs() {
    for endpoint in https://ipv4.ip.sb https://ipv6.ip.sb; do
        address=$(wget -qO- -T 3 "$endpoint" 2>/dev/null | tr -d '[:space:]')
        [ -n "$address" ] && break
    done
    if [ -z "$address" ]; then
        printf 'Warning: Public IP lookup failed; client configs were not updated. Xray will still start.\n' >&2
        return 0
    fi

    case "$address" in
        *:*) uri_host="[$address]" ;;
        *) uri_host=$address ;;
    esac

    printf '\n---------------- VLESS LINK ----------------\n'
    printf 'vless://%s@%s:30000?encryption=none&security=reality&flow=xtls-rprx-vision&type=tcp&sni=%s&pbk=%s&sid=%s&fp=chrome#REALITY\n' \
        "$UUID" "$uri_host" "$SNI" "$PUBLIC_KEY" "$SHORT_ID" | tee "$data/link.txt"

    printf '\n--------------- MIHOMO PROXY ---------------\n'
    tee "$data/mihomo.yaml" <<EOF
- name: "REALITY"
  type: vless
  server: "${address}"
  port: 30000
  uuid: "${UUID}"
  network: tcp
  tls: true
  udp: true
  flow: xtls-rprx-vision
  servername: "${SNI}"
  client-fingerprint: chrome
  reality-opts:
    public-key: "${PUBLIC_KEY}"
    short-id: "${SHORT_ID}"
    support-x25519mlkem768: true
EOF
    printf '%s\n\n' '--------------------------------------------'
}

main() {
    [ "$#" -eq 0 ] || exec "$@"

    config=/xray/config.json
    if [ -e "$config" ]; then
        [ -f "$config" ] || die "Not a file: $config"
        check_config "$config"
    else
        config=/tmp/config.json
        mkdir -p "$data"
        prepare_credentials
        render_server_config >"$config"
        check_config "$config"
        [ -e "$credentials" ] || save_credentials
        write_client_configs
    fi

    exec xray run -config "$config"
}

main "$@"
