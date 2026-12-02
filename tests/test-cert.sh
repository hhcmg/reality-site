#!/usr/bin/env bash
# Offline certificate validation and transactional publication tests; no network,
# package install, system service, DNS zone, or system trust store is modified.
set -Eeuo pipefail
umask 077
[[ $EUID == 0 ]] || { printf '%s\n' 'Run this fixture test as root (temporary files only).' >&2; exit 1; }
if [[ -n ${TEST_JQ_BIN:-} ]]; then jq() { "$TEST_JQ_BIN" "$@"; }; fi
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
TEST_ROOT=$(mktemp -d /tmp/reality-site-cert-test.XXXXXXXX)
trap 'rm -rf -- "$TEST_ROOT"' EXIT
export TEST_ROOT
DATA_DIR="$TEST_ROOT/data"
TMP_DIR="$TEST_ROOT/tmp"
mkdir -m 0700 "$DATA_DIR" "$TMP_DIR"
DOMAIN='site.example.test'
CERT_MODE=manual
SERVICE_NAME='reality-site.service'
NGINX_BIN="$TEST_ROOT/nginx"
source "$HERE/../lib/common.sh"
info() { :; }
warn() { printf '%s\n' "$*" >&2; }
die() { warn "$*"; exit 1; }
rs_require_root() { [[ $EUID == 0 ]] || die 'not root'; }
rs_secure_file() {
    [[ -f $1 && ! -L $1 && $(stat -c '%u' -- "$1") == 0 ]] || die 'unsafe file'
    local permission
    permission=$(stat -c '%a' -- "$1")
    (( (8#$permission & 8#022) == 0 )) || die 'writable file'
}
rs_assert_owned_output() {
    rs_secure_file "$1"
    [[ $(head -n 1 -- "$1") == '# Managed by reality-site' ]] || die 'not managed output'
}
source "$HERE/../lib/cert.sh"
passed=0
ok() { passed=$((passed + 1)); printf 'ok %d - %s\n' "$passed" "$*"; }
reject() {
    local name=$1
    shift
    if ( "$@" ) >"$TEST_ROOT/rejected.log" 2>&1; then die "unexpected success: $name"; fi
    ok "$name"
}

openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -subj '/CN=Fixture Root CA' -days 10 -keyout "$TEST_ROOT/root.key" \
    -out "$TEST_ROOT/root.pem" >/dev/null 2>&1
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -subj '/CN=Fixture Intermediate CA' -keyout "$TEST_ROOT/intermediate.key" \
    -out "$TEST_ROOT/intermediate.csr" >/dev/null 2>&1
printf '%s\n' 'basicConstraints=critical,CA:TRUE,pathlen:0' \
    'keyUsage=critical,keyCertSign,cRLSign' >"$TEST_ROOT/ca.ext"
openssl x509 -req -in "$TEST_ROOT/intermediate.csr" -CA "$TEST_ROOT/root.pem" \
    -CAkey "$TEST_ROOT/root.key" -set_serial 2 -days 7 -extfile "$TEST_ROOT/ca.ext" \
    -out "$TEST_ROOT/intermediate.pem" >/dev/null 2>&1
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -subj "/CN=$DOMAIN" -keyout "$TEST_ROOT/site.key" -out "$TEST_ROOT/site.csr" >/dev/null 2>&1
printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature' \
    'extendedKeyUsage=serverAuth' "subjectAltName=DNS:$DOMAIN" >"$TEST_ROOT/leaf.ext"
for version in 1 2; do
    openssl x509 -req -in "$TEST_ROOT/site.csr" -CA "$TEST_ROOT/intermediate.pem" \
        -CAkey "$TEST_ROOT/intermediate.key" -set_serial "$((10 + version))" -days 3 \
        -extfile "$TEST_ROOT/leaf.ext" -out "$TEST_ROOT/leaf$version.pem" >/dev/null 2>&1
    cat "$TEST_ROOT/leaf$version.pem" "$TEST_ROOT/intermediate.pem" >"$TEST_ROOT/chain$version.pem"
done
rs_cert_validate "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key" "$TEST_ROOT/root.pem"
ok 'valid SAN, matching EC key and complete trusted chain'
reject 'wrong private key' rs_cert_validate "$TEST_ROOT/chain1.pem" "$TEST_ROOT/root.key" "$TEST_ROOT/root.pem"
reject 'missing intermediate certificate' rs_cert_validate "$TEST_ROOT/leaf1.pem" "$TEST_ROOT/site.key" "$TEST_ROOT/root.pem"
reject 'private fixture CA rejected by system trust store' rs_cert_validate "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key"
DOMAIN='wrong.example.test'
reject 'wrong domain' rs_cert_validate "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key" "$TEST_ROOT/root.pem"
DOMAIN='site.example.test'
openssl x509 -req -in "$TEST_ROOT/site.csr" -CA "$TEST_ROOT/intermediate.pem" \
    -CAkey "$TEST_ROOT/intermediate.key" -set_serial 20 -days 0 -extfile "$TEST_ROOT/leaf.ext" \
    -out "$TEST_ROOT/expired.pem" >/dev/null 2>&1
cat "$TEST_ROOT/expired.pem" "$TEST_ROOT/intermediate.pem" >"$TEST_ROOT/expired-chain.pem"
reject 'expired certificate' rs_cert_validate "$TEST_ROOT/expired-chain.pem" "$TEST_ROOT/site.key" "$TEST_ROOT/root.pem"
openssl pkey -in "$TEST_ROOT/site.key" -aes-256-cbc -passout pass:fixture \
    -out "$TEST_ROOT/encrypted.key" >/dev/null 2>&1
reject 'encrypted private key does not prompt' rs_cert_validate "$TEST_ROOT/chain1.pem" "$TEST_ROOT/encrypted.key" "$TEST_ROOT/root.pem"

# Substitute the private fixture CA only inside this test process. Production
# rs_cert_publish has no option to bypass the system's public CA trust store.
eval "$(declare -f rs_cert_validate | sed '1s/rs_cert_validate/fixture_validate/')"
rs_cert_validate() { fixture_validate "$1" "$2" "$TEST_ROOT/root.pem"; }
cat >"$NGINX_BIN" <<'NGINX'
#!/usr/bin/env bash
[[ ! -e "$TEST_ROOT/nginx-fail" ]]
NGINX
chmod 0700 "$NGINX_BIN"
systemctl() {
    case "$1" in
        is-active) [[ -f "$TEST_ROOT/service-active" ]] ;;
        reload)
            printf 'reload\n' >>"$TEST_ROOT/reloads"
            if [[ -f "$TEST_ROOT/reload-fail-once" ]]; then
                rm -f "$TEST_ROOT/reload-fail-once"
                return 1
            fi
            ;;
        *) die 'unexpected systemctl invocation in fixture' ;;
    esac
}
rs_cert_import "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key"
first=$(readlink "$DATA_DIR/certs/live")
[[ -f "$DATA_DIR/certs/live/fullchain.pem" && $(stat -c '%a' "$DATA_DIR/certs/live/key.pem") == 600 ]]
ok 'initial import publishes private generation and relative atomic link'
printf '%s\n' '# foreign configuration' >"$DATA_DIR/nginx.conf"
reject 'unmanaged nginx configuration is never validated or reloaded' rs_cert_import "$TEST_ROOT/chain2.pem" "$TEST_ROOT/site.key"
[[ $(readlink "$DATA_DIR/certs/live") == "$first" ]]
printf '%s\n' '# Managed by reality-site' >"$DATA_DIR/nginx.conf"
touch "$TEST_ROOT/service-active"
rs_cert_import "$TEST_ROOT/chain2.pem" "$TEST_ROOT/site.key"
second=$(readlink "$DATA_DIR/certs/live")
[[ "$first" != "$second" && $(wc -l <"$TEST_ROOT/reloads") == 1 ]]
ok 'replacement validates configuration and reloads only the site service'
touch "$TEST_ROOT/nginx-fail"
reject 'configuration failure rolls back' rs_cert_import "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key"
[[ $(readlink "$DATA_DIR/certs/live") == "$second" ]]
rm "$TEST_ROOT/nginx-fail"
touch "$TEST_ROOT/reload-fail-once"
reject 'reload failure rolls back and reloads old certificate' rs_cert_import "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key"
[[ $(readlink "$DATA_DIR/certs/live") == "$second" && $(wc -l <"$TEST_ROOT/reloads") == 3 ]]
ok 'old certificate remains selected after failed reload'
chmod 0666 "$TEST_ROOT/chain1.pem"
reject 'group-writable imported certificate rejected' rs_cert_import "$TEST_ROOT/chain1.pem" "$TEST_ROOT/site.key"
chmod 0600 "$TEST_ROOT/chain1.pem"

