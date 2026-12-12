ARG ALPINE_IMAGE="alpine:3.25"

FROM ${ALPINE_IMAGE} AS download

ARG SING_BOX_VERSION=1.14.9
ARG TARGETARCH

RUN set -eux -o pipefail \
    && apk add --no-cache curl \
    && case "$TARGETARCH" in \
        amd64|arm64) asset="sing-box-${SING_BOX_VERSION}-linux-${TARGETARCH}-musl" ;; \
        *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && curl -fsSL --connect-timeout 10 -Y 1024 \
        "https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/${asset}.tar.gz" \
        | tar -xz --no-same-owner -C /usr/local/bin --strip-components=1 "${asset}/sing-box"

FROM ${ALPINE_IMAGE}

RUN apk add --no-cache jq

COPY --from=download --chmod=755 /usr/local/bin/sing-box /usr/local/bin/sing-box
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

ENV SNI=music.apple.com \
    IP_PREFER=ipv4

WORKDIR /sing-box
EXPOSE 30000/tcp
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
