#!/bin/sh

set -eu

# https://v2.hysteria.network/zh/docs/advanced/Full-Server-Config/
# https://wiki.metacubex.one/config/proxies/hysteria2/
BASE_DOWN_URL="https://github.com/apernet/hysteria/releases/latest/download/hysteria-linux"
BIN_FILENAME="/usr/local/bin/hysteria"
CONFIG_DIR="/etc/hysteria"
SYSTEMD_SERVICE="/etc/systemd/system/hysteria-server.service"
OPENRC_SERVICE="/etc/init.d/hysteria-server"
CF_API_TEST_URL="https://api.cloudflare.com/client/v4/user/tokens/verify"

CERT_MODE="self-signed"
PORT="443"
ACME_DOMAIN=""
ACME_EMAIL=""
CF_API_TOKEN=""
ZONE_NAME=""
PASSWORD=""
UP_MBPS=""
DOWN_MBPS=""

log()  { printf '%s\n' "$*"; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
die()  { printf 'Error: %s\n' "$1" >&2; exit "${2:-1}"; }

usage() {
    cat <<EOF
Usage:
  Self-signed (default): $0 [-p password] [-P port] [-U up_mbps] [-D down_mbps]
  Cloudflare ACME:       $0 -t <CF_Token> -d <domain> -e <email> [-z zone_name] [-p password] [-P port] [-U up_mbps] [-D down_mbps]

  -d  ACME domain (enables CF ACME mode)
  -t  Cloudflare API Token (enables CF ACME mode)
  -e  ACME email (enables CF ACME mode)
  -z  Cloudflare Zone name (default: parent domain of -d)
  -p  Connection password (default: random)
  -P  Listen port (default: 443)
  -U  Server upload / client download limit in Mbps (default: unlimited)
  -D  Server download / client upload limit in Mbps (default: unlimited)
  -h  Show help message
EOF
    exit "$1"
}

parse_args() {
    while getopts "d:t:e:p:P:z:U:D:h" opt; do
        case "$opt" in
            d) ACME_DOMAIN="$OPTARG" ;;
            t) CF_API_TOKEN="$OPTARG" ;;
            e) ACME_EMAIL="$OPTARG" ;;
            p) PASSWORD="$OPTARG" ;;
            P) PORT="$OPTARG" ;;
            z) ZONE_NAME="$OPTARG" ;;
            U) UP_MBPS="$OPTARG" ;;
            D) DOWN_MBPS="$OPTARG" ;;
            h) usage 0 ;;
            *) usage 1 ;;
        esac
    done

    if [ -n "$CF_API_TOKEN" ] || [ -n "$ACME_DOMAIN" ] || [ -n "$ACME_EMAIL" ] || [ -n "$ZONE_NAME" ]; then
        CERT_MODE="acme"
        if [ -z "$CF_API_TOKEN" ] || [ -z "$ACME_DOMAIN" ] || [ -z "$ACME_EMAIL" ]; then
            die "-t (Token), -d (Domain), and -e (Email) are required for CF ACME mode."
        fi
        ZONE_NAME="${ZONE_NAME:-${ACME_DOMAIN#*.}}"
        SERVER_ADDR="$ACME_DOMAIN"
    fi
}

check_system() {
    case "$(uname -m)" in
        x86_64|amd64) ARCH_TYPE="amd64" ;;
        aarch64|arm64) ARCH_TYPE="arm64" ;;
        *) die "Unsupported architecture: $(uname -m)" 1 ;;
    esac
    DOWN_URL="${BASE_DOWN_URL}-${ARCH_TYPE}"

    if [ -d /run/systemd/system ]; then
        INIT_SYSTEM="systemd"
    elif command -v rc-service >/dev/null 2>&1; then
        INIT_SYSTEM="openrc"
    else
        die "Unsupported init system (requires systemd or OpenRC)." 3
    fi

    if command -v apt >/dev/null 2>&1; then
        PACKAGE_TOOL="apt"
    elif command -v dnf >/dev/null 2>&1; then
        PACKAGE_TOOL="dnf"
    elif command -v apk >/dev/null 2>&1; then
        PACKAGE_TOOL="apk"
    else
        die "Unknown package manager." 2
    fi

    log "Arch: ${ARCH_TYPE} | Init: ${INIT_SYSTEM} | Pkg: ${PACKAGE_TOOL}"
}