CERT_MODE=cloudflare
rs_cert_paths
mkdir -m 0700 "$ACME_HOME" "$ACME_HOME/dnsapi" "$ACME_HOME/${DOMAIN}_ecc"
touch "$ACME_HOME/acme.sh" "$ACME_HOME/dnsapi/dns_realitysite.sh"
printf '%s\n%s\n' 'fixture_token_012345678901234567890123456789' '0123456789abcdef0123456789abcdef' >"$ACME_HOME/cloudflare.credentials"
chmod 0700 "$ACME_HOME/acme.sh" "$ACME_HOME/dnsapi/dns_realitysite.sh"
cp "$TEST_ROOT/chain1.pem" "$ACME_HOME/${DOMAIN}_ecc/fullchain.cer"
cp "$TEST_ROOT/site.key" "$ACME_HOME/${DOMAIN}_ecc/${DOMAIN}.key"
rs_cert_run_acme() { return 2; }
rs_cert_renew
cmp "$DATA_DIR/certs/live/fullchain.pem" "$TEST_ROOT/chain1.pem"
ok 'renewal skip republishes ACME certificate after previous apply failure'
before=$(readlink "$DATA_DIR/certs/live")
rs_cert_renew
[[ $(readlink "$DATA_DIR/certs/live") == "$before" ]]
ok 'unchanged renewed certificate does not accumulate generations or reload'
rs_cert_run_acme() { return 1; }
reject 'ACME renewal failure preserves selected certificate' rs_cert_renew
[[ $(readlink "$DATA_DIR/certs/live") == "$before" ]]

