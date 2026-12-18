#!/usr/bin/env bats

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export XIAO_TEST_TMPDIR="${BATS_TEST_TMPDIR:-}"
  export XIAO_TEST_TMPDIR_CREATED=false
  if [[ -z "$XIAO_TEST_TMPDIR" ]]; then
    XIAO_TEST_TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/xiao-bats.XXXXXX")"
    export XIAO_TEST_TMPDIR
    XIAO_TEST_TMPDIR_CREATED=true
  fi
  export XIAO_ROOT="$XIAO_TEST_TMPDIR/root"
  export XIAO_QR_CALL_LOG="$XIAO_TEST_TMPDIR/qr-call.log"
  export PATH="$XIAO_TEST_TMPDIR/bin:$PATH"
  mkdir -p "$XIAO_TEST_TMPDIR/bin"

  cat > "$XIAO_TEST_TMPDIR/bin/qrencode" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-o" ]]; then
  printf '%s\n' 'fake png' > "$2"
  exit 0
fi
if [[ "$1" == "-t" && "$2" == "ANSIUTF8" ]]; then
  printf '%s %s\n' "$1" "$2" > "$XIAO_QR_CALL_LOG"
  [[ "${XIAO_QR_FAIL:-false}" != "true" ]]
fi
EOF
  chmod +x "$XIAO_TEST_TMPDIR/bin/qrencode"

  # shellcheck source=/dev/null
  source "$PROJECT_ROOT/install.sh"
  # shellcheck disable=SC2317,SC2329
  xiao_require_permission_scope() { :; }
  # shellcheck disable=SC2317,SC2329
  chown() { :; }

  export XIAO_TEST_MODE_ASSERTIONS=true
  case "$(uname -s)" in
    MINGW*|MSYS*)
      export XIAO_TEST_MODE_ASSERTIONS=false
      # GNU install fails when MSYS cannot represent modes such as 0751.
      # Keep functional tests portable; real mode assertions remain enabled on Linux.
      # shellcheck disable=SC2317,SC2329
      install() {
        local directories=false
        while (( $# > 0 )); do
          case "$1" in
            -d)
              directories=true
              shift
              ;;
            -m|-o|-g)
              shift 2
              ;;
            --)
              shift
              break
              ;;
            -*)
              shift
              ;;
            *)
              break
              ;;
          esac
        done
        if [[ "$directories" == "true" ]]; then
          mkdir -p -- "$@"
        else
          [[ "$#" -eq 2 ]] || return 2
          cp -f -- "$1" "$2"
        fi
      }
      ;;
  esac
}

teardown() {
  if [[ "${XIAO_TEST_TMPDIR_CREATED:-false}" == "true" && -n "${XIAO_TEST_TMPDIR:-}" && -d "$XIAO_TEST_TMPDIR" ]]; then
    rm -rf -- "$XIAO_TEST_TMPDIR"
  fi
}

seed_client_state() {
  local fingerprint
  fingerprint="$(printf 'AA:%.0s' {1..31})AA"
  xiao_state_init
  xiao_state_set_string '.server_host' "example.com"
  xiao_state_set_bool '.reality.enabled' true
  xiao_state_set_bool '.hysteria2.enabled' true
  xiao_state_set_string '.reality.uuid' "11111111-1111-4111-8111-111111111111"
  xiao_state_set_string '.reality.private_key' "fakePrivateKey_-"
  xiao_state_set_string '.reality.public_key' "fakePublicKey_-"
  xiao_state_set_string '.reality.short_id' "abcd1234abcd5678"
  xiao_state_set_number '.reality.port' "443"
  xiao_state_set_string '.reality.sni' "www.intel.com"
  xiao_state_set_string '.reality.target' "www.intel.com:443"
  xiao_state_set_string '.reality.fingerprint' "chrome"
  xiao_state_set_string '.hysteria2.password' "fake-password"
  xiao_state_set_number '.hysteria2.port' "443"
  xiao_state_set_string '.hysteria2.sni' "xiao.local"
  xiao_state_set_string '.hysteria2.cert_fingerprint_sha256' "$fingerprint"
  xiao_state_set_string '.hysteria2.spki_sha256_base64' "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
}