install_deps() {
    local pkgs=""
    for cmd in curl openssl jq; do
        command -v "$cmd" >/dev/null 2>&1 || pkgs="$pkgs $cmd"
    done

    if [ "$PACKAGE_TOOL" = "apk" ]; then
        [ -f /etc/ssl/certs/ca-certificates.crt ] || pkgs="$pkgs ca-certificates"
    fi

    if [ -n "$pkgs" ]; then
        case "$PACKAGE_TOOL" in
            apt)
                DEBIAN_FRONTEND=noninteractive apt update -qq >/dev/null
                DEBIAN_FRONTEND=noninteractive apt install -qq -y $pkgs >/dev/null
                ;;
            dnf)
                dnf install -q -y $pkgs >/dev/null
                ;;
            apk)
                apk add -q --no-cache $pkgs
                ;;
        esac
        log "Installed:${pkgs}"
    fi

    if [ -z "$PASSWORD" ]; then
        PASSWORD="$(openssl rand -hex 8)"
    fi
}

get_public_ip() {
    local url ip
    for url in \
        "https://api.ip.sb/ip" \
        "https://ipinfo.io/ip" \
        "https://1.1.1.1/cdn-cgi/trace"
    do
        ip=$(curl -fsS -4 -m 1 "$url" 2>/dev/null | sed -n 's/^ip=//; /^[0-9.]\{7,15\}$/p')
        if [ -n "$ip" ]; then
            printf '%s\n' "$ip"
            return 0
        fi
    done
    die "Failed to detect server public IP."
}

validate_cf_token() {
    local resp
    resp=$(curl -sS -m 15 "${CF_API_TEST_URL}" -H "Authorization: Bearer ${CF_API_TOKEN}")
    if ! printf '%s' "$resp" | jq -e '.success == true and .result.status == "active"' >/dev/null 2>&1; then
        die "CF token is not valid or lacks permissions."
    fi
    log "Token is valid and active"
}

fetch_bin() {
    curl -fsSL --connect-timeout 10 -Y 1024 -o "$TMP_BIN" "$1" &&
        chmod 755 "$TMP_BIN"
}

download_hysteria() {
    local out="" ver="" tag=""
    TMP_BIN=$(mktemp "${BIN_FILENAME}.XXXXXX")
    trap 'rm -f "$TMP_BIN"' EXIT

    if [ "$ARCH_TYPE" = "amd64" ] && fetch_bin "${DOWN_URL}-avx" &&
        out=$("$TMP_BIN" version 2>/dev/null); then
        tag=" [AVX]"
    else
        if [ "$ARCH_TYPE" = "amd64" ]; then
            warn "AVX binary unavailable or unsupported, falling back to standard binary"
        fi
        fetch_bin "$DOWN_URL" || die "Download failed: $DOWN_URL"
        out=$("$TMP_BIN" version)
    fi

    mv -f "$TMP_BIN" "$BIN_FILENAME"
    trap - EXIT
    ver=$(printf '%s\n' "$out" | sed -n 's/^Version:[[:space:]]*//p')
    log "Installed ${BIN_FILENAME}${ver:+ ($ver)}${tag}"
}

