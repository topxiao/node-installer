#!/usr/bin/env bats

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export SBCF_CERT_DIR="$BATS_TEST_TMPDIR/ygkkkca"
  export SBCF_ACME_HOME="$BATS_TEST_TMPDIR/acme"
  export SBCF_SB_DIR="$BATS_TEST_TMPDIR/s-box"
  export SBCF_SB_BIN="$BATS_TEST_TMPDIR/bin/sb"
  export SBCF_SYSCTL_FILE="$BATS_TEST_TMPDIR/sysctl.d/99-sbcf-optimize.conf"
  export SBCF_JOURNALD_CONF="$BATS_TEST_TMPDIR/journald.conf.d/99-sbcf.conf"
  export SBCF_GAI_CONF="$BATS_TEST_TMPDIR/gai.conf"
  export SBCF_SWAP_FILE="$BATS_TEST_TMPDIR/swapfile"
  export SBCF_FSTAB_FILE="$BATS_TEST_TMPDIR/fstab"
  export SBCF_LOG_FILE="$BATS_TEST_TMPDIR/sb-cf.log"
  mkdir -p "$SBCF_CERT_DIR" "$SBCF_ACME_HOME" "$SBCF_SB_DIR" "$(dirname "$SBCF_SB_BIN")"
  touch "$SBCF_FSTAB_FILE"

  # shellcheck source=/dev/null
  source "$PROJECT_ROOT/sb-cf.sh"
}

@test "sb-cf.sh --help succeeds via file and stdin" {
  run bash "$PROJECT_ROOT/sb-cf.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--cf-account-id"* ]]
  [[ "$output" == *"--cf-token"* ]]
  [[ "$output" == *"--domain"* ]]

  run bash -s -- --help < "$PROJECT_ROOT/sb-cf.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sb-cf.sh"* ]]
}

@test "domain normalization and validation handle URLs, wildcards, and invalid inputs" {
  [ "$(sbcf_normalize_domain '  HTTPS://Node1.Example.COM/path  ')" = "node1.example.com" ]
  [ "$(sbcf_normalize_domain 'node1.example.com.')" = "node1.example.com" ]

  run sbcf_validate_domain "*.example.com"
  [ "$status" -ne 0 ]
  [[ "$output" == *"不支持泛域名"* ]]

  run sbcf_validate_domain "not_a_domain"
  [ "$status" -ne 0 ]

  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="cf_valid_token_no_spaces"
  SBCF_DOMAIN="Node1.Example.Com"
  sbcf_validate_inputs
  [ "$SBCF_DOMAIN" = "node1.example.com" ]

  CF_API_TOKEN="bad token with spaces"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
}

@test "zone candidates walk from subdomain up to apex domain" {
  run sbcf_domain_zone_candidates "a.b.example.co.uk"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "a.b.example.co.uk" ]
  [ "${lines[1]}" = "b.example.co.uk" ]
  [ "${lines[2]}" = "example.co.uk" ]
  [ "${lines[3]}" = "co.uk" ]
  [ "${#lines[@]}" -eq 4 ]
}

@test "Cloudflare DNS automation creates A record with proxied=false when absent" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_DNS_TYPE="A"
  API_LOG="$BATS_TEST_TMPDIR/cf-api.log"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    local method="$1" path="$2" body="${3:-}"
    printf '%s %s %s\n' "$method" "$path" "$body" >> "$API_LOG"
    case "$method $path" in
      "GET /zones?name=node1.example.com&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones?name=example.com&"*)
        printf '{"success":true,"result":[{"id":"zone123","account":{"id":"%s"}}]}\n' "$CF_ACCOUNT_ID"
        ;;
      "GET /zones/zone123/dns_records?type=CNAME&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=A&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "POST /zones/zone123/dns_records")
        printf '{"success":true,"result":{"id":"rec1"}}\n'
        ;;
      *)
        printf '{"success":false,"errors":[{"code":999,"message":"unexpected %s %s"}]}\n' "$method" "$path"
        ;;
    esac
  }

  run sbcf_cf_ensure_dns
  [ "$status" -eq 0 ]
  grep -Fq 'POST /zones/zone123/dns_records' "$API_LOG"
  grep -Fq '"content":"203.0.113.10"' "$API_LOG"
  grep -Fq '"proxied":false' "$API_LOG"
}

@test "Cloudflare DNS automation updates proxied=true or mismatched IP record" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_DNS_TYPE="A"
  API_LOG="$BATS_TEST_TMPDIR/cf-api-update.log"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    local method="$1" path="$2" body="${3:-}"
    printf '%s %s %s\n' "$method" "$path" "$body" >> "$API_LOG"
    case "$method $path" in
      "GET /zones?name=node1.example.com&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones?name=example.com&"*)
        printf '{"success":true,"result":[{"id":"zone123"}]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=CNAME&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=A&"*)
        printf '{"success":true,"result":[{"id":"rec42","content":"198.51.100.7","proxied":true,"ttl":120}]}\n'
        ;;
      "PUT /zones/zone123/dns_records/rec42")
        printf '{"success":true,"result":{"id":"rec42"}}\n'
        ;;
      *)
        printf '{"success":false,"errors":[{"code":999,"message":"unexpected"}]}\n'
        ;;
    esac
  }

  run sbcf_cf_ensure_dns
  [ "$status" -eq 0 ]
  grep -Fq 'PUT /zones/zone123/dns_records/rec42' "$API_LOG"
  grep -Fq '"content":"203.0.113.10"' "$API_LOG"
  grep -Fq '"proxied":false' "$API_LOG"
  grep -Fq '"ttl":120' "$API_LOG"
}