CERT_MODE=panel
panel_dir="$TEST_ROOT/panel certs"
panel_db="$TEST_ROOT/x-ui.db"
mkdir -m 0700 "$panel_dir"
ln -s ../chain2.pem "$panel_dir/live.pem"
ln -s ../site.key "$panel_dir/live.key"
python3 - "$panel_db" "$panel_dir" <<'PY'
import sqlite3
import sys
with sqlite3.connect(sys.argv[1]) as db:
    db.execute("CREATE TABLE settings (id INTEGER PRIMARY KEY, key TEXT, value TEXT)")
    db.executemany("INSERT INTO settings (key, value) VALUES (?, ?)", [
        ("webCertFile", sys.argv[2] + "/live.pem"),
        ("webKeyFile", sys.argv[2] + "/live.key"),
        ("unrelated", "/does/not/exist")
    ])
PY
db_hash=$(sha256sum "$panel_db")
rs_panel_cert_detect "$panel_db"
[[ $PANEL_CHAIN == "$panel_dir/live.pem" && $PANEL_KEY == "$panel_dir/live.key" ]]
[[ $(sha256sum "$panel_db") == "$db_hash" ]]
ok 'read-only panel detection selects configured TLS paths and preserves symlink names'
ln -sfn "$DATA_DIR/certs/live/fullchain.pem" "$PANEL_CHAIN"
reject 'panel linked to site-managed certificate cannot become its own renewal source' rs_panel_cert_detect "$panel_db"
ln -sfn "$ACME_HOME/${DOMAIN}_ecc/fullchain.cer" "$PANEL_CHAIN"
reject 'legacy site ACME material cannot become its own renewal source' rs_cert_renew
ln -sfn ../chain2.pem "$PANEL_CHAIN"
rs_cert_setup
cmp "$DATA_DIR/certs/live/fullchain.pem" "$TEST_ROOT/chain2.pem"
panel_first=$(readlink "$DATA_DIR/certs/live")
count_generations() { find "$CERT_DIR" -maxdepth 1 -type d -name 'generation.*' | wc -l; }
generations=$(count_generations)
reloads=$(wc -l <"$TEST_ROOT/reloads")
rs_cert_renew
[[ $(count_generations) == "$generations" && $(wc -l <"$TEST_ROOT/reloads") == "$reloads" ]]
ok 'unchanged panel source does not accumulate certificate generations or reload'
ln -sfn ../expired-chain.pem "$PANEL_CHAIN"
reject 'expired panel source fails discovery' rs_panel_cert_detect "$panel_db"
reject 'expired panel source preserves deployed certificate' rs_cert_renew
ln -sfn ../chain1.pem "$PANEL_CHAIN"
ln -sfn ../root.key "$PANEL_KEY"
reject 'mismatched panel key preserves deployed certificate' rs_cert_renew
ln -sfn ../site.key "$PANEL_KEY"
chmod 0777 "$panel_dir"
reject 'writable directory containing panel symlink rejected' rs_cert_renew
chmod 0700 "$panel_dir"
touch "$TEST_ROOT/reload-fail-once"
reject 'panel refresh rolls back on reload error' rs_cert_renew
[[ $(readlink "$DATA_DIR/certs/live") == "$panel_first" && $(count_generations) == "$generations" ]]
rs_cert_renew
cmp "$DATA_DIR/certs/live/fullchain.pem" "$TEST_ROOT/chain1.pem"
ok 'next panel refresh retries failed rotation without issuing a certificate'
ln -sfn ../chain2.pem "$PANEL_CHAIN"
reloads=$(wc -l <"$TEST_ROOT/reloads")
if (
    eval "$(declare -f rs_cert_switch_link | sed '1s/rs_cert_switch_link/fixture_switch_link/')"
    rs_cert_switch_link() { fixture_switch_link "$@" || exit 1; exit 72; }
    rs_cert_renew
); then die 'expected interruption after certificate link swap'; fi
cmp "$DATA_DIR/certs/live/fullchain.pem" "$TEST_ROOT/chain2.pem"
generations=$(count_generations)
[[ -f "$CERT_DIR/.reload-pending" && $(wc -l <"$TEST_ROOT/reloads") == "$reloads" ]]
touch "$TEST_ROOT/reload-fail-once"
reject 'interrupted update retains its reload marker after a failed recovery' rs_cert_renew
[[ -f "$CERT_DIR/.reload-pending" && $(count_generations) == "$generations" ]]
rs_cert_renew
rs_cert_renew
[[ ! -e "$CERT_DIR/.reload-pending" && $(count_generations) == "$generations" ]]
[[ $(wc -l <"$TEST_ROOT/reloads") == "$((reloads + 2))" ]]
ok 'identical panel certificate reloads after interruption and subsequent sync skips reload'
rm "$TEST_ROOT/service-active"
ln -sfn ../chain1.pem "$PANEL_CHAIN"
reloads=$(wc -l <"$TEST_ROOT/reloads")
rs_cert_renew
[[ -f "$CERT_DIR/.reload-pending" && $(wc -l <"$TEST_ROOT/reloads") == "$reloads" ]]
touch "$TEST_ROOT/service-active"
rs_cert_renew
[[ ! -e "$CERT_DIR/.reload-pending" && $(wc -l <"$TEST_ROOT/reloads") == "$((reloads + 1))" ]]
ok 'pending reload is retained while service is inactive and completed when active'
openssl x509 -req -in "$TEST_ROOT/site.csr" -CA "$TEST_ROOT/intermediate.pem" \
    -CAkey "$TEST_ROOT/intermediate.key" -set_serial 29 -days 3 -out "$TEST_ROOT/cn-leaf.pem" >/dev/null 2>&1
