#!/usr/bin/env bash
# Standalone launcher for the matching GitHub Release.
set -euo pipefail

RELEASE_VERSION='2.0.0'
PAYLOAD_SHA256='b744067e65848ddfa40fc61e533d2f8a21a0714fac23dcb58b7656171f5007a5'

main() {
    local url archive digest
    url="https://github.com/hhcmg/reality-site/releases/download/v$RELEASE_VERSION/reality-site-$RELEASE_VERSION.tar.gz"

    umask 077
    release_dir=$(mktemp -d /tmp/reality-site-release.XXXXXXXXXX)
    trap 'rm -rf -- "$release_dir"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    archive=$release_dir/payload.tar.gz

    if ! curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --output "$archive" "$url"; then
        printf '无法下载 reality-site %s 发布包。\n' "$RELEASE_VERSION" >&2
        return 1
    fi
    digest=$(sha256sum -- "$archive")
    if [[ ${digest%% *} != "$PAYLOAD_SHA256" ]]; then
        printf 'reality-site %s 发布包的 SHA-256 校验失败。\n' "$RELEASE_VERSION" >&2
        return 1
    fi

    tar --no-same-owner --no-same-permissions -xzf "$archive" -C "$release_dir"
    bash "$release_dir/lib/manager.sh" "$@"
}

main "$@"