@test "Cloudflare DNS automation skips update when IP and proxied=false already match" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_DNS_TYPE="A"
  API_LOG="$BATS_TEST_TMPDIR/cf-api-noop.log"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    local method="$1" path="$2" body="${3:-}"
    printf '%s %s %s\n' "$method" "$path" "$body" >> "$API_LOG"
    case "$method $path" in
      "GET /zones?name=node1.example.com&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones?name=example.com&"*)
        printf '{"success":true,"result":[{"id":"zone123"}]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=CNAME&"*)
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=A&"*)
        printf '{"success":true,"result":[{"id":"rec42","content":"203.0.113.10","proxied":false,"ttl":1}]}\n'
        ;;
      *)
        printf '{"success":false,"errors":[{"code":999,"message":"unexpected"}]}\n'
        ;;
    esac
  }

  run sbcf_cf_ensure_dns
  [ "$status" -eq 0 ]
  ! grep -Eq '^(POST|PUT) ' "$API_LOG"
}

@test "Cloudflare DNS automation aborts if a conflicting CNAME exists" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_DNS_TYPE="A"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    case "$1 $2" in
      "GET /zones?name=node1.example.com&"*) printf '{"success":true,"result":[]}\n' ;;
      "GET /zones?name=example.com&"*) printf '{"success":true,"result":[{"id":"zone123"}]}\n' ;;
      "GET /zones/zone123/dns_records?type=CNAME&"*) printf '{"success":true,"result":[{"id":"c1","content":"other.example.com"}]}\n' ;;
      *) printf '{"success":false}\n' ;;
    esac
  }

  run sbcf_cf_ensure_dns
  [ "$status" -ne 0 ]
  [[ "$output" == *"CNAME"* ]]
}

@test "sbcf_issue_cert issues and installs certificate into SBCF_CERT_DIR and writes ca.log" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-secret-token"
  SBCF_DOMAIN="node1.example.com"
  ACME_LOG="$BATS_TEST_TMPDIR/acme.log"

  cat > "$SBCF_ACME_HOME/acme.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf '%s | CF_Account_ID=%s | CF_Token=%s\n' "\$*" "\${CF_Account_ID:-}" "\${CF_Token:-}" >> "$ACME_LOG"
case "\${1:-}" in
  --list)
    printf 'Main_Domain  KeyLength  SAN_Domains\n'
    if [[ -f "$BATS_TEST_TMPDIR/issued" ]]; then
      printf '%s  ec-384  no\n' "$SBCF_DOMAIN"
    fi
    ;;
  --issue)
    touch "$BATS_TEST_TMPDIR/issued"
    ;;
  --install-cert)
    key_file=""
    fullchain_file=""
    while [[ \$# -gt 0 ]]; do
      case "\$1" in
        --key-file) key_file="\$2"; shift 2 ;;
        --fullchain-file) fullchain_file="\$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    printf 'FAKE-KEY\n' > "\$key_file"
    printf 'FAKE-CERT\n' > "\$fullchain_file"
    ;;
esac
EOF
  chmod +x "$SBCF_ACME_HOME/acme.sh"

  run sbcf_issue_cert
  [ "$status" -eq 0 ]
  [ "$(cat "$SBCF_CERT_DIR/ca.log")" = "node1.example.com" ]
  [ -s "$SBCF_CERT_DIR/cert.crt" ]
  [ -s "$SBCF_CERT_DIR/private.key" ]
  grep -Fq -- '--issue --dns dns_cf -d node1.example.com -k ec-384 --server letsencrypt' "$ACME_LOG"
  grep -Fq 'CF_Account_ID=0123456789abcdef0123456789abcdef' "$ACME_LOG"
  grep -Fq 'CF_Token=test-secret-token' "$ACME_LOG"
}

@test "sbcf_issue_cert downloads and runs acme.sh installer without closing curl pipe" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-secret-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_EMAIL="ops@example.com"
  INSTALLER_LOG="$BATS_TEST_TMPDIR/acme-installer.log"
  ACME_LOG="$BATS_TEST_TMPDIR/acme.log"

  curl() {
    local out=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -o) out="$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    [[ -n "$out" ]] || return 23
    cat > "$out" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$*" > "$INSTALLER_LOG"
mkdir -p "$SBCF_ACME_HOME"
cat > "$SBCF_ACME_HOME/acme.sh" <<'ACME_EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "\$*" >> "$ACME_LOG"
case "\${1:-}" in
  --list)
    printf 'Main_Domain  KeyLength  SAN_Domains\n'
    if [[ -f "$BATS_TEST_TMPDIR/issued" ]]; then
      printf 'node1.example.com  ec-384  no\n'
    fi
    ;;
  --issue)
    touch "$BATS_TEST_TMPDIR/issued"
    ;;
  --install-cert)
    key_file=""
    fullchain_file=""
    while [[ \$# -gt 0 ]]; do
      case "\$1" in
        --key-file) key_file="\$2"; shift 2 ;;
        --fullchain-file) fullchain_file="\$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    printf 'FAKE-KEY\n' > "\$key_file"
    printf 'FAKE-CERT\n' > "\$fullchain_file"
    ;;