prepare_client_outputs() {
  seed_client_state
  xiao_generate_outputs
}

file_mode_client() {
  local file="$1" mode
  if mode="$(stat -c '%a' "$file" 2>/dev/null)"; then
    printf '%s\n' "$mode"
  else
    stat -f '%Lp' "$file"
  fi
}

@test "client aliases normalize to seven canonical values" {
  [ "$(xiao_output_normalize_client shadowrocket)" = "shadowrocket" ]
  [ "$(xiao_output_normalize_client shadowrocket-ios)" = "shadowrocket" ]
  [ "$(xiao_output_normalize_client sr)" = "shadowrocket" ]
  [ "$(xiao_output_normalize_client v2rayN)" = "v2rayn" ]
  [ "$(xiao_output_normalize_client v2rayNG)" = "v2rayng" ]
  [ "$(xiao_output_normalize_client clash-meta)" = "mihomo" ]
  [ "$(xiao_output_normalize_client clashmeta)" = "mihomo" ]
  [ "$(xiao_output_normalize_client singbox)" = "sing-box" ]
  [ "$(xiao_output_normalize_client sing-box)" = "sing-box" ]
  [ "$(xiao_output_normalize_client all)" = "all" ]
  [ "$(xiao_output_normalize_client skip)" = "skip" ]
}

@test "unknown empty and malicious client values fail safely" {
  local value
  for value in "" unknown "bad value" "../all" "all;id" "\$(id)" $'all\nskip'; do
    run xiao_output_normalize_client "$value"
    [ "$status" -ne 0 ]
    [[ "$output" == *"支持值"* ]]
  done
}

@test "install parser accepts both client argument forms" {
  xiao_parse_install_args --client shadowrocket
  [ "$XIAO_CLIENT" = "shadowrocket" ]
  xiao_parse_install_args --client=v2rayN
  [ "$XIAO_CLIENT" = "v2rayn" ]
}

@test "protocol parser defaults to all and accepts install and uninstall selectors" {
  xiao_parse_install_args
  [ "$XIAO_PROTOCOL" = "all" ]
  xiao_parse_install_args --protocol reality
  [ "$XIAO_PROTOCOL" = "reality" ]
  xiao_parse_install_args --protocol=hy2
  [ "$XIAO_PROTOCOL" = "hysteria2" ]
  xiao_parse_uninstall_args --protocol hysteria2
  [ "$XIAO_PROTOCOL" = "hysteria2" ]
}

@test "protocol parser rejects invalid selectors and cross-protocol options" {
  run xiao_parse_install_args --protocol unknown
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --protocol reality --hysteria-port 8443
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --protocol hysteria2 --reality-sni example.com
  [ "$status" -ne 0 ]
  run xiao_parse_uninstall_args --protocol unknown
  [ "$status" -ne 0 ]
}

@test "install parser rejects missing and duplicate client options" {
  run xiao_parse_install_args --client
  [ "$status" -ne 0 ]
  [[ "$output" == *"--client 需要客户端名称参数"* ]]
  run xiao_parse_install_args --client shadowrocket --client all
  [ "$status" -ne 0 ]
  [[ "$output" == *"--client 不得重复指定"* ]]
}

@test "install parser accepts Hysteria2 certificate ECH fallback and hopping options" {
  xiao_parse_install_args \
    --hysteria-domain node.example.com \
    --hysteria-cert-mode acme-http \
    --hysteria-acme-email admin@example.com \
    --hysteria-masquerade-url https://example.com/ \
    --hysteria-ech-public-name cloudflare-ech.com \
    --hysteria-fallback salamander \
    --hysteria-fallback-port 8443 \
    --hysteria-hop-ports 20000-20100

  [ "$XIAO_HYSTERIA_DOMAIN" = "node.example.com" ]
  [ "$XIAO_HYSTERIA_CERT_MODE" = "acme-http" ]
  [ "$XIAO_HYSTERIA_ECH_MODE" = "enable" ]
  [ "$XIAO_HYSTERIA_FALLBACK_MODE" = "enable" ]
  [ "$XIAO_HYSTERIA_FALLBACK_PORT" = "8443" ]
  [ "$XIAO_HYSTERIA_HOP_PORTS" = "20000-20100" ]
}

