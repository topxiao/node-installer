#!/usr/bin/env bats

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
  [ "$output" -eq 163 ]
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
  ! grep -Eq 'source[[:space:]]+.*lib/|PROJECT_DIR=' "$runtime"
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
  [ "$output" -eq 163 ]
}

@test "install command does not remove its managed install script" {
  ! grep -Fq 'rm -f -- "$app_dir/install.sh"' "$SCRIPT"
  ! grep -Fq 'rm -rf -- "${app_dir:?}/lib"' "$SCRIPT"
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
  ! grep -Fq 'releases/latest' "$SCRIPT"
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
  grep -Fq 'kittui-mobile-xray.service kittui-mobile-hysteria2.service' "$SCRIPT"
  [ "$(grep -Eic 'kittui|kit[[:space:]]*tui' "$SCRIPT")" -eq 3 ]
}
