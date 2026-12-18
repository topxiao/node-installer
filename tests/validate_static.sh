#!/usr/bin/env bash
# shellcheck disable=SC2016  # literal source-code assertions intentionally use single quotes
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/install.sh"
EXPECTED_FUNCTIONS="$ROOT/tests/expected-upstream-functions.txt"

bash -n "$SCRIPT"

if command -v shellcheck >/dev/null 2>&1; then
  shellcheck "$SCRIPT" "$ROOT"/tests/*.sh "$ROOT"/tests/*.bats
else
  printf 'shellcheck not found; skipped ShellCheck.\n' >&2
fi

actual_functions="$(
  sed -nE 's/^(xiao_[A-Za-z0-9_]+)\(\).*/\1/p' "$SCRIPT" |
    grep -vE '^xiao_(acquire_lock|bbr_available|cleanup_failed_install|emit_runtime_script|enable_bbr|require_existing_state|require_repairable_state|require_sysctl_scope|restore_bbr|state_write_atomic|sysctl_set|validate_bbr|write_unit_file)$' |
    LC_ALL=C sort -u
)"
expected_functions="$(LC_ALL=C sort -u "$EXPECTED_FUNCTIONS")"
if [[ "$actual_functions" != "$expected_functions" ]]; then
  printf 'Upstream function inventory mismatch.\n' >&2
  diff -u \
    <(printf '%s\n' "$expected_functions") \
    <(printf '%s\n' "$actual_functions") || true
  exit 1
fi

for marker in \
  constants log os state ports conflicts users permissions download firewall \
  service xray hysteria2 validate output client_output main; do
  grep -Fq "# --- upstream: lib/$marker.sh ---" "$SCRIPT" ||
    {
      printf 'Missing upstream section marker: %s\n' "$marker" >&2
      exit 1
    }
done

if grep -Eq 'source[[:space:]]+.*lib/|PROJECT_DIR=' "$SCRIPT"; then
  printf 'Repository-side module dependency found.\n' >&2
  exit 1
fi

if grep -Eq '(^|[^A-Za-z0-9_])(KML_|kml_)' "$SCRIPT"; then
  printf 'Legacy shell identifier prefix found.\n' >&2
  exit 1
fi

legacy_brand_lines="$(grep -Eic 'kittui|kit[[:space:]]*tui' "$SCRIPT" || true)"
if [[ "$legacy_brand_lines" -ne 4 ]]; then
  printf 'Unexpected runtime legacy-brand reference count: %s\n' "$legacy_brand_lines" >&2
  exit 1
fi
grep -Fq '# Integrated from kittui-mobile-v0.2.0-beta.3.tar.gz.' "$SCRIPT"
grep -Fq '/opt/kittui /opt/kittui-mobile' "$SCRIPT"
grep -Fq 'kittui-mobile-xray.service' "$SCRIPT"
grep -Fq 'kittui-mobile-hysteria2.service' "$SCRIPT"

if grep -Fq 'releases/latest' "$SCRIPT"; then
  printf 'Mutable latest download URL is forbidden.\n' >&2
  exit 1
fi

for forbidden in \
  '(^|[[:space:]])eval([[:space:]]|$)' \
  'chmod[[:space:]]+777' \
  'iptables[[:space:]]+-F' \
  'ip6tables[[:space:]]+-F' \
  'PermitRootLogin' \
  'PasswordAuthentication' \
  'curl[[:space:]].*(-k|--insecure)' \
  'ufw[[:space:]]+(reset|enable)' \
  'sysctl[[:space:]]+-w' \
  'authorized_keys'; do
  if grep -Eq "$forbidden" "$SCRIPT"; then
    printf 'Forbidden operation found: %s\n' "$forbidden" >&2
    exit 1
  fi
done

grep -Fq 'XRAY_VERSION="${XRAY_VERSION:-v26.3.27}"' "$SCRIPT"
grep -Fq 'XRAY_AMD64_SHA256=' "$SCRIPT"
grep -Fq 'XRAY_ARM64_SHA256=' "$SCRIPT"
grep -Fq 'HYSTERIA_VERSION="${HYSTERIA_VERSION:-app/v2.10.0}"' "$SCRIPT"
grep -Fq 'HYSTERIA_AMD64_SHA256=' "$SCRIPT"
grep -Fq 'HYSTERIA_ARM64_SHA256=' "$SCRIPT"
grep -Fq 'SING_BOX_ECH_VERSION="${SING_BOX_ECH_VERSION:-1.13.12}"' "$SCRIPT"
grep -Fq 'REALITY_TARGET_CANDIDATES="${REALITY_TARGET_CANDIDATES:-www.intel.com:443}"' "$SCRIPT"
grep -Fq 'HYSTERIA_DEFAULT_MASQUERADE_URL="https://www.bing.com/"' "$SCRIPT"
grep -Fq 'xiao_verify_sha256' "$SCRIPT"
grep -Fq 'binary_sha256' "$SCRIPT"