cat "$TEST_ROOT/cn-leaf.pem" "$TEST_ROOT/intermediate.pem" >"$TEST_ROOT/cn-chain.pem"
ln -sfn ../cn-chain.pem "$PANEL_CHAIN"
reject 'panel certificate with matching CN but no DNS SAN rejected during discovery' rs_panel_cert_detect "$panel_db"
reject 'panel refresh rejects matching CN without DNS SAN' rs_cert_renew
printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'extendedKeyUsage=serverAuth' \
    'subjectAltName=DNS:*.wild.example.test,DNS:other.example.test' >"$TEST_ROOT/panel.ext"
openssl x509 -req -in "$TEST_ROOT/site.csr" -CA "$TEST_ROOT/intermediate.pem" \
    -CAkey "$TEST_ROOT/intermediate.key" -set_serial 30 -days 3 -extfile "$TEST_ROOT/panel.ext" \
    -out "$TEST_ROOT/panel-leaf.pem" >/dev/null 2>&1
cat "$TEST_ROOT/panel-leaf.pem" "$TEST_ROOT/intermediate.pem" >"$TEST_ROOT/panel-chain.pem"
ln -sfn ../panel-chain.pem "$PANEL_CHAIN"
for DOMAIN in a.wild.example.test other.example.test; do rs_panel_cert_detect "$panel_db"; done
for DOMAIN in wild.example.test deep.a.wild.example.test site.example.test; do
    reject 'wildcard depth, apex and CN outside SAN rejected' rs_panel_cert_detect "$panel_db"