# https://developers.cloudflare.com/api/resources/dns/subresources/records/
setup_dns() {
    local ip zone_id resp record_id record_ip record_proxied method url action err_msg
    ip=$(get_public_ip)

    zone_id=$(curl -sS -m 15 "https://api.cloudflare.com/client/v4/zones?name=${ZONE_NAME}" \
      -H "Authorization: Bearer ${CF_API_TOKEN}" | jq -r '.result[0].id // empty')

    if [ -z "$zone_id" ]; then
        die "Unable to obtain Zone ID for ${ZONE_NAME}."
    fi

    resp=$(curl -sS -m 15 "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records?type=A&name=${ACME_DOMAIN}" \
      -H "Authorization: Bearer ${CF_API_TOKEN}")
    printf '%s' "$resp" | jq -e '.success' >/dev/null || die "Cloudflare DNS lookup failed."
    record_id=$(printf '%s' "$resp" | jq -r '.result[0].id // empty')
    record_ip=$(printf '%s' "$resp" | jq -r '.result[0].content // empty')
    record_proxied=$(printf '%s' "$resp" | jq -r '.result[0].proxied')

    if [ -n "$record_id" ] && [ "$record_ip" = "$ip" ] && [ "$record_proxied" = "false" ]; then
        log "A record unchanged: ${ACME_DOMAIN} -> ${ip}"
        return 0
    fi

    if [ -n "$record_id" ]; then
        method="PUT"
        url="https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records/${record_id}"
        action="updated"
    else
        method="POST"
        url="https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records"
        action="added"
    fi

    resp=$(curl -sS -m 15 -X "$method" "$url" \
      -H "Authorization: Bearer ${CF_API_TOKEN}" \
      -H "Content-Type: application/json" \
      --data "{\"type\":\"A\",\"name\":\"${ACME_DOMAIN}\",\"content\":\"${ip}\",\"ttl\":60,\"proxied\":false}")

    if printf '%s' "$resp" | jq -e '.success == true' >/dev/null 2>&1; then
        log "A record ${action}: ${ACME_DOMAIN} -> ${ip}"
    else
        err_msg=$(printf '%s' "$resp" | jq -r '.errors[0].message // "unknown error"')
        warn "Failed to update DNS (${err_msg})"
    fi
}

generate_self_signed_cert() {
    mkdir -p "$CONFIG_DIR"
    SERVER_ADDR=$(get_public_ip)

    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "${CONFIG_DIR}/server.key" \
        -out "${CONFIG_DIR}/server.crt" \
        -subj "/CN=${SERVER_ADDR}" \
        -addext "subjectAltName=IP:${SERVER_ADDR}" \
        -days 3650 2>/dev/null

    chmod 600 "${CONFIG_DIR}/server.key"
    CERT_FINGERPRINT=$(openssl x509 -noout -fingerprint -sha256 -in "${CONFIG_DIR}/server.crt" | cut -d'=' -f2)
    log "IP: ${SERVER_ADDR}"
}

configure_and_start() {
    PASSWORD_YAML=$(printf '%s' "$PASSWORD" | jq -Rs .)
    mkdir -p "$CONFIG_DIR"
    chmod 700 "$CONFIG_DIR"

    if [ "$CERT_MODE" = "acme" ]; then
        mkdir -p "${CONFIG_DIR}/acme"
        cat > "${CONFIG_DIR}/config.yaml" <<EOF
listen: :${PORT}

acme:
  domains:
    - ${ACME_DOMAIN}
  email: ${ACME_EMAIL}
  ca: zerossl
  type: dns
  dir: ${CONFIG_DIR}/acme
  dns:
    name: cloudflare
    config:
      cloudflare_api_token: ${CF_API_TOKEN}
EOF
    else
        cat > "${CONFIG_DIR}/config.yaml" <<EOF
listen: :${PORT}

tls:
  cert: ${CONFIG_DIR}/server.crt
  key: ${CONFIG_DIR}/server.key
EOF
    fi

    if [ -n "$UP_MBPS" ] || [ -n "$DOWN_MBPS" ]; then
        printf '\nbandwidth:\n' >> "${CONFIG_DIR}/config.yaml"
        if [ -n "$UP_MBPS" ]; then printf '  up: %s mbps\n' "$UP_MBPS" >> "${CONFIG_DIR}/config.yaml"; fi
        if [ -n "$DOWN_MBPS" ]; then printf '  down: %s mbps\n' "$DOWN_MBPS" >> "${CONFIG_DIR}/config.yaml"; fi
    fi

    cat >> "${CONFIG_DIR}/config.yaml" <<EOF

outbounds:
  - name: direct_output
    type: direct
    direct:
      mode: 46

auth:
  type: password
  password: ${PASSWORD_YAML}
EOF

    if ! id "hysteria" >/dev/null 2>&1; then
        if command -v useradd >/dev/null 2>&1; then
            useradd -r -d /var/lib/hysteria -m hysteria
        else
            addgroup -S hysteria 2>/dev/null || true
            adduser -S -D -H -h /var/lib/hysteria -G hysteria hysteria
            mkdir -p /var/lib/hysteria
            chown hysteria:hysteria /var/lib/hysteria
        fi
    fi
    chmod 600 "$CONFIG_DIR/config.yaml"
    chown -R hysteria:hysteria "$CONFIG_DIR"

    if [ "$INIT_SYSTEM" = "systemd" ]; then
        cat > "$SYSTEMD_SERVICE" <<EOF
[Unit]
Description=Hysteria Server Service
After=network.target

[Service]
Type=simple
ExecStart=${BIN_FILENAME} server --config ${CONFIG_DIR}/config.yaml
WorkingDirectory=~
User=hysteria
Group=hysteria
Environment=HYSTERIA_LOG_LEVEL=info
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
NoNewPrivileges=true
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable --quiet hysteria-server
        systemctl restart hysteria-server
        sleep 1
        systemctl is-active --quiet hysteria-server || {
            systemctl status hysteria-server --no-pager -l >&2
            die "hysteria-server failed to start."
        }
    else
        cat > "$OPENRC_SERVICE" <<EOF
#!/sbin/openrc-run

name="Hysteria Server Service"
command="${BIN_FILENAME}"
command_args="server --config ${CONFIG_DIR}/config.yaml"
command_user="hysteria:hysteria"
capabilities="^cap_net_bind_service,^cap_net_admin,^cap_net_raw"
directory="/var/lib/hysteria"
supervisor="supervise-daemon"
respawn_delay=3
respawn_max=0
output_log="/var/log/hysteria-server.log"
error_log="/var/log/hysteria-server.log"

export HYSTERIA_LOG_LEVEL="info"

depend() {
    need net
    after firewall
}

start_pre() {
    checkpath --file --owner hysteria:hysteria --mode 0644 /var/log/hysteria-server.log
}
EOF
        chmod 755 "$OPENRC_SERVICE"
        rc-update -q add hysteria-server default
        rc-service -q hysteria-server restart
        sleep 1
        rc-service -q hysteria-server status || {
            cat /var/log/hysteria-server.log >&2 2>/dev/null || true
            die "hysteria-server failed to start."
        }
    fi

    log "hysteria-server is running (port ${PORT}/udp)"
}