esac
ACME_EOF
chmod +x "$SBCF_ACME_HOME/acme.sh"
EOF
  }

  run sbcf_issue_cert
  [ "$status" -eq 0 ]
  [ "$(cat "$INSTALLER_LOG")" = "email=ops@example.com" ]
  [ -x "$SBCF_ACME_HOME/acme.sh" ]
  [ "$(cat "$SBCF_CERT_DIR/ca.log")" = "node1.example.com" ]
  [ -s "$SBCF_CERT_DIR/cert.crt" ]
  [ -s "$SBCF_CERT_DIR/private.key" ]
}

@test "sbcf_configure_existing_sb toggles only protocols still using self-signed cert" {
  SBCF_DOMAIN="node1.example.com"
  SBCF_VMESS_TLS="true"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$SBCF_SB_BIN"
  chmod +x "$SBCF_SB_BIN"

  cat > "$SBCF_SB_DIR/sb.json" <<EOF
{
  "inbounds": [
    { "type": "vless", "tls": { "server_name": "apple.com" } },
    { "type": "vmess", "tls": { "enabled": false, "server_name": "www.bing.com", "key_path": "$SBCF_SB_DIR/private.key" } },
    { "type": "hysteria2", "tls": { "key_path": "$SBCF_SB_DIR/private.key" } },
    { "type": "tuic", "tls": { "key_path": "$SBCF_CERT_DIR/private.key" } },
    { "type": "anytls", "tls": { "key_path": "$SBCF_SB_DIR/private.key" } }
  ]
}
EOF

  ACTION_LOG="$BATS_TEST_TMPDIR/sb-actions.log"
  # shellcheck disable=SC2317,SC2329
  sbcf_sb_toggle_cert() { printf 'toggle:%s\n' "$1" >> "$ACTION_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_sb_refresh_nodes() { printf 'refresh\n' >> "$ACTION_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_restart_sing_box() { printf 'restart\n' >> "$ACTION_LOG"; }

  run sbcf_configure_existing_sb
  [ "$status" -eq 0 ]
  [ "$(cat "$ACTION_LOG")" = "$(printf 'toggle:2\ntoggle:3\ntoggle:5\nrefresh')" ]
}

@test "sbcf_configure_existing_sb is idempotent when all protocols already use domain cert" {
  SBCF_DOMAIN="node1.example.com"
  SBCF_VMESS_TLS="true"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$SBCF_SB_BIN"
  chmod +x "$SBCF_SB_BIN"

  cat > "$SBCF_SB_DIR/sb.json" <<EOF
{
  "inbounds": [
    { "type": "vless", "tls": { "server_name": "apple.com" } },
    { "type": "vmess", "tls": { "enabled": true, "server_name": "node1.example.com", "key_path": "$SBCF_CERT_DIR/private.key" } },
    { "type": "hysteria2", "tls": { "key_path": "$SBCF_CERT_DIR/private.key" } },
    { "type": "tuic", "tls": { "key_path": "$SBCF_CERT_DIR/private.key" } },
    { "type": "anytls", "tls": { "key_path": "$SBCF_CERT_DIR/private.key" } }
  ]
}
EOF

  ACTION_LOG="$BATS_TEST_TMPDIR/sb-noop.log"
  # shellcheck disable=SC2317,SC2329
  sbcf_sb_toggle_cert() { printf 'toggle:%s\n' "$1" >> "$ACTION_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_sb_refresh_nodes() { printf 'refresh\n' >> "$ACTION_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_restart_sing_box() { printf 'restart\n' >> "$ACTION_LOG"; }

  run sbcf_configure_existing_sb
  [ "$status" -eq 0 ]
  [ "$(cat "$ACTION_LOG")" = "$(printf 'restart\nrefresh')" ]
}

@test "expect fresh-install driver answers official sb.sh prompts with domain cert selection" {
  command -v expect >/dev/null 2>&1 || skip "expect not installed"

  MOCK_SB="$BATS_TEST_TMPDIR/mock-sb.sh"
  ANSWERS_LOG="$BATS_TEST_TMPDIR/answers.log"
  cat > "$MOCK_SB" <<EOF
#!/usr/bin/env bash
set -euo pipefail
read -r -p "请输入数字【0-16】:" a0
printf 'menu=%s\n' "\$a0" >> "$ANSWERS_LOG"
printf '是否开放端口，关闭防火墙？\n1、是，执行 (回车默认)\n2、否，跳过！自行处理\n'
read -r -p "请选择【1-2】：" a1
printf 'fw=%s\n' "\$a1" >> "$ANSWERS_LOG"
printf '使用哪个内核版本？\n1：使用目前最新正式版内核 (回车默认)\n'
read -r -p "请选择【1-2】：" a2
printf 'kernel=%s\n' "\$a2" >> "$ANSWERS_LOG"
printf '是否使用 node1.example.com 域名IP证书？\n1：否\n2：是\n'
read -r -p "请选择【1-2】：" a3
printf 'cert=%s\n' "\$a3" >> "$ANSWERS_LOG"
printf '三、设置各个协议端口\n1：自动生成\n'
read -r -p "请输入【1-2】：" a4
printf 'ports=%s\n' "\$a4" >> "$ANSWERS_LOG"
printf '调整IPv4/IPV6配置输出\n1：IPV4\n2：IPV6\n'
read -r -p "请选择【1-2】：" a5
printf 'ip=%s\n' "\$a5" >> "$ANSWERS_LOG"
printf 'install complete\n'
EOF
  chmod +x "$MOCK_SB"

  SBCF_DOMAIN="node1.example.com"
  SBCF_DNS_TYPE="A"
  SBCF_KEEP_FIREWALL="false"
  # shellcheck disable=SC2317,SC2329
  curl() {
    local out=""
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "-o" ]]; then
        out="$2"
        shift 2
      else
        shift
      fi
    done
    cp "$MOCK_SB" "$out"
  }

  run sbcf_run_sb_fresh
  [ "$status" -eq 0 ]
  [ "$(cat "$ANSWERS_LOG")" = "$(printf 'menu=1\nfw=1\nkernel=1\ncert=2\nports=1\nip=1')" ]
}

