#!/usr/bin/env bash

# https://docs.docker.com/reference/api/hub/latest/
docker_tags() {
    local url="https://hub.docker.com/v2/repositories/$1/tags?page_size=100"
    local response page
    while [[ -n "$url" ]]; do
        response=$(curl -sSL --connect-timeout 10 -m 30 -w '%{http_code}' "$url") || return 1
        case "${response: -3}" in
            200) page=${response%???} ;;
            404) return 0 ;;
            *) echo "Docker Hub returned HTTP ${response: -3}" >&2; return 1 ;;
        esac
        jq -r '.results[].name' <<< "$page" || return 1
        url=$(jq -r '.next // empty' <<< "$page") || return 1
    done
}

latest_alpine() {
    curl -fsSL --connect-timeout 10 -m 30 \
        'https://hub.docker.com/v2/repositories/library/alpine/tags?page_size=100' |
        jq -r '.results[].name' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1
}

# Usage: newer <upstream> <published>
newer() {
    [[ $(printf '%s\n' "$1" "$2" | sort -V | tail -1) != "$2" ]]
}
