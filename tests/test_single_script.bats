#!/usr/bin/env bats
# shellcheck disable=SC2016  # literal source-code assertions intentionally use single quotes

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export SCRIPT="$PROJECT_ROOT/install.sh"
}

@test "local help works without root or network" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Xiao Node Installer"* ]]
  [[ "$output" == *"--reality-target HOST:PORT"* ]]
  [[ "$output" == *"--client CLIENT"* ]]
}

@test "stdin help works without BASH_SOURCE path access" {
  run bash -c 'cat "$1" | bash -s -- --help' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "sourcing the script defines functions without executing main" {
  run bash -c 'source "$1"; declare -F xiao_install xiao_repair xiao_uninstall' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"xiao_install"* ]]
  [[ "$output" == *"xiao_repair"* ]]
  [[ "$output" == *"xiao_uninstall"* ]]
}

@test "all upstream functions plus standalone safety helpers are present" {
  run bash -c '
    source "$1"
    count="$(
      declare -F |
        awk "{print \$3}" |
        grep "^xiao_" |
        LC_ALL=C sort -u |
        wc -l
    )"
    printf "%s\n" "$count"
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" -eq 181 ]
}

@test "managed runtime is self-contained and executable" {
  runtime="$BATS_TEST_TMPDIR/xiao-managed.sh"
  run bash -c '
    source "$1"
    xiao_emit_runtime_script "$2"
    bash -n "$2"
    bash "$2" --help
  ' _ "$SCRIPT" "$runtime"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Xiao Node Installer"* ]]
  run grep -Eq 'source[[:space:]]+.*lib/|PROJECT_DIR=' "$runtime"
  [ "$status" -ne 0 ]
}

@test "managed runtime preserves the complete function inventory" {
  runtime="$BATS_TEST_TMPDIR/xiao-managed.sh"
  run bash -c '
    source "$1"
    xiao_emit_runtime_script "$2"
    source "$2"
    declare -F |
      awk "{print \$3}" |
      grep "^xiao_" |
      LC_ALL=C sort -u |
      wc -l
  ' _ "$SCRIPT" "$runtime"
  [ "$status" -eq 0 ]
  [ "$output" -eq 181 ]
}

@test "Reality target candidates are probed in deterministic order" {
  run bash -c '
    source "$1"
    REALITY_TARGET_CANDIDATES="first.example:443 second.example:443 third.example:443"
    xiao_reality_probe_target() {
      printf "probe:%s:%s:%s\n" "$1" "$2" "$3"
      [[ "$1" == "second.example:443" ]]
    }
    xiao_select_reality_target
    printf "selected:%s:%s\n" "$XIAO_SELECTED_REALITY_TARGET" "$XIAO_SELECTED_REALITY_SNI"
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"probe:first.example:443:first.example:candidate"* ]]
  [[ "$output" == *"probe:second.example:443:second.example:candidate"* ]]
  [[ "$output" != *"probe:third.example:443"* ]]
  [[ "$output" == *"selected:second.example:443:second.example"* ]]
}

@test "Reality automatic candidates require TLS 1.3 and H2" {
  probe_body="$(sed -n '/^xiao_reality_probe_target()/,/^}/p' "$SCRIPT")"
  grep -Fq -- '-tls1_3 -alpn h2' <<<"$probe_body"
  grep -Fq "ALPN protocol: h2" <<<"$probe_body"
  grep -Fq 'REALITY_TARGET_CANDIDATES=' "$SCRIPT"
  [ "$(grep -Fc 'REALITY_TARGET_CANDIDATES="${REALITY_TARGET_CANDIDATES:-www.intel.com:443}"' "$SCRIPT")" -eq 2 ]
  run grep -Fq 'REALITY_DEFAULT_TARGET=' "$SCRIPT"
  [ "$status" -ne 0 ]
  run grep -Fq 'REALITY_DEFAULT_SNI=' "$SCRIPT"
  [ "$status" -ne 0 ]
}

@test "install command does not remove its managed install script" {
  run grep -Fq 'rm -f -- "$app_dir/install.sh"' "$SCRIPT"
  [ "$status" -ne 0 ]
  run grep -Fq 'rm -rf -- "${app_dir:?}/lib"' "$SCRIPT"
  [ "$status" -ne 0 ]
  grep -Fq 'runtime_script="$app_dir/install.sh"' "$SCRIPT"
  grep -Fq 'exec "$runtime_script" "\$@"' "$SCRIPT"
}

@test "core commands dispatch without string evaluation" {
  run bash -c '
    source "$1"
    xiao_install() { printf "install:%s\n" "$*"; }
    xiao_status() { printf "status\n"; }
    xiao_show() { printf "show:%s\n" "$*"; }
    xiao_repair() { printf "repair\n"; }
    xiao_uninstall() { printf "uninstall\n"; }
    xiao_main install --client shadowrocket --no-firewall
    xiao_main status
    xiao_main show --client all
    xiao_main repair
    xiao_main uninstall
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"install:--client shadowrocket --no-firewall"* ]]
  [[ "$output" == *"status"* ]]
  [[ "$output" == *"show:--client all"* ]]
  [[ "$output" == *"repair"* ]]
  [[ "$output" == *"uninstall"* ]]
}