@test "expect toggle and refresh drivers answer existing sb menus cleanly" {
  command -v expect >/dev/null 2>&1 || skip "expect not installed"

  MOCK_LOG="$BATS_TEST_TMPDIR/sb-menu.log"
  cat > "$SBCF_SB_BIN" <<EOF
#!/usr/bin/env bash
set -euo pipefail
read -r -p "请输入数字【0-16】:" m0
printf 'm0=%s' "\$m0" >> "$MOCK_LOG"
if [[ "\$m0" == "3" ]]; then
  read -r -p "请选择【0-9】：" m1
  read -r -p "请选择：" m2
  printf ' m1=%s m2=%s' "\$m1" "\$m2" >> "$MOCK_LOG"
  if [[ "\$m2" == "1" ]]; then
    read -r -p "请输入vless-reality域名 (回车使用apple.com)：" sni
    printf ' sni=%s' "\$sni" >> "$MOCK_LOG"
  fi
  printf '\n' >> "$MOCK_LOG"
elif [[ "\$m0" == "9" ]]; then
  read -r -p "请选择【0-3】：" m1
  printf ' m1=%s\n' "\$m1" >> "$MOCK_LOG"
fi
EOF
  chmod +x "$SBCF_SB_BIN"

  run sbcf_sb_toggle_cert 3
  [ "$status" -eq 0 ]
  run sbcf_sb_set_reality_sni "www.intel.com"
  [ "$status" -eq 0 ]
  run sbcf_sb_refresh_nodes
  [ "$status" -eq 0 ]
  [ "$(cat "$MOCK_LOG")" = "$(printf 'm0=3 m1=1 m2=3\nm0=3 m1=1 m2=1 sni=www.intel.com\nm0=9 m1=1')" ]
}

@test "summary output displays all five generated protocol links and port table" {
  SBCF_DOMAIN="node1.example.com"
  SBCF_DNS_TYPE="A"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_VMESS_TLS="true"

  cat > "$SBCF_SB_DIR/sb.json" <<'EOF'
{
  "inbounds": [
    { "type": "vless", "listen_port": 14430 },
    { "type": "vmess", "listen_port": 8443 },
    { "type": "hysteria2", "listen_port": 24430 },
    { "type": "tuic", "listen_port": 34430 },
    { "type": "anytls", "listen_port": 44430 }
  ]
}
EOF
  printf 'vless://uuid@203.0.113.10:14430#vl\n' > "$SBCF_SB_DIR/vl_reality.txt"
  printf 'vmess://eyJhZGQiOiJub2RlMS5leGFtcGxlLmNvbSJ9\n' > "$SBCF_SB_DIR/vm_ws_tls.txt"
  printf 'hysteria2://uuid@node1.example.com:24430?security=tls&sni=node1.example.com&pinSHA256=#hy2\n' > "$SBCF_SB_DIR/hy2.txt"
  printf 'tuic://uuid:uuid@node1.example.com:34430#tu5\n' > "$SBCF_SB_DIR/tuic5.txt"
  printf 'anytls://uuid@node1.example.com:44430#anytls\n' > "$SBCF_SB_DIR/an.txt"

  # shellcheck disable=SC2317,SC2329
  sbcf_service_is_active() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 0; }

  run sbcf_verify_and_print_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"vless://uuid@203.0.113.10:14430#vl"* ]]
  [[ "$output" == *"vmess://eyJhZGQiOiJub2RlMS5leGFtcGxlLmNvbSJ9"* ]]
  [[ "$output" == *"hysteria2://uuid@node1.example.com:24430?security=tls&sni=node1.example.com#hy2"* ]]
  [[ "$output" != *"&pinSHA256=#hy2"* ]]
  [[ "$output" == *"14430/TCP (监听中)"* ]]
  [[ "$output" == *"24430/UDP (监听中)"* ]]
  [[ "$output" == *"tuic://uuid:uuid@node1.example.com:34430#tu5"* ]]
  [[ "$output" == *"anytls://uuid@node1.example.com:44430#anytls"* ]]
  [[ "$output" == *"全部聚合链接（可直接整段复制）"* ]]
  [[ "$output" != *"invalid option"* ]]
}

@test "Cloudflare token pre-verification passes for active token and fails fast on invalid token" {
  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() { printf '{"success":true,"result":{"status":"active"}}\n'; }
  run sbcf_cf_verify_token
  [ "$status" -eq 0 ]

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() { printf '{"success":false,"errors":[{"code":1000,"message":"Invalid API Token"}]}\n'; }
  run sbcf_cf_verify_token
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid API Token"* ]]
}

