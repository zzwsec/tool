ARG ALPINE_IMAGE="alpine:3.25"

FROM ${ALPINE_IMAGE} AS download

ARG XRAY_VERSION=v26.11.9
ARG TARGETARCH

WORKDIR /usr/local/share/xray

RUN set -eux \
    && apk add --no-cache curl \
    && case "$TARGETARCH" in \
        amd64) asset=Xray-linux-64.zip ;; \
        arm64) asset=Xray-linux-arm64-v8a.zip ;; \
        *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL --connect-timeout 10 -Y 1024 \
        -o /tmp/xray.zip "https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}/${asset}" \
    && unzip -oq /tmp/xray.zip xray -d /usr/local/bin \
    && unzip -oq /tmp/xray.zip geoip.dat geosite.dat -d /usr/local/share/xray \
    && rm /tmp/xray.zip \
    && chmod 755 /usr/local/bin/xray

FROM ${ALPINE_IMAGE}

RUN apk add --no-cache jq

COPY --from=download /usr/local/bin/xray /usr/local/bin/xray
COPY --from=download /usr/local/share/xray/ /usr/local/share/xray/
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

ENV SNI=music.apple.com \
    IP_PREFER=ipv4

WORKDIR /xray
EXPOSE 30000/tcp
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
