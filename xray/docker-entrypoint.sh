#!/bin/sh
set -eu
umask 077

data=/xray/data
config=/xray/config.json
credentials=$data/credentials.json
runtime_config=/tmp/config.json

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
field() { printf '%s\n' "$1" | awk -F ': ' -v k="$2" '$1 == k {print $2; exit}'; }

check_config() {
    check_output=$(xray run -test -config "$1" 2>&1) || {
        check_status=$?
        printf '%s\n' "$check_output" >&2
        exit "$check_status"
    }
}

run_custom_config() {
    [ -f "$config" ] && [ -s "$config" ] && [ -r "$config" ] \
        || die "$config exists but must be a readable, non-empty regular file."
    printf 'Using existing %s.\n' "$config"
    check_config "$config"
    exec xray run -config "$config"
}

configure_environment() {
    SNI=${SNI:-music.apple.com}
    IP_PREFER=${IP_PREFER:-ipv4}
    case "$IP_PREFER" in
        ipv4) DOMAIN_STRATEGY=UseIPv4v6 ;;
        ipv6) DOMAIN_STRATEGY=UseIPv6v4 ;;
        *) die "Invalid IP_PREFER: $IP_PREFER (expected ipv4 or ipv6)" ;;
    esac
}

prepare_credentials() {
    if [ -e "$credentials" ]; then
        creds=$(jq -er '
            if type == "object"
                and (.uuid | type == "string" and length > 0)
                and (.privateKey | type == "string" and length > 0)
                and (.shortId | type == "string" and test("^([0-9a-fA-F]{2}){1,8}$"))
            then [.uuid, .privateKey, .shortId] | @tsv
            else error("invalid") end
        ' "$credentials" 2>/dev/null) || die "Invalid credentials file: $credentials"
        IFS=$(printf '\t') read -r UUID PRIVATE_KEY SHORT_ID <<EOF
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
    jq -n \
        --arg sni "$SNI" \
        --arg uuid "$UUID" \
        --arg key "$PRIVATE_KEY" \
        --arg sid "$SHORT_ID" \
        --arg strategy "$DOMAIN_STRATEGY" '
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
    [ "$#" -gt 0 ] && exec "$@"
    [ -e "$config" ] && run_custom_config

    configure_environment
    mkdir -p "$data"
    prepare_credentials

    render_server_config >"$runtime_config"
    check_config "$runtime_config"
    [ -e "$credentials" ] || save_credentials

    write_client_configs
    exec xray run -config "$runtime_config"
}

main "$@"