top_constants="$(sed -n '/^# --- upstream: lib\/constants.sh ---/,/^# --- upstream: lib\/log.sh ---/p' "$SCRIPT" | grep -E '^[A-Z0-9_]+=')"
embedded_constants="$(sed -n "/^    cat <<'XIAO_RUNTIME_HEADER'/,/^XIAO_RUNTIME_HEADER$/p" "$SCRIPT" | grep -E '^[A-Z0-9_]+=')"
if [[ "$top_constants" != "$embedded_constants" ]]; then
  printf 'Top-level constants and embedded runtime constants have drifted.\n' >&2
  diff -u <(printf '%s\n' "$top_constants") <(printf '%s\n' "$embedded_constants") || true
  exit 1
fi
grep -Fq 'XIAO_NAME="Xiao Node Installer"' "$SCRIPT"
grep -Fq 'XIAO_VERSION="${XIAO_VERSION:-0.3.1}"' "$SCRIPT"
grep -Fq 'XIAO_ROOT="${XIAO_ROOT:-/opt/xiao}"' "$SCRIPT"
grep -Fq 'XIAO_COMMAND="/usr/local/bin/xiao"' "$SCRIPT"
grep -Fq 'XIAO_XRAY_SERVICE="xiao-xray.service"' "$SCRIPT"
grep -Fq 'XIAO_HYSTERIA_SERVICE="xiao-hysteria2.service"' "$SCRIPT"
grep -Fq 'XIAO_HYSTERIA_FALLBACK_SERVICE="xiao-hysteria2-fallback.service"' "$SCRIPT"
grep -Fq 'XIAO_HYSTERIA_HOP_SERVICE="xiao-hysteria2-hop.service"' "$SCRIPT"
grep -Fq 'ExecStart=/usr/sbin/nft -f $XIAO_HYSTERIA_HOP_CONFIG' "$SCRIPT"
grep -Fq 'XIAO_XRAY_USER="xiao-xray"' "$SCRIPT"
grep -Fq 'XIAO_HYSTERIA_USER="xiao-hysteria"' "$SCRIPT"
grep -Fq 'HYSTERIA_DEFAULT_SNI="xiao.local"' "$SCRIPT"
grep -Fq -- '--force-replace 也不会接管' "$SCRIPT"
grep -Fq '/opt/xiao/app/install.sh' <(
  sed 's#"$XIAO_ROOT/app"#/opt/xiao/app#' "$SCRIPT"
) || grep -Fq 'runtime_script="$app_dir/install.sh"' "$SCRIPT"
if grep -Fq 'rm -f -- "$app_dir/install.sh"' "$SCRIPT"; then
  printf 'Managed install script would remove itself.\n' >&2
  exit 1
fi

status_body="$(sed -n '/^xiao_status()/,/^}/p' "$SCRIPT")"
grep -Fq 'xiao_require_existing_state' <<<"$status_body"
if grep -Fq 'xiao_state_init' <<<"$status_body"; then
  printf 'Status must not create or mutate project state.\n' >&2
  exit 1
fi

repair_body="$(sed -n '/^xiao_repair()/,/^}/p' "$SCRIPT")"
for repair_requirement in \
  'xiao_require_repairable_state' \
  'xiao_configure_xray "" ""' \
  'xiao_configure_hysteria2' \
  'xiao_configure_hysteria2_fallback' \
  'xiao_firewall_apply_port' \
  'xiao_install_command'; do
  grep -Fq "$repair_requirement" <<<"$repair_body" ||
    {
      printf 'Repair recovery step missing: %s\n' "$repair_requirement" >&2
      exit 1
    }
done

bash "$SCRIPT" --help >/dev/null
bash -s -- --help < "$SCRIPT" >/dev/null

printf 'Static validation passed.\n'