@test "install parser rejects conflicting Hysteria2 feature flags" {
  run xiao_parse_install_args --hysteria-ech-public-name cloudflare-ech.com --hysteria-no-ech
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --hysteria-fallback salamander --no-hysteria-fallback
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --hysteria-hop-ports 20000-20100 --no-hysteria-hop
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --manage-firewall --no-firewall
  [ "$status" -ne 0 ]
  run xiao_parse_install_args --server-host --no-firewall
  [ "$status" -ne 0 ]
}

@test "interactive menu maps choices one through seven" {
  local choice result
  local expected=(shadowrocket v2rayn v2rayng mihomo sing-box all skip)
  for choice in 1 2 3 4 5 6 7; do
    result="$(xiao_output_select_client 2>/dev/null <<<"$choice")"
    [ "$result" = "${expected[$((choice - 1))]}" ]
  done
}

@test "interactive menu falls back to skip on empty invalid and EOF input" {
  local result
  result="$(xiao_output_select_client 2>/dev/null <<<"")"
  [ "$result" = "skip" ]
  result="$(xiao_output_select_client 2>/dev/null <<< $'x\n8\n0')"
  [ "$result" = "skip" ]
  result="$(xiao_output_select_client 2>/dev/null </dev/null)"
  [ "$result" = "skip" ]
}

@test "noninteractive install defaults to Shadowrocket links without QR output" {
  local warning_line reality_line
  prepare_client_outputs
  XIAO_CLIENT=""
  # shellcheck disable=SC2317,SC2329
  xiao_output_is_interactive() { return 1; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_terminal_width() { printf '100\n'; }

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"Shadowrocket 导入信息"* ]]
  [[ "$output" == *"vless://"* ]]
  [[ "$output" == *"hysteria2://"* ]]
  [[ "$output" == *"警告：以下节点链接包含访问凭据"* ]]
  [[ "$output" != *"二维码"* ]]
  [ ! -e "$XIAO_QR_CALL_LOG" ]
  [[ "$output" != *"请选择你正在使用的客户端"* ]]
  [[ "$output" == *"输出目录："* ]]
  [[ "$output" == *"xiao show --client shadowrocket"* ]]
  [[ "$output" == *"云防火墙、安全组或前置 ACL"* ]]
  [ "$(grep -cFx 'xiao show' <<<"$output")" -eq 1 ]
  warning_line="$(grep -nF '警告：以下节点链接包含访问凭据' <<<"$output" | cut -d: -f1)"
  reality_line="$(grep -nF 'vless://' <<<"$output" | cut -d: -f1)"
  [ "$warning_line" -lt "$reality_line" ]
}

@test "install summary continues with Hysteria2 when Reality link is missing" {
  prepare_client_outputs
  XIAO_CLIENT="shadowrocket"
  mv "$XIAO_OUTPUT_DIR/reality.txt" "$XIAO_TEST_TMPDIR/reality.txt"

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"Reality 文件缺失或不可安全读取"* ]]
  [[ "$output" == *"hysteria2://"* ]]
  [[ "$output" != *"vless://"* ]]
  [[ "$output" != *"二维码"* ]]
  [[ "$output" == *"xiao show"* ]]
}

@test "install summary continues with Reality when Hysteria2 link is missing" {
  prepare_client_outputs
  XIAO_CLIENT="shadowrocket"
  mv "$XIAO_OUTPUT_DIR/hysteria2-secure.txt" "$XIAO_TEST_TMPDIR/hysteria2-secure.txt"

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"Hysteria2 推荐版 文件缺失或不可安全读取"* ]]
  [[ "$output" == *"vless://"* ]]
  [[ "$output" != *"hysteria2://"* ]]
  [[ "$output" != *"hy2://"* ]]
  [[ "$output" != *"二维码"* ]]
  [[ "$output" == *"xiao show --client shadowrocket"* ]]
}

