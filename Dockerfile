FROM haproxy:3.4.9-alpine@sha256:8f7c50f006092838b784e8a959072202bcff7b79291074134d46d12859b5e66b

LABEL org.opencontainers.image.source="https://github.com/schack/openrouter-proxy"

# Remove this override once the base image includes the CVE-2026-124747 fix.
USER root
RUN apk add --no-cache 'busybox>=1.38.0-r12' 'busybox-binsh>=1.38.0-r12' 'ssl_client>=1.38.0-r12'
USER 99:99

COPY haproxy.cfg /usr/local/etc/haproxy/haproxy.cfg
EXPOSE 8080
