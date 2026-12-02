#!/usr/bin/env bash
# Offline test for the two supported ways of invoking a release launcher.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export fixture
mkdir -p "$fixture"/{remote/lib,bin,local/lib}

cat > "$fixture/remote/lib/manager.sh" <<'SH'
set -eu
printf '%s\n' "$@" > "$fixture/received-args"
IFS= read -r line
printf '%s\n' "$line" > "$fixture/received-stdin"
exit "${MANAGER_EXIT:-0}"
SH
printf 'exit 88\n' > "$fixture/local/lib/manager.sh"
tar -C "$fixture/remote" -czf "$fixture/payload.tar.gz" lib/manager.sh
digest=$(sha256sum "$fixture/payload.tar.gz")
sed -E "s/^PAYLOAD_SHA256='[0-9a-f]{64}'$/PAYLOAD_SHA256='${digest%% *}'/" \
    "$ROOT/reality-site.sh" > "$fixture/local/reality-site.sh"

cat > "$fixture/bin/curl" <<'SH'
#!/usr/bin/env bash
set -eu
while [[ $# -gt 2 && $1 != --output ]]; do shift; done
[[ $# == 3 && $1 == --output ]]
[[ $3 =~ ^https://github\.com/hhcmg/reality-site/releases/download/v([0-9.]+)/reality-site-([0-9.]+)\.tar\.gz$ ]]
[[ ${BASH_REMATCH[1]} == "${BASH_REMATCH[2]}" ]]
printf '%s\n' "${2%/*}" > "$fixture/tmp-location"
case ${CURL_MODE:-success} in
    success) cp "$fixture/payload.tar.gz" "$2" ;;
    corrupt) printf '<html>Invalid download</html>\n' > "$2" ;;
    failed) printf 'partial' > "$2"; exit 22 ;;
esac
SH
chmod +x "$fixture/bin/curl"
export PATH="$fixture/bin:$PATH"

verify_cleanup() {
    local location
    IFS= read -r location < "$fixture/tmp-location"
    [[ -n $location && ! -e $location ]] || { printf 'Temporary release directory remains: %s\n' "$location" >&2; exit 1; }
}

printf 'argument with spaces\n--another-arg\n' > "$fixture/expected-args"
bash "$fixture/local/reality-site.sh" 'argument with spaces' --another-arg <<< 'read from stdin'
cmp "$fixture/expected-args" "$fixture/received-args"
[[ $(cat "$fixture/received-stdin") == 'read from stdin' ]]
verify_cleanup

status=0
MANAGER_EXIT=42 bash <(cat "$fixture/local/reality-site.sh") status <<< 'streamed' || status=$?
[[ $status == 42 && $(cat "$fixture/received-args") == status && $(cat "$fixture/received-stdin") == streamed ]]
verify_cleanup

for failure in failed corrupt; do
    rm -f -- "$fixture/received-args" "$fixture/tmp-location"
    if CURL_MODE="$failure" bash "$fixture/local/reality-site.sh" </dev/null 2>"$fixture/error"; then
        printf 'Unexpected success for %s download\n' "$failure" >&2
        exit 1
    fi
    [[ -s "$fixture/error" && ! -e "$fixture/received-args" ]]
    verify_cleanup
done
printf 'PASS standalone release launcher\n'