@test "install summary prints special URI characters literally" {
  # shellcheck disable=SC2016
  local reality='vless://id@example.com:443?security=reality&literal=$HOME&cmd=$(id)#A%20B'
  # shellcheck disable=SC2016
  local secure='hysteria2://p@ss@example.com:443?sni=test&literal=$PATH&value=*?[x]#B%20C'
  xiao_state_init
  xiao_state_set_bool '.reality.enabled' true
  xiao_state_set_bool '.hysteria2.enabled' true
  printf '%s\n' "$reality" > "$XIAO_OUTPUT_DIR/reality.txt"
  printf '%s\n' "$secure" > "$XIAO_OUTPUT_DIR/hysteria2-secure.txt"
  XIAO_CLIENT="shadowrocket"

  run xiao_success_summary
  [ "$status" -eq 0 ]
  grep -Fqx -- "$reality" <<<"$output"
  grep -Fqx -- "$secure" <<<"$output"
  [[ "$output" != *"二维码"* ]]
}

@test "explicit install skip uses the common footer exactly once" {
  prepare_client_outputs
  XIAO_CLIENT="skip"

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"节点和配置已保存到"* ]]
  [[ "$output" == *"再次查看："* ]]
  [[ "$output" != *"稍后查看："* ]]
  [ "$(grep -cFx 'xiao show' <<<"$output")" -eq 1 ]
  [[ "$output" != *"vless://"* ]]
  [[ "$output" != *"hysteria2://"* ]]
  [[ "$output" != *"hy2://"* ]]
}

@test "explicit install client takes priority over interactive selection" {
  prepare_client_outputs
  XIAO_CLIENT="mihomo"
  # shellcheck disable=SC2317,SC2329
  xiao_output_is_interactive() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_select_client() { printf 'all\n'; }

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"Mihomo / Clash Meta 配置"* ]]
  [[ "$output" != *"全部客户端输出"* ]]
}

@test "noninteractive show defaults to all without ANSI QR output" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_is_interactive() { return 1; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_show
  [ "$status" -eq 0 ]
  [[ "$output" == *"全部客户端输出"* ]]
  [ ! -e "$XIAO_QR_CALL_LOG" ]
}

@test "Shadowrocket output excludes compatibility and config formats" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_output_show_for_client shadowrocket
  [ "$status" -eq 0 ]
  [[ "$output" == *"Shadowrocket 导入信息"* ]]
  [[ "$output" == *"vless://"* ]]
  [[ "$output" == *"Hysteria2 安全推荐版"* ]]
  [[ "$output" != *"Hysteria2 兼容版"* ]]
  [[ "$output" != *"mihomo-complete.yaml"* ]]
  [[ "$output" == *"PNG 二维码："* ]]
}

@test "standalone show Shadowrocket keeps terminal and PNG QR behavior" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_terminal_width() { printf '100\n'; }

  run xiao_show --client shadowrocket
  [ "$status" -eq 0 ]
  [[ "$output" == *"Reality 终端二维码"* ]]
  [[ "$output" == *"Hysteria2 安全推荐版 终端二维码"* ]]
  [[ "$output" == *"PNG 二维码："* ]]
  [ -s "$XIAO_QR_CALL_LOG" ]
}

@test "v2rayN and v2rayNG use their intended subscription variants" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_output_show_for_client v2rayn
  [ "$status" -eq 0 ]
  [[ "$output" == *"subscription-recommended-base64.txt"* ]]
  [[ "$output" != *"subscription-compat-base64.txt"* ]]

  run xiao_output_show_for_client v2rayng
  [ "$status" -eq 0 ]
  [[ "$output" == *"Hysteria2 兼容版"* ]]
  [[ "$output" == *"subscription-compat-base64.txt"* ]]
  [[ "$output" != *"subscription-recommended-base64.txt"* ]]
}

