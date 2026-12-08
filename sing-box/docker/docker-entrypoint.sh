#!/bin/sh
set -eu
umask 077

data=/sing-box/data
config=/sing-box/config.json
credentials=$data/credentials.json
runtime_config=/tmp/config.json

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
field() { printf '%s\n' "$1" | awk -F ': ' -v k="$2" '$1 == k {print $2; exit}'; }

check_config() {
    check_output=$(sing-box check -D "$data" -c "$1" 2>&1) || {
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
    exec sing-box run -D "$data" -c "$config"
}

configure_environment() {
    SNI=${SNI:-music.apple.com}
    IP_PREFER=${IP_PREFER:-ipv4}
    case "$IP_PREFER" in
        ipv4) DNS_STRATEGY=prefer_ipv4 ;;
        ipv6) DNS_STRATEGY=prefer_ipv6 ;;
        *) die "Invalid IP_PREFER: $IP_PREFER (expected ipv4 or ipv6)" ;;
    esac
}

prepare_credentials() {
    if [ -e "$credentials" ]; then
        creds=$(jq -er '
            if type == "object"
                and (.uuid | type == "string" and length > 0)
                and (.privateKey | type == "string" and length > 0)
                and (.publicKey | type == "string" and length > 0)
                and (.shortId | type == "string" and test("^([0-9a-fA-F]{2}){1,8}$"))
            then [.uuid, .privateKey, .publicKey, .shortId] | @tsv
            else error("invalid") end
        ' "$credentials" 2>/dev/null) || die "Invalid credentials file: $credentials"
        IFS=$(printf '\t') read -r UUID PRIVATE_KEY PUBLIC_KEY SHORT_ID <<EOF
$creds
EOF
        return 0
    fi

    UUID=$(sing-box generate uuid)
    SHORT_ID=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    keys=$(sing-box generate reality-keypair)
    PRIVATE_KEY=$(field "$keys" 'PrivateKey')
    PUBLIC_KEY=$(field "$keys" 'PublicKey')
    [ -n "$PRIVATE_KEY" ] && [ -n "$PUBLIC_KEY" ] || die 'Could not parse REALITY keypair.'
}

render_server_config() {
    jq -n \
        --arg sni "$SNI" \
        --arg uuid "$UUID" \
        --arg key "$PRIVATE_KEY" \
        --arg sid "$SHORT_ID" \
        --arg strategy "$DNS_STRATEGY" '
{
  log: {level: "warn", timestamp: true},
  dns: {
    servers: [{type: "local", tag: "local-dns"}],
    strategy: $strategy
  },
  inbounds: [{
    type: "vless",
    tag: "reality-in",
    listen: "::",
    listen_port: 30000,
    users: [{uuid: $uuid, flow: "xtls-rprx-vision"}],
    tls: {
      enabled: true,
      server_name: $sni,
      reality: {
        enabled: true,
        handshake: {server: $sni, server_port: 443},
        private_key: $key,
        short_id: [$sid]
      }
    }
  }],
  outbounds: [{type: "direct", tag: "direct-out"}],
  http_clients: [{tag: "direct-http"}],
  route: {
    default_domain_resolver: "local-dns",
    default_http_client: "direct-http",
    rule_set: [{
      type: "remote",
      tag: "geosite-meituan",
      format: "binary",
      url: "https://fastly.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set/geosite-meituan.srs",
      update_interval: "1d"
    }],
    rules: [
      {action: "sniff"},
      {protocol: "bittorrent", action: "reject"},
      {domain_suffix: ["ping0.cc"], action: "reject"},
      {rule_set: ["geosite-meituan"], action: "reject"},
      {action: "resolve", server: "local-dns"},
      {ip_is_private: true, action: "reject"}
    ],
    final: "direct-out"
  },
  experimental: {
    cache_file: {enabled: true}
  }
}'
}

save_credentials() {
    jq -n \
        --arg uuid "$UUID" \
        --arg key "$PRIVATE_KEY" \
        --arg pub "$PUBLIC_KEY" \
        --arg sid "$SHORT_ID" \
        '{uuid: $uuid, privateKey: $key, publicKey: $pub, shortId: $sid}' >"$credentials.tmp"
    mv -f "$credentials.tmp" "$credentials"
}

write_client_configs() {
    for endpoint in https://ipv4.ip.sb https://ipv6.ip.sb; do
        address=$(wget -qO- -T 3 "$endpoint" 2>/dev/null | tr -d '[:space:]')
        [ -n "$address" ] && break
    done
    if [ -z "$address" ]; then
        printf 'Warning: Public IP lookup failed; client configs were not updated. sing-box will still start.\n' >&2
        return 0
    fi

    case "$address" in
        *:*) uri_host="[$address]" ;;
        *) uri_host=$address ;;
    esac

    printf '\n---------------- VLESS LINK ----------------\n'
    printf 'vless://%s@%s:30000?encryption=none&security=reality&flow=xtls-rprx-vision&type=tcp&sni=%s&pbk=%s&sid=%s&fp=firefox#REALITY\n' \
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
  packet-encoding: xudp
  flow: xtls-rprx-vision
  servername: "${SNI}"
  client-fingerprint: firefox
  reality-opts:
    public-key: "${PUBLIC_KEY}"
    short-id: "${SHORT_ID}"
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
    exec sing-box run -D "$data" -c "$runtime_config"
}

main "$@"
