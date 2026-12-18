#!/usr/bin/env bats
# shellcheck disable=SC2034  # setup variables are consumed indirectly by sourced functions

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export SCRIPT="$PROJECT_ROOT/install.sh"
  export XIAO_ROOT="$BATS_TEST_TMPDIR/root"

  # shellcheck source=/dev/null
  source "$SCRIPT"

  XIAO_BIN_DIR="$XIAO_ROOT/bin"
  XIAO_CONFIG_DIR="$XIAO_ROOT/config"
  XIAO_XRAY_CONFIG_DIR="$XIAO_CONFIG_DIR/xray"
  XIAO_HYSTERIA_CONFIG_DIR="$XIAO_CONFIG_DIR/hysteria2"
  XIAO_CERT_DIR="$XIAO_ROOT/certs"
  XIAO_ACME_DIR="$XIAO_ROOT/acme"
  XIAO_OUTPUT_DIR="$XIAO_ROOT/output"
  XIAO_LOG_DIR="$XIAO_ROOT/logs"
  XIAO_XRAY_LOG_DIR="$XIAO_LOG_DIR/xray"
  XIAO_HYSTERIA_LOG_DIR="$XIAO_LOG_DIR/hysteria2"
  XIAO_BACKUP_DIR="$XIAO_ROOT/backup"
  XIAO_STATE_FILE="$XIAO_ROOT/state.json"
  XIAO_COMMAND="$BATS_TEST_TMPDIR/xiao"

  # Unit tests use an isolated root instead of the production paths.
  # shellcheck disable=SC2317,SC2329
  xiao_require_root() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_require_standard_project_paths() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_require_permission_scope() { :; }
}

mock_install_prerequisites() {
  # shellcheck disable=SC2317,SC2329
  xiao_parse_install_args() {
    XIAO_FORCE_REPLACE="false"
    XIAO_FIREWALL_MODE="none"
    XIAO_SERVER_HOST=""
    XIAO_REALITY_TARGET=""
    XIAO_REALITY_SNI=""
    XIAO_CLIENT=""
  }
  # shellcheck disable=SC2317,SC2329
  xiao_require_supported_os() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_abort_on_conflicts_without_force() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_install_dependencies() { :; }
}

@test "force replace refuses an orphan Xiao root before installing dependencies" {
  mkdir -p "$XIAO_ROOT"
  # shellcheck disable=SC2317,SC2329
  xiao_parse_install_args() {
    XIAO_FORCE_REPLACE="true"
    XIAO_FIREWALL_MODE="none"
    XIAO_SERVER_HOST=""
    XIAO_REALITY_TARGET=""
    XIAO_REALITY_SNI=""
    XIAO_CLIENT=""
  }
  # shellcheck disable=SC2317,SC2329
  xiao_install_dependencies() {
    printf 'dependencies\n' > "$BATS_TEST_TMPDIR/dependencies-called"
  }

  run xiao_install --force-replace

  [ "$status" -ne 0 ]
  [[ "$output" == *"--force-replace 也不会接管"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/dependencies-called" ]
}

@test "status refuses missing state without creating project files" {
  run xiao_status

  [ "$status" -ne 0 ]
  [[ "$output" == *"不会自动创建空状态"* ]]
  [ ! -e "$XIAO_ROOT" ]
}

@test "repair refuses missing state before changing the installation" {
  run xiao_repair

  [ "$status" -ne 0 ]
  [[ "$output" == *"不会自动创建空状态"* ]]
  [ ! -e "$XIAO_ROOT" ]
}

@test "repairable state validation rejects missing private identity" {
  mkdir -p "$XIAO_ROOT"
  jq -n --arg root "$XIAO_ROOT" '{
    root:$root,
    server_host:"example.com",
    reality:{uuid:"uuid",port:443,sni:"example.com",target:"example.com:443"},
    hysteria2:{password:"password",port:443}
  }' > "$XIAO_STATE_FILE"

  run xiao_require_repairable_state

  [ "$status" -ne 0 ]
  [[ "$output" == *"为避免意外轮换凭据"* ]]
}

@test "v0.1 state migrates atomically without rotating credentials" {
  mkdir -p "$XIAO_ROOT"
  jq -n --arg root "$XIAO_ROOT" '{
    version:"0.1.0",
    root:$root,
    firewall:{mode:"none",created_rules:[]},
    reality:{uuid:"keep-reality-uuid"},
    hysteria2:{password:"keep-hysteria-password"}
  }' > "$XIAO_STATE_FILE"

  xiao_state_migrate

  [ "$(jq -r '.version' "$XIAO_STATE_FILE")" = "$XIAO_VERSION" ]
  [ "$(jq -r '.reality.uuid' "$XIAO_STATE_FILE")" = "keep-reality-uuid" ]
  [ "$(jq -r '.hysteria2.password' "$XIAO_STATE_FILE")" = "keep-hysteria-password" ]
  [ "$(jq -r '.reality.enabled' "$XIAO_STATE_FILE")" = "true" ]
  [ "$(jq -r '.hysteria2.enabled' "$XIAO_STATE_FILE")" = "true" ]
  [ "$(jq -r '.hysteria2.cert_mode' "$XIAO_STATE_FILE")" = "self-signed" ]
  [ "$(jq -r '.hysteria2.fallback.enabled' "$XIAO_STATE_FILE")" = "false" ]
  [ "$(jq -r '.firewall.hop.owned' "$XIAO_STATE_FILE")" = "false" ]
  [ "$(jq -r '.network.bbr.owned' "$XIAO_STATE_FILE")" = "false" ]
}