@test "a missing optional client file warns while remaining output succeeds" {
  prepare_client_outputs
  mv "$XIAO_OUTPUT_DIR/subscription-recommended-base64.txt" \
    "$XIAO_TEST_TMPDIR/subscription-recommended-base64.txt"
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_output_show_for_client v2rayn
  [ "$status" -eq 0 ]
  [[ "$output" == *"vless://"* ]]
  [[ "$output" == *"文件缺失或不可安全读取"* ]]
}

@test "Mihomo and sing-box output only relevant config paths" {
  prepare_client_outputs

  run xiao_output_show_for_client mihomo
  [ "$status" -eq 0 ]
  [[ "$output" == *"mihomo-complete.yaml"* ]]
  [[ "$output" == *"mihomo-provider.yaml"* ]]
  [[ "$output" != *"vless://"* ]]
  [[ "$output" != *"ANSIUTF8"* ]]

  run xiao_output_show_for_client singbox
  [ "$status" -eq 0 ]
  [[ "$output" == *"sing-box-complete-modern.json"* ]]
  [[ "$output" == *"sing-box-complete-legacy.json"* ]]
  [[ "$output" == *"sing-box-outbounds-modern.json"* ]]
  [[ "$output" == *"sing-box-outbounds-legacy.json"* ]]
  [[ "$output" != *"vless://"* ]]
}

@test "all lists every family while skip exposes no credentials" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_output_show_for_client all
  [ "$status" -eq 0 ]
  [[ "$output" == *"vless://"* ]]
  [[ "$output" == *"Hysteria2 安全推荐版"* ]]
  [[ "$output" == *"Hysteria2 兼容版"* ]]
  [[ "$output" == *"subscription-recommended-base64.txt"* ]]
  [[ "$output" == *"mihomo-complete.yaml"* ]]
  [[ "$output" == *"sing-box-complete-modern.json"* ]]

  run xiao_output_show_for_client skip
  [ "$status" -eq 0 ]
  [[ "$output" == *"$XIAO_OUTPUT_DIR"* ]]
  [[ "$output" != *"vless://"* ]]
  [[ "$output" != *"hysteria2://"* ]]
}

@test "standalone show skip keeps its useful later-view hint" {
  prepare_client_outputs

  run xiao_show --client skip
  [ "$status" -eq 0 ]
  [[ "$output" == *"节点和配置已保存到"* ]]
  [[ "$output" == *"$XIAO_OUTPUT_DIR"* ]]
  [[ "$output" == *"稍后查看："* ]]
  [ "$(grep -cFx 'xiao show' <<<"$output")" -eq 1 ]
  [[ "$output" != *"vless://"* ]]
  [[ "$output" != *"hysteria2://"* ]]
  [[ "$output" != *"hy2://"* ]]
}

@test "client display fails when every core URI is missing" {
  prepare_client_outputs
  mv "$XIAO_OUTPUT_DIR/reality.txt" "$XIAO_TEST_TMPDIR/reality.txt"
  mv "$XIAO_OUTPUT_DIR/hysteria2-secure.txt" "$XIAO_TEST_TMPDIR/hysteria2-secure.txt"
  mv "$XIAO_OUTPUT_DIR/hysteria2-compat.txt" "$XIAO_TEST_TMPDIR/hysteria2-compat.txt"

  run xiao_output_show_for_client all
  [ "$status" -ne 0 ]
  [[ "$output" == *"节点输出均缺失"* ]]
}

@test "post-install client display failure is nonfatal" {
  prepare_client_outputs
  XIAO_CLIENT="shadowrocket"
  # shellcheck disable=SC2317,SC2329
  xiao_output_show_for_client() { return 1; }

  run xiao_success_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"客户端输出展示失败"* ]]
  [[ "$output" == *"安装完成"* ]]
}