print_summary() {
    local host_name uri_params auth
    host_name=$(uname -n)
    auth=$(printf '%s' "$PASSWORD" | jq -Rrs @uri)

    if [ "$CERT_MODE" = "acme" ]; then
        uri_params="sni=${ACME_DOMAIN}"
    else
        uri_params="insecure=1&pinSHA256=${CERT_FINGERPRINT}"
    fi
    if [ -n "$DOWN_MBPS" ]; then uri_params="${uri_params}&up=${DOWN_MBPS}mbps"; fi
    if [ -n "$UP_MBPS" ]; then uri_params="${uri_params}&down=${UP_MBPS}mbps"; fi

    cat <<EOF

Mihomo

proxies:
  - name: "${host_name}"
    type: hysteria2
    server: ${SERVER_ADDR}
    port: ${PORT}
    udp: true
    password: ${PASSWORD_YAML}
EOF
    if [ "$CERT_MODE" = "acme" ]; then printf '    sni: %s\n' "$ACME_DOMAIN"; fi
    if [ -n "$DOWN_MBPS" ]; then printf '    up: %s Mbps\n' "$DOWN_MBPS"; fi
    if [ -n "$UP_MBPS" ]; then printf '    down: %s Mbps\n' "$UP_MBPS"; fi
    printf '    skip-cert-verify: false\n'
    if [ "$CERT_MODE" = "self-signed" ]; then printf '    fingerprint: "%s"\n' "$CERT_FINGERPRINT"; fi
    cat <<EOF
    alpn:
      - h3

URI

hy2://${auth}@${SERVER_ADDR}:${PORT}?${uri_params}#${host_name}

Allow UDP port ${PORT} on the server.
EOF
    if [ "$CERT_MODE" = "acme" ]; then
        if [ "$INIT_SYSTEM" = "systemd" ]; then
            printf 'ACME logs: journalctl -u hysteria-server -n 30 --no-pager -l\n'
        else
            printf 'ACME logs: tail -n 30 /var/log/hysteria-server.log\n'
        fi
    fi
}

main() {
    parse_args "$@"
    check_system
    install_deps
    if [ "$CERT_MODE" = "acme" ]; then
        validate_cf_token
        download_hysteria
        setup_dns
    else
        download_hysteria
        generate_self_signed_cert
    fi
    configure_and_start
    print_summary
}

main "$@"