@test "matching installed binary hashes are reused without downloading" {
  local xray_sha hysteria_sha
  mkdir -p "$XIAO_BIN_DIR"
  printf '#!/usr/bin/env bash\nprintf "verified xray\\n"\n' > "$XIAO_BIN_DIR/xray"
  printf '#!/usr/bin/env bash\nprintf "verified hysteria\\n"\n' > "$XIAO_BIN_DIR/hysteria"
  chmod +x "$XIAO_BIN_DIR/xray" "$XIAO_BIN_DIR/hysteria"
  xray_sha="$(xiao_sha256 "$XIAO_BIN_DIR/xray")"
  hysteria_sha="$(xiao_sha256 "$XIAO_BIN_DIR/hysteria")"
  jq -n \
    --arg root "$XIAO_ROOT" \
    --arg xray_version "$XRAY_VERSION" \
    --arg hysteria_version "$HYSTERIA_VERSION" \
    --arg xray_sha "$xray_sha" \
    --arg hysteria_sha "$hysteria_sha" \
    '{
      root:$root,
      binaries:{
        xray:{version:$xray_version,binary_sha256:$xray_sha},
        hysteria2:{version:$hysteria_version,binary_sha256:$hysteria_sha}
      }
    }' > "$XIAO_STATE_FILE"
  # shellcheck disable=SC2317,SC2329
  xiao_set_owner_mode() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_download() {
    printf 'unexpected download\n' > "$BATS_TEST_TMPDIR/download-called"
    return 1
  }

  run xiao_install_xray_binary
  [ "$status" -eq 0 ]
  run xiao_install_hysteria_binary
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/download-called" ]
}

@test "fresh install failure invokes scoped cleanup" {
  mock_install_prerequisites
  # shellcheck disable=SC2317,SC2329
  xiao_state_init() { return 42; }
  # shellcheck disable=SC2317,SC2329
  xiao_cleanup_failed_install() {
    printf 'cleanup\n' > "$BATS_TEST_TMPDIR/cleanup-called"
  }

  run xiao_install

  [ "$status" -ne 0 ]
  [ -s "$BATS_TEST_TMPDIR/cleanup-called" ]
  [[ "$output" == *"安装失败"* ]]
}

@test "failed reinstall preserves an existing installation" {
  mock_install_prerequisites
  mkdir -p "$XIAO_ROOT"
  jq -n --arg root "$XIAO_ROOT" '{root:$root}' > "$XIAO_STATE_FILE"
  # shellcheck disable=SC2317,SC2329
  xiao_create_reconfigure_snapshot() {
    printf '%s\n' "$BATS_TEST_TMPDIR/snapshot"
  }
  # shellcheck disable=SC2317,SC2329
  xiao_restore_reconfigure_snapshot() {
    [[ "$1" == "$BATS_TEST_TMPDIR/snapshot" ]]
    printf 'restore\n' > "$BATS_TEST_TMPDIR/restore-called"
  }
  # shellcheck disable=SC2317,SC2329
  xiao_state_init() { return 42; }
  # shellcheck disable=SC2317,SC2329
  xiao_cleanup_failed_install() {
    printf 'cleanup\n' > "$BATS_TEST_TMPDIR/cleanup-called"
  }

  run xiao_install

  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/cleanup-called" ]
  [ -s "$BATS_TEST_TMPDIR/restore-called" ]
  [ -s "$XIAO_STATE_FILE" ]
  [[ "$output" == *"已恢复安装前"* ]]
}

@test "backup restore rejects unsafe paths and failed cleanup preserves backups" {
  mkdir -p "$XIAO_BACKUP_DIR" "$XIAO_BIN_DIR"
  printf 'important-backup\n' > "$XIAO_BACKUP_DIR/fake-backup"
  jq -n --arg root "$XIAO_ROOT" --arg backup "$XIAO_BACKUP_DIR/fake-backup" '{
    root:$root,
    force_replace:true,
    firewall:{created_rules:[],hop:{owned:false}},
    network:{bbr:{owned:false}},
    users:{created:[]},
    backups:[{source:"/",backup:$backup,created_at:"20260101-000000"}]
  }' > "$XIAO_STATE_FILE"

  run xiao_restore_backups
  [ "$status" -ne 0 ]

  # shellcheck disable=SC2317,SC2329
  systemctl() { return 0; }
  run xiao_cleanup_failed_install
  [ "$status" -eq 0 ]
  [ -s "$XIAO_BACKUP_DIR/fake-backup" ]
  [ ! -e "$XIAO_BIN_DIR" ]
}