@test "URI readers select the first valid line and remove CRLF" {
  xiao_state_init
  xiao_state_set_bool '.reality.enabled' true
  xiao_state_set_bool '.hysteria2.enabled' true
  printf 'comment\r\ninvalid\r\nvless://first-fake\r\nvless://second-fake\r\n' > "$XIAO_OUTPUT_DIR/reality.txt"
  printf 'comment\r\nhysteria2://secure-fake\r\n' > "$XIAO_OUTPUT_DIR/hysteria2-secure.txt"
  printf 'hy2://compat-fake\r\n' > "$XIAO_OUTPUT_DIR/hysteria2-compat.txt"

  [ "$(xiao_output_read_reality_uri)" = "vless://first-fake" ]
  [ "$(xiao_output_read_hysteria_secure_uri)" = "hysteria2://secure-fake" ]
  [ "$(xiao_output_read_hysteria_compat_uri)" = "hy2://compat-fake" ]
}

@test "URI readers reject empty files wrong schemes symlinks and outside paths" {
  xiao_state_init
  xiao_state_set_bool '.reality.enabled' true
  xiao_state_set_bool '.hysteria2.enabled' true
  : > "$XIAO_OUTPUT_DIR/reality.txt"
  printf '%s\n' 'https://not-a-node.example' > "$XIAO_OUTPUT_DIR/hysteria2-secure.txt"
  printf '%s\n' 'hy2://outside-fake' > "$XIAO_TEST_TMPDIR/outside"
  if ! ln -s "$XIAO_TEST_TMPDIR/outside" "$XIAO_OUTPUT_DIR/hysteria2-compat.txt"; then
    printf '%s\n' 'not-a-node' > "$XIAO_OUTPUT_DIR/hysteria2-compat.txt"
  elif [[ ! -L "$XIAO_OUTPUT_DIR/hysteria2-compat.txt" ]]; then
    # Git for Windows may emulate a symlink by copying its target.
    printf '%s\n' 'not-a-node' > "$XIAO_OUTPUT_DIR/hysteria2-compat.txt"
  fi

  run xiao_output_read_reality_uri
  [ "$status" -ne 0 ]
  run xiao_output_read_hysteria_secure_uri
  [ "$status" -ne 0 ]
  run xiao_output_read_hysteria_compat_uri
  [ "$status" -ne 0 ]
  run xiao_output_read_uri "$XIAO_TEST_TMPDIR/outside" '^vless://' "outside"
  [ "$status" -ne 0 ]
}

@test "terminal QR uses ANSIUTF8 only for an interactive sufficiently wide terminal" {
  # shellcheck disable=SC2030,SC2031
  export XIAO_QR_CALL_LOG="$XIAO_TEST_TMPDIR/qr-call.log"
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_terminal_width() { printf '100\n'; }

  run xiao_output_terminal_qr "vless://fake-node" "Fake QR"
  [ "$status" -eq 0 ]
  [ "$(cat "$XIAO_QR_CALL_LOG")" = "-t ANSIUTF8" ]
}

@test "terminal QR is skipped for non-TTY and empty content" {
  # shellcheck disable=SC2030,SC2031
  export XIAO_QR_CALL_LOG="$XIAO_TEST_TMPDIR/qr-call.log"
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }
  xiao_output_terminal_qr "vless://fake-node" "Fake QR"
  [ ! -e "$XIAO_QR_CALL_LOG" ]

  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 0; }
  xiao_output_terminal_qr "" "Empty QR"
  [ ! -e "$XIAO_QR_CALL_LOG" ]
}

@test "missing or failed qrencode warns without returning failure" {
  local original_path="$PATH"
  # shellcheck disable=SC2030,SC2031
  export XIAO_QR_CALL_LOG="$XIAO_TEST_TMPDIR/qr-call.log"
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_terminal_width() { printf '100\n'; }

  export XIAO_QR_FAIL=true
  run xiao_output_terminal_qr "vless://fake-node" "Failed QR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"生成失败"* ]]

  mkdir -p "$XIAO_TEST_TMPDIR/empty-path"
  # shellcheck disable=SC2123
  PATH="$XIAO_TEST_TMPDIR/empty-path"
  # shellcheck disable=SC2317,SC2329
  xiao_warn() { printf 'warning: %s\n' "$*" >&2; }
  run xiao_output_terminal_qr "vless://fake-node" "Missing QR"
  PATH="$original_path"
  [ "$status" -eq 0 ]
  [[ "$output" == *"未找到 qrencode"* ]]
}

