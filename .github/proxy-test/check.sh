#!/usr/bin/env bash
set -euo pipefail

export OPENROUTER_API_KEY=sk-or-v1-0
fixtures="$PWD/.github/proxy-test"
state=$(mktemp -d)
name="openrouter-proxy-test-$$"
cleanup() {
    if [[ $1 != 0 ]]; then
        for container in upstream trusted untrusted; do
            docker logs "$name-$container" 2>/dev/null || true
        done
    fi
    docker rm -f "$name-upstream" "$name-trusted" "$name-untrusted" >/dev/null 2>&1 || true
    docker network rm "$name" >/dev/null 2>&1 || true
    docker volume rm "$name" >/dev/null 2>&1 || true
    rm -f "$state/ca-certificates.crt" "$state/upstream.key" "$state/upstream.pem"
    rmdir "$state"
}
trap 'cleanup "$?"' EXIT

openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=openrouter.ai \
    -addext subjectAltName=DNS:openrouter.ai \
    -keyout "$state/upstream.key" -out "$state/ca-certificates.crt" 2>/dev/null
cat "$state/ca-certificates.crt" "$state/upstream.key" > "$state/upstream.pem"
chmod 644 "$state/ca-certificates.crt" "$state/upstream.pem"

docker volume create "$name" >/dev/null
tar -cf - -C "$state" ca-certificates.crt upstream.pem \
    -C "$fixtures" upstream.cfg respond.sh |
    docker run --rm -i --user 0 -v "$name:/state" "$PROXY_IMAGE" tar -xf - -C /state

docker network create "$name" >/dev/null
docker run -d --name "$name-upstream" --network "$name" --network-alias openrouter.ai \
    --read-only --cap-drop=ALL --sysctl net.ipv4.ip_unprivileged_port_start=0 \
    --tmpfs /signal:uid=99,gid=99,mode=0700 -v "$name:/state:ro" "$PROXY_IMAGE" sh -c '
        nc -lk -p 8081 -e /bin/sh /state/respond.sh &
        exec haproxy -db -f /state/upstream.cfg
    ' >/dev/null

wait_for_port() {
    local container=$1 port=$2 attempt
    for ((attempt = 0; attempt < 20; attempt++)); do
        if docker exec "$container" nc -z 127.0.0.1 "$port" 2>/dev/null; then
            return 0
        fi
        sleep 0.25
    done
    echo "$container did not start listening on port $port" >&2
    return 1
}

wait_for_port "$name-upstream" 443

start_proxy() {
    local variant=$1
    shift
    docker run -d --name "$name-$variant" --network "$name" --publish 127.0.0.1::8080 \
        --read-only --cap-drop=ALL --security-opt=no-new-privileges:true \
        --env OPENROUTER_API_KEY "$@" "$PROXY_IMAGE" >/dev/null
    wait_for_port "$name-$variant" 8080 && docker port "$name-$variant" 8080/tcp
}

untrusted=$(start_proxy untrusted)
status=$(curl --silent --show-error --max-time 10 --output /dev/null --write-out '%{http_code}' \
    "http://$untrusted/api/v1/test?stream=true")
[[ "$status" == 503 ]] || { echo "Expected untrusted TLS to fail, got $status"; exit 1; }

trusted=$(start_proxy trusted -v "$name:/etc/ssl/certs:ro")
curl --fail --silent --show-error --no-buffer --max-time 20 \
    -H 'Authorization: Bearer client-supplied' -H 'X-API-Key: client-supplied' \
    -H 'X-Forwarded-For: 192.0.2.1' -H 'X-Forwarded-Host: client.example' \
    -H 'X-Forwarded-Proto: https' -H 'Forwarded: for=192.0.2.1' -H 'Via: 1.1 client' \
    "http://$trusted/api/v1/test?stream=true" | {
    IFS= read -r -t 10 first && [[ "$first" == 'data: first' ]] || {
        echo "The first SSE event did not arrive before the upstream finished." >&2
        exit 1
    }
    docker exec "$name-upstream" touch /signal/first-received
    IFS= read -r -t 5 blank && [[ -z "$blank" ]]
    IFS= read -r -t 5 last && [[ "$last" == 'data: last' ]]
    cat >/dev/null
}
echo "Upstream TLS verification, header rewriting, and SSE streaming passed."