done
DOMAIN=a.wild.example.test
rs_cert_prepare_domain "$TMP_DIR/domain.crt" "$TMP_DIR/domain.key"
cmp "$TMP_DIR/domain.crt" "$TEST_ROOT/panel-chain.pem"
DOMAIN=uncovered.example.test
reject 'uncovered domain rejected before publishing panel certificate' rs_cert_prepare_domain "$TMP_DIR/domain.crt" "$TMP_DIR/domain.key"
DOMAIN=site.example.test
reject 'missing panel database never created' rs_panel_cert_detect "$TEST_ROOT/missing.db"
[[ ! -e "$TEST_ROOT/missing.db" ]]
ok 'panel SAN domain switches reuse source without issuance'
(
    STATE_FILE="$DATA_DIR/state.json" VERSION=fixture PORT=8443 ACME_EMAIL=''
    printf '%s\n' reality-site-v1 >"$DATA_DIR/.managed-by"
    rs_write_state ready
    PANEL_CHAIN='' PANEL_KEY='' CERT_MODE=''
    rs_load_state
    [[ $PANEL_CHAIN == "$panel_dir/live.pem" && $PANEL_KEY == "$panel_dir/live.key" && $CERT_MODE == panel ]]
    CERT_MODE=manual
    rs_write_state ready
    jq -e 'has("panel_chain") == false and has("panel_key") == false' "$STATE_FILE" >/dev/null
)
ok 'panel source paths survive reload and are removed when changing mode'
CERT_MODE=cloudflare

rs_cert_render_dns_hook "$TEST_ROOT/dns_realitysite.sh"
sh -n "$TEST_ROOT/dns_realitysite.sh"
grep -Fq "$ACME_HOME/cloudflare.credentials" "$TEST_ROOT/dns_realitysite.sh"
! grep -Eq 'Authorization: Bearer.*--|/root/\.acme.sh|dns_realityself_' "$TEST_ROOT/dns_realitysite.sh"
ok 'DNS hook syntax and private credential path'
source "$TEST_ROOT/dns_realitysite.sh"
printf '%s\n%s\n' 'fixture_token_012345678901234567890123456789' '0123456789abcdef0123456789abcdef' >"$ACME_HOME/cloudflare.credentials"
_rs_cf_load_credentials
ok 'DNS hook loads root-only credential file without sourcing shell code'
chmod 0644 "$ACME_HOME/cloudflare.credentials"
reject 'DNS hook refuses non-private credential file' _rs_cf_load_credentials
chmod 0600 "$ACME_HOME/cloudflare.credentials"
printf 'unexpected third line\n' >>"$ACME_HOME/cloudflare.credentials"
reject 'DNS hook refuses malformed credential file' _rs_cf_load_credentials
printf '%s\n%s\n%s' 'fixture_token_012345678901234567890123456789' '0123456789abcdef0123456789abcdef' 'unterminated third line' >"$ACME_HOME/cloudflare.credentials"
reject 'DNS hook refuses unterminated third credential line' _rs_cf_load_credentials
printf '%d certificate tests passed.\n' "$passed"