@test "generated output is root-only mode and typo QR alias is removed" {
  prepare_client_outputs
  printf '%s\n' 'legacy typo' > "$XIAO_OUTPUT_DIR/hysteria2-q.png"
  xiao_generate_outputs

  if [[ "$XIAO_TEST_MODE_ASSERTIONS" == "true" ]]; then
    [ "$(file_mode_client "$XIAO_OUTPUT_DIR")" = "700" ]
    for file in "$XIAO_OUTPUT_DIR"/*; do
      [ "$(file_mode_client "$file")" = "600" ]
    done
  fi
  [ -s "$XIAO_OUTPUT_DIR/hysteria2-qr.png" ]
  [ ! -e "$XIAO_OUTPUT_DIR/hysteria2-q.png" ]
}

@test "Reality-only output contains one node and removes Hysteria2 artifacts" {
  seed_client_state
  xiao_state_set_json '.hysteria2' '{"enabled":false}'
  xiao_generate_outputs

  [ "$(wc -l < "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt" | tr -d ' ')" -eq 1 ]
  [ -s "$XIAO_OUTPUT_DIR/reality.txt" ]
  [ ! -e "$XIAO_OUTPUT_DIR/hysteria2.txt" ]
  [ "$(jq -r '.[].tag' "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json")" = "Xiao-Reality" ]
  run grep -Fq 'Xiao-Hysteria2' "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  [ "$status" -ne 0 ]
}

@test "Hysteria2-only output contains one node and removes Reality artifacts" {
  seed_client_state
  xiao_state_set_json '.reality' '{"enabled":false}'
  xiao_generate_outputs

  [ "$(wc -l < "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt" | tr -d ' ')" -eq 1 ]
  [ -s "$XIAO_OUTPUT_DIR/hysteria2.txt" ]
  [ ! -e "$XIAO_OUTPUT_DIR/reality.txt" ]
  [ "$(jq -r '.[].tag' "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json")" = "Xiao-Hysteria2" ]
  run grep -Fq 'Xiao-Reality' "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  [ "$status" -ne 0 ]
}

@test "public certificate mode omits insecure and pin parameters" {
  seed_client_state
  xiao_state_set_string '.hysteria2.cert_mode' "custom"
  xiao_state_set_string '.hysteria2.sni' "node.example.com"
  xiao_generate_outputs

  run grep -Eq '[?&](insecure|pinSHA256)=' "$XIAO_OUTPUT_DIR/hysteria2-secure.txt"
  [ "$status" -ne 0 ]
  jq -e '.[1].tls.insecure == false and (.[1].tls | has("certificate_public_key_sha256") | not)' \
    "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" >/dev/null
  grep -Fq 'skip-cert-verify: false' "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
}

@test "ECH output is generated separately from generic subscriptions" {
  seed_client_state
  xiao_state_set_string '.hysteria2.cert_mode' "custom"
  xiao_state_set_string '.hysteria2.sni' "node.example.com"
  xiao_state_set_bool '.hysteria2.ech.enabled' true
  xiao_state_set_string '.hysteria2.ech.config' "AAECAwQ="
  xiao_generate_outputs

  grep -Fq 'ech=AAECAwQ%3D' "$XIAO_OUTPUT_DIR/hysteria2-ech.txt"
  run grep -Fq 'ech=' "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt"
  [ "$status" -ne 0 ]
  [ -s "$XIAO_OUTPUT_DIR/hysteria2-ech-qr.png" ]
}

@test "Salamander fallback and port hopping outputs remain separate and complete" {
  seed_client_state
  local fingerprint
  fingerprint="$(printf 'BB:%.0s' {1..31})BB"
  xiao_state_set_bool '.hysteria2.fallback.enabled' true
  xiao_state_set_number '.hysteria2.fallback.port' 8443
  xiao_state_set_string '.hysteria2.fallback.password' "fallback-password"
  xiao_state_set_string '.hysteria2.fallback.obfs_password' "obfs-password"
  xiao_state_set_string '.hysteria2.fallback.cert_fingerprint_sha256' "$fingerprint"
  xiao_state_set_string '.hysteria2.fallback.spki_sha256_base64' "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB="
  xiao_state_set_string '.hysteria2.fallback.hop_ports' "20000-20100"
  xiao_generate_outputs

  grep -Fq 'example.com:20000-20100/' "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt"
  grep -Fq 'obfs=salamander' "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt"
  grep -Fq 'obfs-password=obfs-password' "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt"
  [ "$(jq 'length' "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json")" -eq 3 ]
  jq -e '.[2].obfs.type == "salamander"' "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" >/dev/null
  grep -Fq 'Xiao-Hysteria2-Fallback' "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  run grep -Fq 'Fallback' "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt"
  [ "$status" -ne 0 ]
}

@test "output regeneration restores root-only file modes" {
  prepare_client_outputs
  chmod 0755 "$XIAO_OUTPUT_DIR"
  chmod 0644 "$XIAO_OUTPUT_DIR/reality.txt"

  xiao_generate_outputs
  if [[ "$XIAO_TEST_MODE_ASSERTIONS" == "true" ]]; then
    [ "$(file_mode_client "$XIAO_OUTPUT_DIR")" = "700" ]
    [ "$(file_mode_client "$XIAO_OUTPUT_DIR/reality.txt")" = "600" ]
  fi
}

@test "repair regenerates outputs that remain available to show" {
  seed_client_state
  # shellcheck disable=SC2317,SC2329
  xiao_require_root() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_require_standard_project_paths() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_enable_bbr() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_ensure_service_user() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_install_xray_binary() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_install_hysteria_binary() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_configure_xray() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_configure_hysteria2() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_configure_hysteria2_fallback() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_apply_runtime_permissions() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_write_systemd_units() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_service_enable_start() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_validate_install() { return 0; }
  # shellcheck disable=SC2317,SC2329
  xiao_firewall_apply_port() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_firewall_remove_hop() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_install_command() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_repair
  [ "$status" -eq 0 ]
  run xiao_output_show_for_client shadowrocket
  [ "$status" -eq 0 ]
  [[ "$output" == *"Shadowrocket 导入信息"* ]]
}

@test "reinstall-style output recreation keeps existing state credentials" {
  prepare_client_outputs
  local original_reality
  original_reality="$(xiao_output_read_reality_uri)"
  mv "$XIAO_OUTPUT_DIR" "$XIAO_TEST_TMPDIR/previous-output"

  xiao_state_init
  xiao_generate_outputs
  [ "$(xiao_output_read_reality_uri)" = "$original_reality" ]
  if [[ "$XIAO_TEST_MODE_ASSERTIONS" == "true" ]]; then
    [ "$(file_mode_client "$XIAO_OUTPUT_DIR")" = "700" ]
  fi
}

@test "show client option accepts both forms and rejects unknown values" {
  prepare_client_outputs
  # shellcheck disable=SC2317,SC2329
  xiao_output_stdout_is_tty() { return 1; }

  run xiao_show --client shadowrocket
  [ "$status" -eq 0 ]
  [[ "$output" == *"Shadowrocket 导入信息"* ]]
  run xiao_show --client=mihomo
  [ "$status" -eq 0 ]
  [[ "$output" == *"Mihomo / Clash Meta 配置"* ]]
  run xiao_show --client unknown
  [ "$status" -ne 0 ]
}

@test "code and documentation use only the correct Hysteria2 QR alias" {
  grep -q 'hysteria2-qr.png' "$PROJECT_ROOT/install.sh"
  if grep -q 'hysteria2-q.png' "$PROJECT_ROOT/README.md"; then
    false
  fi
  if grep -E -q 'qrencode.*hysteria2-q\.png|cp .*hysteria2-q\.png' "$PROJECT_ROOT/install.sh"; then
    false
  fi
}

@test "output validation catches raw Reality private key value leaks" {
  prepare_client_outputs
  printf '%s\n' 'fakePrivateKey_-' >> "$XIAO_OUTPUT_DIR/install-summary.txt"

  run xiao_validate_outputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"检测到 Reality 私钥内容"* ]]
}
