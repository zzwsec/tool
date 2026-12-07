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

ARCH_TYPE=""
INIT_SYSTEM=""
PACKAGE_TOOL=""
CERT_MODE="self-signed"
PORT="443"
DOWN_URL=""
ACME_DOMAIN=""
ACME_EMAIL=""
CF_API_TOKEN=""
ZONE_NAME=""
SERVER_ADDR=""
CERT_FINGERPRINT=""
PASSWORD=""
UP_MBPS=""
DOWN_MBPS=""
TMP_BIN=""

STEP=0
TOTAL_STEPS=5

if [ -t 1 ]; then
    ESC=$(printf '\033')
    C_CYAN="${ESC}[1;36m"; C_GREEN="${ESC}[1;32m"; C_YELLOW="${ESC}[1;33m"
    C_RED="${ESC}[1;31m"; C_BOLD="${ESC}[1m"; C_DIM="${ESC}[2m"; C_RESET="${ESC}[0m"
else
    C_CYAN=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_BOLD=""; C_DIM=""; C_RESET=""
fi

step() { STEP=$((STEP + 1)); printf '\n%s[%d/%d]%s %s%s%s\n' "$C_CYAN" "$STEP" "$TOTAL_STEPS" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"; }
ok()   { printf '      %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$1"; }
warn() { printf '      %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$1"; }
die()  { printf '\n      %s✗ Error:%s %s\n' "$C_RED" "$C_RESET" "$1" >&2; exit "${2:-1}"; }

cleanup() {
    [ -n "$TMP_BIN" ] && rm -f "$TMP_BIN" || true
}
trap cleanup EXIT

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
    exit 1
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
            *) usage ;;
        esac
    done

    if [ -n "$CF_API_TOKEN" ] || [ -n "$ACME_DOMAIN" ] || [ -n "$ACME_EMAIL" ] || [ -n "$ZONE_NAME" ]; then
        CERT_MODE="acme"
        TOTAL_STEPS=6
        if [ -z "$CF_API_TOKEN" ] || [ -z "$ACME_DOMAIN" ] || [ -z "$ACME_EMAIL" ]; then
            die "-t (Token), -d (Domain), and -e (Email) are required for CF ACME mode."
        fi
        ZONE_NAME="${ZONE_NAME:-${ACME_DOMAIN#*.}}"
        SERVER_ADDR="$ACME_DOMAIN"
    fi
}

check_system() {
    step "Checking system environment"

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

    ok "Arch: ${ARCH_TYPE} | Init: ${INIT_SYSTEM} | Pkg: ${PACKAGE_TOOL}"
}

install_deps() {
    step "Checking dependencies"
    local pkgs=""
    for cmd in curl openssl; do
        command -v "$cmd" >/dev/null 2>&1 || pkgs="$pkgs $cmd"
    done
    if [ "$CERT_MODE" = "acme" ] && ! command -v jq >/dev/null 2>&1; then
        pkgs="$pkgs jq"
    fi

    if [ "$PACKAGE_TOOL" = "apk" ]; then
        [ -f /etc/ssl/certs/ca-certificates.crt ] || pkgs="$pkgs ca-certificates"
        command -v setcap >/dev/null 2>&1 || pkgs="$pkgs libcap"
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
        ok "Installed:${pkgs}"
    else
        ok "All dependencies satisfied"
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
    step "Verifying Cloudflare API token"
    local resp
    resp=$(curl -sS "${CF_API_TEST_URL}" -H "Authorization: Bearer ${CF_API_TOKEN}")
    if ! printf '%s' "$resp" | jq -e '.success == true and .result.status == "active"' >/dev/null 2>&1; then
        die "CF token is not valid or lacks permissions."
    fi
    ok "Token is valid and active"
}

fetch_bin() {
    local rc=0
    curl -fsL -m 15 -o "$TMP_BIN" "$1" || rc=$?
    if [ "$rc" -eq 28 ]; then
        die "Download timed out (>15s): $1"
    elif [ "$rc" -ne 0 ]; then
        return "$rc"
    fi
    chmod 755 "$TMP_BIN"
}

download_hysteria() {
    step "Downloading Hysteria 2"
    local out="" ver="" tag=""
    TMP_BIN=$(mktemp "${BIN_FILENAME}.XXXXXX")

    if [ "$ARCH_TYPE" = "amd64" ] && fetch_bin "${DOWN_URL}-avx" && out=$("$TMP_BIN" version 2>/dev/null); then
        tag=" [AVX]"
    else
        if [ "$ARCH_TYPE" = "amd64" ]; then
            warn "AVX binary unavailable or unsupported, falling back to standard binary"
        fi
        fetch_bin "$DOWN_URL" || die "Download failed: $DOWN_URL"
        out=$("$TMP_BIN" version)
    fi

    mv -f "$TMP_BIN" "$BIN_FILENAME"
    TMP_BIN=""
    ver=$(printf '%s\n' "$out" | sed -n 's/^Version:[[:space:]]*//p')
    ok "Installed ${BIN_FILENAME}${ver:+ ($ver)}${tag}"
}

setup_dns() {
    step "Configuring Cloudflare DNS"
    local ip zone_id resp record_id record_ip record_proxied method url action err_msg
    ip=$(get_public_ip)

    zone_id=$(curl -sS "https://api.cloudflare.com/client/v4/zones?name=${ZONE_NAME}" \
      -H "Authorization: Bearer ${CF_API_TOKEN}" | jq -r '.result[0].id // empty')

    if [ -z "$zone_id" ]; then
        die "Unable to obtain Zone ID for ${ZONE_NAME}."
    fi

    resp=$(curl -sS "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records?type=A&name=${ACME_DOMAIN}" \
      -H "Authorization: Bearer ${CF_API_TOKEN}")
    record_id=$(printf '%s' "$resp" | jq -r '.result[0].id // empty')
    record_ip=$(printf '%s' "$resp" | jq -r '.result[0].content // empty')
    record_proxied=$(printf '%s' "$resp" | jq -r '.result[0].proxied // empty')

    if [ -n "$record_id" ] && [ "$record_ip" = "$ip" ] && [ "$record_proxied" = "false" ]; then
        ok "A record unchanged: ${ACME_DOMAIN} -> ${ip}"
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

    resp=$(curl -sS -X "$method" "$url" \
      -H "Authorization: Bearer ${CF_API_TOKEN}" \
      -H "Content-Type: application/json" \
      --data "{\"type\":\"A\",\"name\":\"${ACME_DOMAIN}\",\"content\":\"${ip}\",\"ttl\":60,\"proxied\":false}")

    if printf '%s' "$resp" | jq -e '.success == true' >/dev/null 2>&1; then
        ok "A record ${action}: ${ACME_DOMAIN} -> ${ip}"
    else
        err_msg=$(printf '%s' "$resp" | jq -r '.errors[0].message // "unknown error"')
        warn "Failed to update DNS (${err_msg})"
    fi
}

generate_self_signed_cert() {
    step "Generating self-signed IP certificate"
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
    ok "IP: ${SERVER_ADDR}"
}

configure_and_start() {
    step "Configuring and starting service"
    mkdir -p "$CONFIG_DIR"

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
  password: ${PASSWORD}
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
        setcap 'cap_net_bind_service,cap_net_admin,cap_net_raw=+ep' "$BIN_FILENAME"
        cat > "$OPENRC_SERVICE" <<EOF
#!/sbin/openrc-run

name="Hysteria Server Service"
command="${BIN_FILENAME}"
command_args="server --config ${CONFIG_DIR}/config.yaml"
command_user="hysteria:hysteria"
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

    ok "hysteria-server is running (port ${PORT}/udp)"
}

print_summary() {
    local host_name uri_params
    host_name=$(uname -n)

    if [ "$CERT_MODE" = "acme" ]; then
        uri_params="sni=${ACME_DOMAIN}"
    else
        uri_params="insecure=1&pinSHA256=${CERT_FINGERPRINT}"
    fi
    if [ -n "$DOWN_MBPS" ]; then uri_params="${uri_params}&up=${DOWN_MBPS}mbps"; fi
    if [ -n "$UP_MBPS" ]; then uri_params="${uri_params}&down=${UP_MBPS}mbps"; fi

    cat <<EOF

${C_GREEN}=======================================================
✅ Hysteria 2 Installed Successfully!
=======================================================${C_RESET}

${C_CYAN}Option 1: YAML Config${C_RESET}
${C_DIM}-------------------------------------------------------${C_RESET}
proxies:
  - name: "${host_name}"
    type: hysteria2
    server: ${SERVER_ADDR}
    port: ${PORT}
    udp: true
    password: "${PASSWORD}"
EOF
    if [ "$CERT_MODE" = "acme" ]; then printf '    sni: %s\n' "$ACME_DOMAIN"; fi
    if [ -n "$DOWN_MBPS" ]; then printf '    up: %s Mbps\n' "$DOWN_MBPS"; fi
    if [ -n "$UP_MBPS" ]; then printf '    down: %s Mbps\n' "$UP_MBPS"; fi
    printf '    skip-cert-verify: false\n'
    if [ "$CERT_MODE" = "self-signed" ]; then printf '    fingerprint: "%s"\n' "$CERT_FINGERPRINT"; fi
    cat <<EOF
    alpn:
      - h3
${C_DIM}-------------------------------------------------------${C_RESET}

${C_CYAN}Option 2: URI Scheme${C_RESET}
${C_DIM}-------------------------------------------------------${C_RESET}
hy2://${PASSWORD}@${SERVER_ADDR}:${PORT}?${uri_params}#${host_name}
${C_DIM}-------------------------------------------------------${C_RESET}

${C_YELLOW}📌 Notes${C_RESET}
1. Ensure UDP port ${PORT} is open in your firewall / security group.
2. Bandwidth is unlimited (BBR) by default. Pass -U / -D to enable Brutal limits.
EOF
    if [ "$CERT_MODE" = "acme" ]; then
        if [ "$INIT_SYSTEM" = "systemd" ]; then
            printf '3. ACME cert issuance takes ~30s on first run. Check logs: journalctl -u hysteria-server -n 30 --no-pager -l\n'
        else
            printf '3. ACME cert issuance takes ~30s on first run. Check logs: tail -n 30 /var/log/hysteria-server.log\n'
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
