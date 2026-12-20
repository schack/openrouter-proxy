#!/bin/sh
set -eu

# Drain the request headers before writing the response.
while IFS= read -r line; do
    [ "$line" != "$(printf '\r')" ] || break
done

printf 'HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n'
printf 'data: first\n\n'
# Hold the final event until the client has seen the first one.
timeout 15 sh -c 'until [ -f /signal/first-received ]; do sleep 0.1; done'
printf 'data: last\n\n'
