#!/bin/sh
set -eu

if [ -n "${APP_BIN:-}" ] && [ "$(basename "${1:-}")" = "${APP_BIN}" ]; then
while read -r f; do
    case "$f" in
        *.envsh) [ -x "$f" ] && . "$f" ;;
        *.sh)    [ -x "$f" ] && "$f" ;;
    esac
done << EOF
$(find "/entry.d/" -follow -type f | sort -V)
EOF
fi

exec "$@"