@test "sbcf_optimize_sysctl scales buffers by RAM, enables BBR+fq, and avoids rp_filter" {
  SYSCTL_LOG="$BATS_TEST_TMPDIR/sysctl.log"
  # shellcheck disable=SC2317,SC2329
  sbcf_total_memory_mb() { printf '2048\n'; }
  # shellcheck disable=SC2317,SC2329
  sbcf_bbr_available() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sysctl() {
    if [[ "$1" == "-n" ]]; then
      printf 'bbr\n'
      return 0
    fi
    printf '%s\n' "$*" >> "$SYSCTL_LOG"
    return 0
  }

  run sbcf_optimize_sysctl
  [ "$status" -eq 0 ]
  grep -Fxq 'net.core.default_qdisc = fq' "$SBCF_SYSCTL_FILE"
  grep -Fxq 'net.ipv4.tcp_congestion_control = bbr' "$SBCF_SYSCTL_FILE"
  grep -Fxq 'net.core.rmem_max = 16777216' "$SBCF_SYSCTL_FILE"
  grep -Fxq 'net.ipv4.tcp_slow_start_after_idle = 0' "$SBCF_SYSCTL_FILE"
  ! grep -Fq 'rp_filter' "$SBCF_SYSCTL_FILE"

  # Low-RAM VPS uses conservative 4MB buffers and skips BBR when unsupported
  # shellcheck disable=SC2317,SC2329
  sbcf_total_memory_mb() { printf '512\n'; }
  # shellcheck disable=SC2317,SC2329
  sbcf_bbr_available() { return 1; }

  run sbcf_optimize_sysctl
  [ "$status" -eq 0 ]
  grep -Fxq 'net.core.rmem_max = 4194304' "$SBCF_SYSCTL_FILE"
  ! grep -Fq 'tcp_congestion_control = bbr' "$SBCF_SYSCTL_FILE"
}

@test "sbcf_optimize_swap creates 1G swap only on low-RAM VPS and cleans up if swapon fails" {
  # shellcheck disable=SC2317,SC2329
  sbcf_total_memory_mb() { printf '512\n'; }
  # shellcheck disable=SC2317,SC2329
  sbcf_total_swap_mb() { printf '0\n'; }
  # shellcheck disable=SC2317,SC2329
  sbcf_root_avail_mb() { printf '8192\n'; }
  # shellcheck disable=SC2317,SC2329
  fallocate() { printf 'fake-swap\n' > "$3"; }
  # shellcheck disable=SC2317,SC2329
  mkswap() { return 0; }
  # shellcheck disable=SC2317,SC2329
  swapon() { return 0; }

  run sbcf_optimize_swap
  [ "$status" -eq 0 ]
  [ -f "$SBCF_SWAP_FILE" ]
  grep -Fq "$SBCF_SWAP_FILE none swap sw 0 0" "$SBCF_FSTAB_FILE"

  # Simulate container without swapon capability: must clean up swapfile and not crash
  rm -f "$SBCF_SWAP_FILE"
  : > "$SBCF_FSTAB_FILE"
  # shellcheck disable=SC2317,SC2329
  swapon() { return 1; }

  run sbcf_optimize_swap
  [ "$status" -eq 0 ]
  [ ! -e "$SBCF_SWAP_FILE" ]
  [ ! -s "$SBCF_FSTAB_FILE" ]
}

@test "sbcf_optimize_ipv4_prefer configures gai.conf only on dual-stack VPS" {
  SBCF_VPS_IPV4="203.0.113.10"
  SBCF_VPS_IPV6="2001:db8::1"
  SBCF_IP_VERSION="auto"

  run sbcf_optimize_ipv4_prefer
  [ "$status" -eq 0 ]
  grep -Fq 'precedence ::ffff:0:0/96  100' "$SBCF_GAI_CONF"

  # Idempotent: calling twice does not duplicate the entry
  sbcf_optimize_ipv4_prefer
  [ "$(grep -c 'precedence ::ffff:0:0/96  100' "$SBCF_GAI_CONF")" -eq 1 ]

  # Pure IPv6 skips gai.conf completely
  rm -f "$SBCF_GAI_CONF"
  SBCF_VPS_IPV4=""
  run sbcf_optimize_ipv4_prefer
  [ "$status" -eq 0 ]
  [ ! -e "$SBCF_GAI_CONF" ]
}

@test "sbcf_clean_hy2_link strips empty pinSHA256 but keeps real certificate pins" {
  [ "$(sbcf_clean_hy2_link 'hysteria2://u@d:443?sni=d&pinSHA256=#hy2')" = "hysteria2://u@d:443?sni=d#hy2" ]
  [ "$(sbcf_clean_hy2_link 'hysteria2://u@d:443?sni=d&pinSHA256=abc123#hy2')" = "hysteria2://u@d:443?sni=d&pinSHA256=abc123#hy2" ]
}

@test "--no-optimize disables default VPS optimization" {
  [ "$SBCF_OPTIMIZE" = "true" ]
  sbcf_parse_args --no-optimize
  [ "$SBCF_OPTIMIZE" = "false" ]
}

@test "sbcf_derive_argo_domain always yields a 1st-level subdomain under zone apex" {
  [ "$(sbcf_derive_argo_domain 'example.com' 'example.com')" = "argo.example.com" ]
  [ "$(sbcf_derive_argo_domain 'node1.example.com' 'example.com')" = "argo-node1.example.com" ]
  [ "$(sbcf_derive_argo_domain 'us.node1.example.com' 'example.com')" = "argo-us-node1.example.com" ]
}

