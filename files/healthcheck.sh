#!/bin/sh
set -u

port=${PORT:-3333}

case ${HOST:-} in
    unix/*) set -- --unix-socket "${HOST#unix/}" http://localhost/healthcheck ;;
    '') set -- "http://localhost:$port/healthcheck" ;;
    0.0.0.0) set -- "http://127.0.0.1:$port/healthcheck" ;;
    ::) set -- "http://[::1]:$port/healthcheck" ;;
    *:*) set -- "http://[$HOST]:$port/healthcheck" ;;
    *) set -- "http://$HOST:$port/healthcheck" ;;
esac

exec curl -fsSg -o /dev/null --max-time 2 "$@"
