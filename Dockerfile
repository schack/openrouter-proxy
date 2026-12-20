FROM --platform=$BUILDPLATFORM golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS builder

ARG TARGETOS
ARG TARGETARCH
ENV GOTOOLCHAIN=local
WORKDIR /src
COPY go.mod go.sum ./
# Caddy's version command does not read the main module's build metadata.
RUN caddy_version="$(go list -mod=readonly -m -f '{{.Version}}' github.com/caddyserver/caddy/v2)" \
    && CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" go build -mod=readonly -trimpath \
    -ldflags "-X github.com/caddyserver/caddy/v2.CustomVersion=${caddy_version}" \
    -o /usr/bin/caddy github.com/caddyserver/caddy/v2/cmd/caddy \
    && mkdir -p /config/caddy /data/caddy

FROM scratch

LABEL org.opencontainers.image.source="https://github.com/schack/openrouter-proxy"

COPY --from=builder /usr/bin/caddy /usr/bin/caddy
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder --chown=1000:1000 /config/caddy /config/caddy
COPY --from=builder --chown=1000:1000 /data/caddy /data/caddy
COPY Caddyfile /etc/caddy/Caddyfile

ENV XDG_CONFIG_HOME=/config \
    XDG_DATA_HOME=/data

USER 1000:1000
EXPOSE 8080

ENTRYPOINT ["/usr/bin/caddy"]
CMD ["run", "--config", "/etc/caddy/Caddyfile", "--adapter", "caddyfile"]