@test "sbcf_validate_inputs rejects argo domain identical to main domain" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="valid_token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_ARGO_DOMAIN="node1.example.com"

  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"不能与主域名"* ]]
}

@test "sbcf_setup_argo creates fixed tunnel, HTTPS loopback ingress, proxied CNAME, and 6th vmess link" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_CF_ZONE_ID="zone123"
  SBCF_CF_ZONE_NAME="example.com"
  SBCF_ARGO="true"
  SBCF_ARGO_DOMAIN=""
  SBCF_ARGO_CDN_HOST="cloudflare-ech.com"
  ARGO_API_LOG="$BATS_TEST_TMPDIR/argo-api.log"
  ARGO_SVC_LOG="$BATS_TEST_TMPDIR/argo-svc.log"

  cat > "$SBCF_SB_DIR/sb.json" <<'EOF'
{
  "inbounds": [
    { "type": "vless", "users": [{ "uuid": "11111111-2222-3333-4444-555555555555" }], "listen_port": 14430 },
    { "type": "vmess", "listen_port": 8443, "transport": { "path": "11111111-vm" }, "tls": { "enabled": true } }
  ]
}
EOF
  printf 'vless://11111111-2222-3333-4444-555555555555@203.0.113.10:14430#vl\n' > "$SBCF_SB_DIR/jhdy.txt"

  # shellcheck disable=SC2317,SC2329
  sbcf_install_cloudflared() { printf 'cloudflared-installed\n' >> "$ARGO_SVC_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_argo_service() { printf 'svc-token=%s\n' "$1" >> "$ARGO_SVC_LOG"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    local method="$1" path="$2" body="${3:-}"
    printf '%s %s %s\n' "$method" "$path" "$body" >> "$ARGO_API_LOG"
    case "$method $path" in
      "GET /accounts/${CF_ACCOUNT_ID}/cfd_tunnel?name=sbcf-argo-node1-example-com&is_deleted=false")
        printf '{"success":true,"result":[]}\n'
        ;;
      "POST /accounts/${CF_ACCOUNT_ID}/cfd_tunnel")
        printf '{"success":true,"result":{"id":"tun-uuid-999"}}\n'
        ;;
      "GET /accounts/${CF_ACCOUNT_ID}/cfd_tunnel/tun-uuid-999/token")
        printf '{"success":true,"result":"eyJ0dW5uZWwiOiJ0b2tlbiJ9"}\n'
        ;;
      "PUT /accounts/${CF_ACCOUNT_ID}/cfd_tunnel/tun-uuid-999/configurations")
        printf '{"success":true,"result":{}}\n'
        ;;
      "GET /zones/zone123/dns_records?type=A&name=argo-node1.example.com")
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=AAAA&name=argo-node1.example.com")
        printf '{"success":true,"result":[]}\n'
        ;;
      "GET /zones/zone123/dns_records?type=CNAME&name=argo-node1.example.com")
        printf '{"success":true,"result":[]}\n'
        ;;
      "POST /zones/zone123/dns_records")
        printf '{"success":true,"result":{"id":"cname-1"}}\n'
        ;;
      *)
        printf '{"success":false,"errors":[{"code":999,"message":"unexpected %s %s"}]}\n' "$method" "$path"
        ;;
    esac
  }

  run sbcf_setup_argo
  [ "$status" -eq 0 ]
  grep -Fq '"service":"https://127.0.0.1:8443"' "$ARGO_API_LOG"
  grep -Fq '"originServerName":"node1.example.com"' "$ARGO_API_LOG"
  grep -Fq '"noTLSVerify":true' "$ARGO_API_LOG"
  grep -Fq '"type":"CNAME","name":"argo-node1.example.com","content":"tun-uuid-999.cfargotunnel.com","ttl":1,"proxied":true' "$ARGO_API_LOG"
  grep -Fq 'svc-token=eyJ0dW5uZWwiOiJ0b2tlbiJ9' "$ARGO_SVC_LOG"

  [ -s "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt" ]
  local link b64 decoded
  link="$(cat "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt")"
  [[ "$link" == vmess://* ]]
  b64="${link#vmess://}"
  decoded="$(printf '%s' "$b64" | base64 -d)"
  [ "$(jq -r '.add' <<<"$decoded")" = "cloudflare-ech.com" ]
  [ "$(jq -r '.port' <<<"$decoded")" = "443" ]
  [ "$(jq -r '.host' <<<"$decoded")" = "argo-node1.example.com" ]
  [ "$(jq -r '.sni' <<<"$decoded")" = "argo-node1.example.com" ]
  [ "$(jq -r '.tls' <<<"$decoded")" = "tls" ]
  [ "$(jq -r '.id' <<<"$decoded")" = "11111111-2222-3333-4444-555555555555" ]
  [ "$(jq -r '.path' <<<"$decoded")" = "11111111-vm" ]
  grep -Fxq "$link" "$SBCF_SB_DIR/jhdy.txt"
}

@test "sbcf_setup_argo skips gracefully in auto mode when token lacks tunnel permission, but fails under --argo" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="dns-only-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_CF_ZONE_ID="zone123"
  SBCF_CF_ZONE_NAME="example.com"
  printf '{"inbounds":[{},{"listen_port":8443}]}\n' > "$SBCF_SB_DIR/sb.json"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() { printf '{"success":false,"errors":[{"code":10000,"message":"Authentication error"}]}\n'; }

  SBCF_ARGO="auto"
  run sbcf_setup_argo
  [ "$status" -eq 0 ]
  [[ "$output" == *"Cloudflare Tunnel"* ]]
  [ ! -e "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt" ]

  SBCF_ARGO="true"
  run sbcf_setup_argo
  [ "$status" -ne 0 ]
}

