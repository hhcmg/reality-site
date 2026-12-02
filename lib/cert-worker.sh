#!/usr/bin/env bash
# The deployed file contains common.sh and cert.sh above this entry point.
rs_worker_run() (
    rs_require_root
    rs_lock
    rs_load_state
    if [[ $(jq -r .status "$STATE_FILE") != ready || $CERT_MODE == manual ]]; then
        return 0
    fi
    if [[ -e "$DATA_DIR/.domain-change.pending" || -L "$DATA_DIR/.domain-change.pending" ]]; then
        die '域名变更尚待恢复，请运行网站管理命令完成恢复。'
    fi
    [[ -f "$RS_UNIT_DIR/$SERVICE_NAME" ]] || die '找不到网站的 systemd 单元。'
    rs_assert_owned_output "$RS_UNIT_DIR/$SERVICE_NAME"
    TMP_DIR=$(mktemp -d /tmp/reality-site-cert.XXXXXXXX) || return 1
    trap 'rm -rf -- "$TMP_DIR"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    rs_cert_renew
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set +a +C +v +x
    set -Eeuo pipefail
    umask 077
    export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
    unset CF_TOKEN CF_ZONE_ID CF_Token CF_Zone_ID CF_Key CF_Email SSLKEYLOGFILE
    DATA_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    STATE_FILE=$DATA_DIR/state.json
    # Read by the bundled certificate and locking functions.
    # shellcheck disable=SC2034
    NGINX_BIN=/usr/sbin/nginx
    SERVICE_NAME=reality-site.service
    RS_UNIT_DIR=/etc/systemd/system
    # shellcheck disable=SC2034
    RS_LOCK_FILE=/run/reality-site.lock
    rs_worker_run
fi
