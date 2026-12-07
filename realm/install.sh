#!/bin/sh

set -eu

# https://github.com/zhboner/realm
BASE_DOWN_URL="https://github.com/zhboner/realm/releases/latest/download"
BIN_FILENAME="/usr/local/bin/realm"
CONFIG_DIR="/etc/realm"
CONFIG_FILE="/etc/realm/realm.toml"
SYSTEMD_SERVICE="/etc/systemd/system/realm.service"
OPENRC_SERVICE="/etc/init.d/realm"

ARCH_TYPE=""
INIT_SYSTEM=""
PACKAGE_TOOL=""
DOWN_URL=""
LISTEN="0.0.0.0:5001"
REMOTE="192.0.2.2:443"
USE_UDP="false"
CUSTOM_RULE="false"
TMP_DIR=""

STEP=0
TOTAL_STEPS=4

if [ -t 1 ]; then
    ESC=$(printf '\033')
    C_CYAN="${ESC}[1;36m"; C_GREEN="${ESC}[1;32m"; C_YELLOW="${ESC}[1;33m"
    C_RED="${ESC}[1;31m"; C_BOLD="${ESC}[1m"; C_RESET="${ESC}[0m"
else
    C_CYAN=""; C_GREEN=""; C_YELLOW=""; C_RED=""; C_BOLD=""; C_RESET=""
fi

step() { STEP=$((STEP + 1)); printf '\n%s[%d/%d]%s %s%s%s\n' "$C_CYAN" "$STEP" "$TOTAL_STEPS" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"; }
ok()   { printf '      %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$1"; }
warn() { printf '      %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$1"; }
die()  { printf '\n      %s✗ Error:%s %s\n' "$C_RED" "$C_RESET" "$1" >&2; exit "${2:-1}"; }

cleanup() {
    [ -n "$TMP_DIR" ] && rm -rf "$TMP_DIR" || true
}
trap cleanup EXIT

usage() {
    cat <<EOF
Usage:
  Default template: $0
  Custom relay:     $0 -r <remote_host:port> [-l <port|addr:port>] [-u]

  -l  Listen port or address:port (default: 0.0.0.0:5001; bare port like 5001 becomes 0.0.0.0:5001)
  -r  Remote target address:port (default: 192.0.2.2:443)
  -u  Enable UDP relay in addition to TCP (default: TCP only)
  -h  Show help message
EOF
    exit 1
}

parse_args() {
    local arg_l="" arg_r=""
    while getopts "l:r:uh" opt; do
        case "$opt" in
            l) arg_l="$OPTARG" ;;
            r) arg_r="$OPTARG" ;;
            u) USE_UDP="true" ;;
            *) usage ;;
        esac
    done

    if [ -n "$arg_l" ]; then
        case "$arg_l" in
            *:*) LISTEN="$arg_l" ;;
            *)   LISTEN="0.0.0.0:${arg_l}" ;;
        esac
    fi

    if [ -n "$arg_r" ]; then
        REMOTE="$arg_r"
        CUSTOM_RULE="true"
    elif [ -n "$arg_l" ]; then
        die "-r <remote_host:port> is required when -l is specified."
    fi
}

check_system() {
    step "Checking system environment"

    case "$(uname -m)" in
        x86_64|amd64)  ARCH_TYPE="x86_64" ;;
        aarch64|arm64) ARCH_TYPE="aarch64" ;;
        *) die "Unsupported architecture: $(uname -m)" 1 ;;
    esac
    DOWN_URL="${BASE_DOWN_URL}/realm-${ARCH_TYPE}-unknown-linux-musl.tar.gz"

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
    for cmd in curl tar gzip; do
        command -v "$cmd" >/dev/null 2>&1 || pkgs="$pkgs $cmd"
    done

    if [ "$PACKAGE_TOOL" = "apk" ] && [ ! -f /etc/ssl/certs/ca-certificates.crt ]; then
        pkgs="$pkgs ca-certificates"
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
}

download_realm() {
    step "Downloading Realm"
    local rc=0 ver=""
    TMP_DIR=$(mktemp -d)

    curl -fsL -m 15 -o "${TMP_DIR}/realm.tar.gz" "$DOWN_URL" || rc=$?
    if [ "$rc" -eq 28 ]; then
        die "Download timed out (>15s): $DOWN_URL"
    elif [ "$rc" -ne 0 ]; then
        die "Download failed (curl exit $rc): $DOWN_URL"
    fi

    tar -xzf "${TMP_DIR}/realm.tar.gz" -C "$TMP_DIR" realm
    chmod 755 "${TMP_DIR}/realm"
    ver=$("${TMP_DIR}/realm" --version)

    mkdir -p /usr/local/bin
    mv -f "${TMP_DIR}/realm" "$BIN_FILENAME"
    rm -rf "$TMP_DIR"
    TMP_DIR=""

    ok "Installed ${BIN_FILENAME}${ver:+ ($ver)}"
}

configure_and_start() {
    step "Configuring and starting service"
    mkdir -p "$CONFIG_DIR"

    cat > "$CONFIG_FILE" <<EOF
[log]
level = "error"
output = "stdout"

[network]
no_tcp = false
use_udp = ${USE_UDP}
ipv6_only = false

[[endpoints]]
listen = "${LISTEN}"
remote = "${REMOTE}"
EOF

    if [ "$INIT_SYSTEM" = "systemd" ]; then
        cat > "$SYSTEMD_SERVICE" <<EOF
[Unit]
Description=Realm Proxy Service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${BIN_FILENAME} -c ${CONFIG_FILE}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable --quiet realm
        systemctl restart realm
        sleep 1
        systemctl is-active --quiet realm || {
            systemctl status realm --no-pager -l >&2
            die "realm failed to start."
        }
    else
        cat > "$OPENRC_SERVICE" <<EOF
#!/sbin/openrc-run

name="Realm Proxy Service"
command="${BIN_FILENAME}"
command_args="-c ${CONFIG_FILE}"
supervisor="supervise-daemon"
respawn_delay=3
respawn_max=0
output_log="/var/log/realm.log"
error_log="/var/log/realm.log"

depend() {
    need net
    after firewall
}
EOF
        chmod 755 "$OPENRC_SERVICE"
        rc-update -q add realm default
        rc-service -q realm restart
        sleep 1
        rc-service -q realm status || {
            cat /var/log/realm.log >&2 2>/dev/null || true
            die "realm failed to start."
        }
    fi

    local proto="TCP"
    if [ "$USE_UDP" = "true" ]; then proto="TCP+UDP"; fi
    ok "realm is running (${LISTEN} -> ${REMOTE}, ${proto})"

    if [ "$CUSTOM_RULE" = "false" ]; then
        if [ "$INIT_SYSTEM" = "systemd" ]; then
            warn "Default target active. Edit ${CONFIG_FILE} and run: systemctl restart realm"
        else
            warn "Default target active. Edit ${CONFIG_FILE} and run: rc-service realm restart"
        fi
    fi
}

main() {
    parse_args "$@"
    check_system
    install_deps
    download_realm
    configure_and_start
}

main "$@"