@test "sbcf_validate_inputs validates --reality-port and --hy2-port ranges" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="valid_token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_REALITY_PORT="443"
  SBCF_HY2_PORT="443"
  run sbcf_validate_inputs
  [ "$status" -eq 0 ]

  SBCF_REALITY_PORT="0443"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"--reality-port"* ]]

  SBCF_REALITY_PORT="443"
  SBCF_HY2_PORT="70000"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"--hy2-port"* ]]
}

@test "expect fresh-install driver uses custom port mode when --reality-port and --hy2-port are set" {
  command -v expect >/dev/null 2>&1 || skip "expect not installed"

  MOCK_SB="$BATS_TEST_TMPDIR/mock-sb-ports.sh"
  ANSWERS_LOG="$BATS_TEST_TMPDIR/port-answers.log"
  cat > "$MOCK_SB" <<EOF
#!/usr/bin/env bash
set -euo pipefail
read -r -p "请输入数字【0-16】:" a0
printf 'menu=%s\n' "\$a0" >> "$ANSWERS_LOG"
printf '是否开放端口，关闭防火墙？\n'
read -r -p "请选择【1-2】：" a1
printf 'use_fw=%s\n' "\$a1" >> "$ANSWERS_LOG"
printf '使用哪个内核版本？\n'
read -r -p "请选择【1-2】：" a2
printf '是否使用 node1.example.com 域名IP证书？\n'
read -r -p "请选择【1-2】：" a3
printf '三、设置各个协议端口\n'
read -r -p "请输入【1-2】：" a4
printf 'port_mode=%s\n' "\$a4" >> "$ANSWERS_LOG"
if [[ "\$a4" == "2" ]]; then
  read -r -p "设置Vless-reality端口 (回车跳过为10000-65535之间的随机端口)：" p_vl
  read -r -p "设置Vmess-ws端口 (回车跳过为10000-65535之间的随机端口)：" p_vm
  read -r -p "设置Hysteria2主端口 (回车跳过为10000-65535之间的随机端口)：" p_hy2
  read -r -p "设置Tuic5主端口 (回车跳过为10000-65535之间的随机端口)：" p_tu5
  read -r -p "设置Anytls主端口，最新内核时可用 (回车跳过为10000-65535之间的随机端口)：" p_an
  printf 'vl=%s vm=%s hy2=%s tu5=%s an=%s\n' "\$p_vl" "\$p_vm" "\$p_hy2" "\$p_tu5" "\$p_an" >> "$ANSWERS_LOG"
fi
EOF
  chmod +x "$MOCK_SB"

  SBCF_DOMAIN="node1.example.com"
  SBCF_DNS_TYPE="A"
  SBCF_VMESS_TLS="true"
  SBCF_REALITY_PORT="443"
  SBCF_HY2_PORT="443"

  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 1; }
  # shellcheck disable=SC2317,SC2329
  curl() {
    local out=""
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "-o" ]]; then out="$2"; shift 2; else shift; fi
    done
    cp "$MOCK_SB" "$out"
  }

  run sbcf_run_sb_fresh
  [ "$status" -eq 0 ]
  grep -Fxq 'port_mode=2' "$ANSWERS_LOG"
  grep -Fxq 'vl=443 vm=8443 hy2=443 tu5= an=' "$ANSWERS_LOG"
}

@test "sbcf_patch_sb_inbound_port updates listen_port without shifting line numbers" {
  cat > "$SBCF_SB_DIR/sb.json" <<'EOF'
{
  "inbounds": [
    {
      "tag": "vless-sb",
      "listen_port": 12345
    },
    {
      "tag": "hy2-sb",
      "listen_port": 23456
    }
  ]
}
EOF
  cp "$SBCF_SB_DIR/sb.json" "$SBCF_SB_DIR/sb11.json"
  local before_lines after_lines
  before_lines="$(wc -l < "$SBCF_SB_DIR/sb.json")"

  sbcf_patch_sb_inbound_port "vless-sb" "443"
  sbcf_patch_sb_inbound_port "hy2-sb" "443"

  after_lines="$(wc -l < "$SBCF_SB_DIR/sb.json")"
  [ "$before_lines" -eq "$after_lines" ]
  [ "$(jq -r '.inbounds[0].listen_port' "$SBCF_SB_DIR/sb.json")" = "443" ]
  [ "$(jq -r '.inbounds[1].listen_port' "$SBCF_SB_DIR/sb.json")" = "443" ]
  [ "$(jq -r '.inbounds[0].listen_port' "$SBCF_SB_DIR/sb11.json")" = "443" ]
  [ "$(jq -r '.inbounds[1].listen_port' "$SBCF_SB_DIR/sb11.json")" = "443" ]
}

@test "sbcf_validate_ssh_pubkey accepts valid OpenSSH keys and rejects invalid ones" {
  run sbcf_validate_ssh_pubkey "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILDvBopJGV/QStCDi5tnslttHBxy7YBs38QoTWMULmnC ops@host"
  [ "$status" -eq 0 ]

  run sbcf_validate_ssh_pubkey "not-a-valid-key"
  [ "$status" -ne 0 ]
  [[ "$output" == *"格式无效"* ]]
}