@test "fixed binary versions and checksum verification remain present" {
  grep -Fq 'XRAY_VERSION="${XRAY_VERSION:-v26.3.27}"' "$SCRIPT"
  grep -Fq 'HYSTERIA_VERSION="${HYSTERIA_VERSION:-app/v2.10.0}"' "$SCRIPT"
  grep -Fq 'SING_BOX_ECH_VERSION="${SING_BOX_ECH_VERSION:-1.13.12}"' "$SCRIPT"
  grep -Fq 'xiao_verify_sha256' "$SCRIPT"
  grep -Fq 'SHA-256 校验失败' "$SCRIPT"
  run grep -Fq 'releases/latest' "$SCRIPT"
  [ "$status" -ne 0 ]
}

@test "all client output families remain present" {
  for client in shadowrocket v2rayn v2rayng mihomo sing-box all skip; do
    grep -Fq "$client" "$SCRIPT"
  done

  for output in \
    share-links.txt \
    reality.txt \
    hysteria2-secure.txt \
    hysteria2-compat.txt \
    mihomo-complete.yaml \
    sing-box-complete-modern.json \
    sing-box-complete-legacy.json \
    subscription-recommended-base64.txt \
    subscription-compat-base64.txt; do
    grep -Fq "$output" "$SCRIPT"
  done
}

@test "service isolation and scoped uninstall guards remain present" {
  grep -Fq 'NoNewPrivileges=true' "$SCRIPT"
  grep -Fq 'CapabilityBoundingSet=CAP_NET_BIND_SERVICE' "$SCRIPT"
  grep -Fq 'xiao_validate_uninstall_scope' "$SCRIPT"
  grep -Fq 'xiao_require_existing_state' "$SCRIPT"
  grep -Fq 'xiao_firewall_remove_recorded' "$SCRIPT"
  grep -Fq 'xiao_parse_uninstall_args "$@"' "$SCRIPT"
  grep -Fq 'xiao_uninstall_protocol "$XIAO_PROTOCOL"' "$SCRIPT"
  grep -Fq "xiao_state_set_json '.reality' '{\"enabled\":false}'" "$SCRIPT"
  grep -Fq "xiao_state_set_json '.hysteria2' '{\"enabled\":false}'" "$SCRIPT"
}

@test "port hopping uses a persistent short-lived capability unit" {
  run bash -c '
    source "$1"
    xiao_render_hysteria_hop_unit
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Type=oneshot"* ]]
  [[ "$output" == *"RemainAfterExit=true"* ]]
  [[ "$output" == *"CapabilityBoundingSet=CAP_NET_ADMIN"* ]]
  [[ "$output" == *"ExecStart=/usr/sbin/nft -f"* ]]
  [[ "$output" == *"ExecStop=-/usr/sbin/nft delete table inet"* ]]

  run bash -c '
    source "$1"
    xiao_render_hysteria_unit
    xiao_render_hysteria_fallback_unit
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"CAP_NET_ADMIN"* ]]
}

@test "legacy upstream services remain in conflict detection only" {
  grep -Fq 'kittui-mobile-xray.service' "$SCRIPT"
  grep -Fq 'kittui-mobile-hysteria2.service' "$SCRIPT"
  [ "$(grep -Eic 'kittui|kit[[:space:]]*tui' "$SCRIPT")" -eq 4 ]
}

@test "IPv4 validator rejects leading zeros without octal arithmetic failure" {
  run bash -c '
    source "$1"
    xiao_is_ipv4 "192.168.1.1"
    ! xiao_is_ipv4 "1.2.08.4"
    ! xiao_is_ipv4 "010.0.0.1"
    ! xiao_is_ipv4 "256.0.0.1"
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "service existence check does not false-positive on empty list-unit-files exit 0" {
  run bash -c '
    source "$1"
    systemctl() {
      if [[ "$1" == "list-unit-files" ]]; then
        return 0
      fi
      return 1
    }
    ! xiao_service_exists nonexistent.service
  ' _ "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "UFW check matches exact allow-anywhere rules instead of port substrings" {
  run bash -c '
    export XIAO_ROOT="$2"
    source "$1"
    xiao_require_permission_scope() { :; }
    xiao_state_init
    xiao_firewall_detect() { printf "ufw\n"; }
    allowed_file="$2/ufw-allowed"
    ufw() {
      if [[ "$1" == "status" ]]; then
        printf "[ 1] 8443/tcp                   ALLOW IN    Anywhere\n"
        printf "[ 2] 443/tcp                    DENY IN     Anywhere\n"
        return 0
      fi
      if [[ "$1" == "allow" ]]; then
        printf "%s\n" "$2" >> "$allowed_file"
      fi
    }
    xiao_firewall_apply_port 443 tcp "Xiao Reality" auto
    grep -Fxq "443/tcp" "$allowed_file"
  ' _ "$SCRIPT" "$BATS_TEST_TMPDIR/ufw-root"
  [ "$status" -eq 0 ]
}