@test "sbcf_setup_ssh_key_auth installs pubkey, writes hardening conf, reloads sshd, and supports rollback" {
  SBCF_SSH_DIR="$BATS_TEST_TMPDIR/root-ssh"
  SBCF_SSHD_CONFIG="$BATS_TEST_TMPDIR/sshd_config"
  SBCF_SSHD_CONFIG_DIR="$BATS_TEST_TMPDIR/sshd_config.d"
  SBCF_SSHD_HARDENING_CONF="$SBCF_SSHD_CONFIG_DIR/00-hardening.conf"
  SBCF_SSH_PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILDvBopJGV/QStCDi5tnslttHBxy7YBs38QoTWMULmnC"
  SBCF_SSH_KEEP_PASSWORD="false"
  RELOAD_LOG="$BATS_TEST_TMPDIR/reload.log"

  # shellcheck disable=SC2317,SC2329
  sshd() {
    case "${1:-}" in
      -t) return 0 ;;
      -T) printf 'pubkeyauthentication yes\npasswordauthentication no\n' ;;
    esac
  }
  # shellcheck disable=SC2317,SC2329
  sbcf_reload_sshd() { printf 'reloaded\n' >> "$RELOAD_LOG"; return 0; }

  run sbcf_setup_ssh_key_auth
  [ "$status" -eq 0 ]
  grep -Fxq "$SBCF_SSH_PUBKEY" "$SBCF_SSH_DIR/authorized_keys"
  grep -Fxq "PasswordAuthentication no" "$SBCF_SSHD_HARDENING_CONF"
  grep -Fxq "AuthenticationMethods publickey" "$SBCF_SSHD_HARDENING_CONF"
  [ "$(wc -l < "$RELOAD_LOG")" -eq 1 ]

  # Idempotent second run does not duplicate authorized_keys entry
  run sbcf_setup_ssh_key_auth
  [ "$status" -eq 0 ]
  [ "$(grep -Fxc "$SBCF_SSH_PUBKEY" "$SBCF_SSH_DIR/authorized_keys")" -eq 1 ]

  # Rollback removes newly created hardening conf when sshd -t fails
  rm -f "$SBCF_SSHD_HARDENING_CONF"
  # shellcheck disable=SC2317,SC2329
  sshd() { return 1; }
  run sbcf_setup_ssh_key_auth
  [ "$status" -ne 0 ]
  [ ! -e "$SBCF_SSHD_HARDENING_CONF" ]
  [[ "$output" == *"回滚"* ]]
}

@test "sbcf_setup_ssh_key_auth with --ssh-keep-password writes key without touching sshd_config.d" {
  SBCF_SSH_DIR="$BATS_TEST_TMPDIR/root-ssh-keep"
  SBCF_SSHD_CONFIG_DIR="$BATS_TEST_TMPDIR/sshd_config_keep.d"
  SBCF_SSHD_HARDENING_CONF="$SBCF_SSHD_CONFIG_DIR/00-hardening.conf"
  SBCF_SSH_PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILDvBopJGV/QStCDi5tnslttHBxy7YBs38QoTWMULmnC"
  SBCF_SSH_KEEP_PASSWORD="true"

  run sbcf_setup_ssh_key_auth
  [ "$status" -eq 0 ]
  grep -Fxq "$SBCF_SSH_PUBKEY" "$SBCF_SSH_DIR/authorized_keys"
  [ ! -e "$SBCF_SSHD_HARDENING_CONF" ]
}

@test "sbcf_setup_ufw allows detected SSH port, sb.json node ports, and extra ports without resetting UFW" {
  SBCF_UFW="true"
  SBCF_UFW_EXTRA_PORTS="2096,8080/tcp"
  UFW_LOG="$BATS_TEST_TMPDIR/ufw.log"

  cat > "$SBCF_SB_DIR/sb.json" <<'EOF'
{
  "inbounds": [
    { "tag": "vless-sb", "listen_port": 443 },
    { "tag": "vmess-sb", "listen_port": 8443 },
    { "tag": "hy2-sb", "listen_port": 443 },
    { "tag": "tuic5-sb", "listen_port": 34430 },
    { "tag": "anytls-sb", "listen_port": 44430 }
  ]
}
EOF

  # shellcheck disable=SC2317,SC2329
  sshd() { printf 'port 2222\n'; }
  # shellcheck disable=SC2317,SC2329
  ufw() { printf '%s\n' "$*" >> "$UFW_LOG"; return 0; }

  run sbcf_setup_ufw
  [ "$status" -eq 0 ]
  ! grep -Fq "reset" "$UFW_LOG"
  grep -Fxq "allow 2222/tcp" "$UFW_LOG"
  grep -Fxq "allow 443/tcp" "$UFW_LOG"
  grep -Fxq "allow 8443/tcp" "$UFW_LOG"
  grep -Fxq "allow 443/udp" "$UFW_LOG"
  grep -Fxq "allow 34430/udp" "$UFW_LOG"
  grep -Fxq "allow 44430/tcp" "$UFW_LOG"
  grep -Fxq "allow 2096/tcp" "$UFW_LOG"
  grep -Fxq "allow 8080/tcp" "$UFW_LOG"
  grep -Fxq "default deny incoming" "$UFW_LOG"
  grep -Fxq -- "--force enable" "$UFW_LOG"
}
