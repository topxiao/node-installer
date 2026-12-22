#!/usr/bin/env bats

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export SBCF_SB_DIR="$BATS_TEST_TMPDIR/sb-cf"
  export SBCF_CERT_DIR="$BATS_TEST_TMPDIR/sb-cf/cert"
  export SBCF_ACME_HOME="$BATS_TEST_TMPDIR/acme"
  export SBCF_SINGBOX_BIN="$BATS_TEST_TMPDIR/sb-cf/sing-box"
  export SBCF_CLOUDFLARED_BIN="$BATS_TEST_TMPDIR/sb-cf/cloudflared"
  export SBCF_MANAGER_BIN="$BATS_TEST_TMPDIR/bin/sb-cf"
  export SBCF_SYSCTL_FILE="$BATS_TEST_TMPDIR/sysctl.d/99-sbcf-optimize.conf"
  export SBCF_JOURNALD_CONF="$BATS_TEST_TMPDIR/journald.conf.d/99-sbcf.conf"
  export SBCF_GAI_CONF="$BATS_TEST_TMPDIR/gai.conf"
  export SBCF_SWAP_FILE="$BATS_TEST_TMPDIR/swapfile"
  export SBCF_FSTAB_FILE="$BATS_TEST_TMPDIR/fstab"
  export SBCF_SINGBOX_SERVICE_FILE="$BATS_TEST_TMPDIR/systemd/sing-box.service"
  export SBCF_SINGBOX_OPENRC_FILE="$BATS_TEST_TMPDIR/init.d/sing-box"
  export SBCF_ARGO_SERVICE_FILE="$BATS_TEST_TMPDIR/systemd/argo.service"
  export SBCF_ARGO_OPENRC_FILE="$BATS_TEST_TMPDIR/init.d/argo"
  export SBCF_FAIL2BAN_JAIL_FILE="$BATS_TEST_TMPDIR/fail2ban/jail.d/99-sbcf-sshd.local"
  export SBCF_ARGO_ENV_FILE="$BATS_TEST_TMPDIR/sb-cf/argo.env"
  export SBCF_STATE_FILE="$BATS_TEST_TMPDIR/sb-cf/state.json"
  export SBCF_LOG_FILE="$BATS_TEST_TMPDIR/sb-cf.log"
  mkdir -p "$SBCF_CERT_DIR" "$SBCF_ACME_HOME" "$SBCF_SB_DIR" "$(dirname "$SBCF_MANAGER_BIN")"
  touch "$SBCF_FSTAB_FILE"

  # shellcheck source=/dev/null
  source "$PROJECT_ROOT/sb-cf.sh"
}

create_mock_singbox_bin() {
  cat > "$SBCF_SINGBOX_BIN" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  version)
    printf 'sing-box version 1.14.10\n'
    ;;
  generate)
    case "${2:-}" in
      uuid)
        printf '%s\n' "${MOCK_SB_UUID:-11111111-2222-4333-8444-555555555555}"
        ;;
      reality-keypair)
        printf 'PrivateKey: %s\nPublicKey: %s\n' \
          "${MOCK_SB_PVK:-mock_private_key_1234567890abcdef}" \
          "${MOCK_SB_PBK:-mock_public_key_1234567890abcdef}"
        ;;
      rand)
        printf '%s\n' "${MOCK_SB_SID:-a1b2c3d4}"
        ;;
    esac
    ;;
  check)
    cfg=""
    shift
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "-c" ]]; then cfg="$2"; shift 2; else shift; fi
    done
    jq -e '.inbounds | length == 5' "$cfg" >/dev/null
    ;;
esac
EOF
  chmod 0755 "$SBCF_SINGBOX_BIN"
}

@test "sb-cf.sh --help succeeds via file and stdin and only contacts official upstream endpoints" {
  run bash "$PROJECT_ROOT/sb-cf.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--cf-account-id"* ]]
  [[ "$output" == *"--cf-token"* ]]
  [[ "$output" == *"--domain"* ]]
  [[ "$output" == *"--status"* ]]
  [[ "$output" == *"--rotate-uuid"* ]]
  [[ "$output" == *"--uninstall"* ]]

  run bash -s -- --help < "$PROJECT_ROOT/sb-cf.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sb-cf.sh"* ]]

  ! grep -Eq 'raw\.githubusercontent\.com|expect[[:space:]]*<<|--insecure|iptables[[:space:]]+-F|apache2' "$PROJECT_ROOT/sb-cf.sh"
  local url
  while IFS= read -r url; do
    [[ "$url" =~ ^https://(api\.github\.com/repos/SagerNet/sing-box|github\.com/SagerNet/sing-box|github\.com/cloudflare/cloudflared|get\.acme\.sh|api\.cloudflare\.com|api6?\.ipify\.org|icanhazip\.com|ifconfig\.me|www\.gstatic\.com|127\.0\.0\.1) ]]
  done < <(grep -Eo 'https://[A-Za-z0-9._/-]+' "$PROJECT_ROOT/sb-cf.sh")
}

@test "domain normalization and validation handle uppercase URLs, wildcards, and invalid inputs" {
  [ "$(sbcf_normalize_domain '  HTTPS://Node1.Example.COM/path  ')" = "node1.example.com" ]
  [ "$(sbcf_normalize_domain 'HTTP://Sub.Example.COM.')" = "sub.example.com" ]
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

@test "Cloudflare DNS automation aborts if a conflicting CNAME exists and warns on opposite-family proxied record" {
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

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    case "$1 $2" in
      "GET /zones?name=node1.example.com&"*) printf '{"success":true,"result":[]}\n' ;;
      "GET /zones?name=example.com&"*) printf '{"success":true,"result":[{"id":"zone123"}]}\n' ;;
      "GET /zones/zone123/dns_records?type=CNAME&"*) printf '{"success":true,"result":[]}\n' ;;
      "GET /zones/zone123/dns_records?type=AAAA&"*) printf '{"success":true,"result":[{"id":"r6","content":"2001:db8::1","proxied":true}]}\n' ;;
      "GET /zones/zone123/dns_records?type=A&"*) printf '{"success":true,"result":[{"id":"r4","content":"203.0.113.10","proxied":false,"ttl":1}]}\n' ;;
      *) printf '{"success":false}\n' ;;
    esac
  }

  run sbcf_cf_ensure_dns
  [ "$status" -eq 0 ]
  [[ "$output" == *"小黄云"* ]]
  [[ "$output" == *"AAAA"* ]]
}

@test "sbcf_issue_cert issues and installs certificate into SBCF_CERT_DIR with 0600 private key" {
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
  [ "$(cat "$SBCF_CERT_DIR/domain.txt")" = "node1.example.com" ]
  [ -s "$SBCF_CERT_DIR/cert.crt" ]
  [ -s "$SBCF_CERT_DIR/private.key" ]
  grep -Fq -- '--issue --dns dns_cf -d node1.example.com -k ec-384 --server letsencrypt' "$ACME_LOG"
  grep -Fq 'CF_Account_ID=0123456789abcdef0123456789abcdef' "$ACME_LOG"
  grep -Fq 'CF_Token=test-secret-token' "$ACME_LOG"
}

@test "sbcf_install_sing_box downloads official archive, verifies SHA-256 digest, and rejects tampered tarball" {
  SBCF_SINGBOX_VERSION=""
  SBCF_UPDATE_SINGBOX="true"
  rm -f "$SBCF_SINGBOX_BIN"

  local arch pkg_dir good_sha
  arch="$(sbcf_singbox_arch)"
  pkg_dir="$BATS_TEST_TMPDIR/pkg/sing-box-1.14.10-linux-${arch}"
  mkdir -p "$pkg_dir"
  cat > "$pkg_dir/sing-box" <<'EOF'
#!/usr/bin/env bash
printf 'sing-box version 1.14.10\n'
EOF
  chmod 0755 "$pkg_dir/sing-box"
  MOCK_TARBALL="$BATS_TEST_TMPDIR/mock-sb.tar.gz"
  tar -czf "$MOCK_TARBALL" -C "$BATS_TEST_TMPDIR/pkg" "sing-box-1.14.10-linux-${arch}"
  good_sha="$(sbcf_sha256_file "$MOCK_TARBALL")"

  # shellcheck disable=SC2317,SC2329
  sbcf_resolve_singbox_release() {
    printf '1.14.10|%s\n' "$EXPECTED_TEST_SHA"
  }
  # shellcheck disable=SC2317,SC2329
  curl() {
    local out=""
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == "-o" ]]; then out="$2"; shift 2; else shift; fi
    done
    cp "$MOCK_TARBALL" "$out"
  }

  EXPECTED_TEST_SHA="0000000000000000000000000000000000000000000000000000000000000000"
  run sbcf_install_sing_box
  [ "$status" -ne 0 ]
  [[ "$output" == *"SHA-256 校验失败"* ]]
  [ ! -x "$SBCF_SINGBOX_BIN" ]

  EXPECTED_TEST_SHA="$good_sha"
  run sbcf_install_sing_box
  [ "$status" -eq 0 ]
  [ -x "$SBCF_SINGBOX_BIN" ]
  [ "$(sbcf_installed_singbox_version)" = "1.14.10" ]
}

@test "native sbcf_deploy_or_update_sb generates 5-protocol config.json, links, mihomo.yaml, sing-box-client.json, and preserves state on re-run" {
  create_mock_singbox_bin
  printf 'CERT\n' > "$SBCF_CERT_DIR/cert.crt"
  printf 'KEY\n' > "$SBCF_CERT_DIR/private.key"

  SBCF_DOMAIN="node1.example.com"
  SBCF_DNS_TYPE="A"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_VMESS_TLS="true"
  SBCF_REALITY_PORT="443"
  SBCF_HY2_PORT="443"
  SBCF_REALITY_SNI="www.intel.com"
  SBCF_KEEP_FIREWALL="true"

  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 1; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_singbox_service() { touch "$BATS_TEST_TMPDIR/svc-installed"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_service_is_active() { return 0; }

  sbcf_deploy_or_update_sb

  [ -f "$BATS_TEST_TMPDIR/svc-installed" ]
  [ -s "$SBCF_SB_DIR/config.json" ]
  [ -s "$SBCF_SB_DIR/public.key" ]
  [ -s "$SBCF_SB_DIR/vless-reality.txt" ]
  [ -s "$SBCF_SB_DIR/vmess-ws-tls.txt" ]
  [ -s "$SBCF_SB_DIR/hysteria2.txt" ]
  [ -s "$SBCF_SB_DIR/tuic5.txt" ]
  [ -s "$SBCF_SB_DIR/anytls.txt" ]
  [ -s "$SBCF_SB_DIR/links.txt" ]
  [ -s "$SBCF_SB_DIR/mihomo.yaml" ]
  [ -s "$SBCF_SB_DIR/sing-box-client.json" ]
  [ -s "$SBCF_STATE_FILE" ]

  [ "$(sbcf_sb_inbound_field vless '.listen_port')" = "443" ]
  [ "$(sbcf_sb_inbound_field hysteria2 '.listen_port')" = "443" ]
  [ "$(sbcf_sb_inbound_field vless '.tls.server_name')" = "www.intel.com" ]
  [ "$(sbcf_sb_inbound_field vmess '.tls.enabled')" = "true" ]
  [ "$(sbcf_sb_inbound_field vmess '.tls.server_name')" = "node1.example.com" ]
  [ "$(jq -r '.route.default_domain_resolver' "$SBCF_SB_DIR/sing-box-client.json")" = "dns-direct" ]

  local first_uuid first_tu5_port
  first_uuid="$(sbcf_sb_inbound_field vless '.users[0].uuid')"
  first_tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"

  # Re-run with new domain and --vmess-no-tls: must preserve UUID, custom SNI, and ports without rotating credentials
  export MOCK_SB_UUID="99999999-8888-4777-8666-555555555555"
  SBCF_DOMAIN="node2.example.com"
  SBCF_VMESS_TLS="false"
  SBCF_REALITY_SNI=""
  sbcf_deploy_or_update_sb

  [ "$(sbcf_sb_inbound_field vless '.users[0].uuid')" = "$first_uuid" ]
  [ "$(sbcf_sb_inbound_field tuic '.listen_port')" = "$first_tu5_port" ]
  [ "$(sbcf_sb_inbound_field vless '.tls.server_name')" = "www.intel.com" ]
  [ "$(sbcf_sb_inbound_field vmess '.tls.enabled')" = "false" ]
  [ "$(sbcf_sb_inbound_field hysteria2 '.tls.server_name')" = "node2.example.com" ]
  [ -s "$SBCF_SB_DIR/vmess-ws.txt" ]
  [ ! -e "$SBCF_SB_DIR/vmess-ws-tls.txt" ]
  grep -Fq "@node2.example.com:" "$SBCF_SB_DIR/hysteria2.txt"

  # Explicit --rotate-uuid rotates credentials while preserving ports
  SBCF_ROTATE_UUID="true"
  sbcf_deploy_or_update_sb
  [ "$(sbcf_sb_inbound_field vless '.users[0].uuid')" = "99999999-8888-4777-8666-555555555555" ]
  [ "$(sbcf_sb_inbound_field tuic '.listen_port')" = "$first_tu5_port" ]
}

@test "summary, --status, and --uninstall lifecycle work end-to-end without Cloudflare credentials" {
  create_mock_singbox_bin
  printf 'CERT\n' > "$SBCF_CERT_DIR/cert.crt"
  printf 'KEY\n' > "$SBCF_CERT_DIR/private.key"

  SBCF_DOMAIN="node1.example.com"
  SBCF_DNS_TYPE="A"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_VMESS_TLS="true"
  SBCF_KEEP_FIREWALL="true"

  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_singbox_service() { mkdir -p "$(dirname "$SBCF_SINGBOX_SERVICE_FILE")" && touch "$SBCF_SINGBOX_SERVICE_FILE"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_service_is_active() { return 0; }

  # Simulate free ports during allocation, then listening during summary
  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 1; }
  sbcf_deploy_or_update_sb

  # Clear in-memory variables to verify --status loads from state.json + config.json
  SBCF_DOMAIN=""
  SBCF_TARGET_IP=""
  SBCF_DNS_TYPE=""
  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 0; }

  run sbcf_run_status
  [ "$status" -eq 0 ]
  [[ "$output" == *"五协议节点汇总"* ]]
  [[ "$output" == *"node1.example.com (A -> 203.0.113.10"* ]]
  [[ "$output" == *"(监听中)"* ]]
  [[ "$output" == *"全部聚合链接（可直接整段复制）"* ]]

  # Test uninstall removes /etc/sb-cf and unit file while keeping acme.sh untouched
  touch "$SBCF_ACME_HOME/keep-me"
  # shellcheck disable=SC2317,SC2329
  sbcf_require_root() { return 0; }
  # shellcheck disable=SC2317,SC2329
  systemctl() { return 0; }

  run sbcf_run_uninstall
  [ "$status" -eq 0 ]
  [ ! -e "$SBCF_SB_DIR" ]
  [ ! -e "$SBCF_SINGBOX_SERVICE_FILE" ]
  [ -f "$SBCF_ACME_HOME/keep-me" ]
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

  sbcf_optimize_ipv4_prefer
  [ "$(grep -c 'precedence ::ffff:0:0/96  100' "$SBCF_GAI_CONF")" -eq 1 ]

  rm -f "$SBCF_GAI_CONF"
  SBCF_VPS_IPV4=""
  run sbcf_optimize_ipv4_prefer
  [ "$status" -eq 0 ]
  [ ! -e "$SBCF_GAI_CONF" ]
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

@test "sbcf_validate_inputs checks port ranges, allows Reality TCP 443 + Hy2 UDP 443, and rejects TCP-TCP port collisions" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="valid_token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_REALITY_PORT="443"
  SBCF_HY2_PORT="443"
  run sbcf_validate_inputs
  [ "$status" -eq 0 ]

  SBCF_VMESS_PORT="443"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"同为 TCP 协议"* ]]

  SBCF_VMESS_PORT=""
  SBCF_TUIC_PORT="443"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"同为 UDP 协议"* ]]

  SBCF_TUIC_PORT=""
  SBCF_REALITY_PORT="0443"
  run sbcf_validate_inputs
  [ "$status" -ne 0 ]
  [[ "$output" == *"--reality-port"* ]]
}

@test "sbcf_setup_argo creates fixed tunnel, updates 6-node mihomo.yaml and sing-box-client.json, and cleans up under --no-argo" {
  create_mock_singbox_bin
  printf 'CERT\n' > "$SBCF_CERT_DIR/cert.crt"
  printf 'KEY\n' > "$SBCF_CERT_DIR/private.key"

  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="test-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_TARGET_IP="203.0.113.10"
  SBCF_DNS_TYPE="A"
  SBCF_CF_ZONE_ID="zone123"
  SBCF_CF_ZONE_NAME="example.com"
  SBCF_ARGO="true"
  SBCF_ARGO_DOMAIN=""
  SBCF_ARGO_CDN_HOST="cloudflare-ech.com"
  SBCF_KEEP_FIREWALL="true"
  ARGO_API_LOG="$BATS_TEST_TMPDIR/argo-api.log"

  # shellcheck disable=SC2317,SC2329
  sbcf_port_is_listening() { return 1; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_singbox_service() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sbcf_service_is_active() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_cloudflared() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sbcf_install_argo_service() { printf 'TUNNEL_TOKEN=%s\n' "$1" > "$SBCF_ARGO_ENV_FILE"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_stop_argo_service() { touch "$BATS_TEST_TMPDIR/argo-stopped"; }
  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() {
    local method="$1" path="$2" body="${3:-}"
    printf '%s %s %s\n' "$method" "$path" "$body" >> "$ARGO_API_LOG"
    case "$method $path" in
      "GET /accounts/${CF_ACCOUNT_ID}/cfd_tunnel?name=sbcf-argo-node1-example-com&is_deleted=false")
        printf '{"success":true,"result":[]}\n' ;;
      "POST /accounts/${CF_ACCOUNT_ID}/cfd_tunnel")
        printf '{"success":true,"result":{"id":"tun-uuid-999"}}\n' ;;
      "GET /accounts/${CF_ACCOUNT_ID}/cfd_tunnel/tun-uuid-999/token")
        printf '{"success":true,"result":"eyJ0dW5uZWwiOiJ0b2tlbiJ9"}\n' ;;
      "PUT /accounts/${CF_ACCOUNT_ID}/cfd_tunnel/tun-uuid-999/configurations")
        printf '{"success":true,"result":{}}\n' ;;
      "GET /zones/zone123/dns_records?type=A&"*|"GET /zones/zone123/dns_records?type=AAAA&"*|"GET /zones/zone123/dns_records?type=CNAME&"*)
        printf '{"success":true,"result":[]}\n' ;;
      "POST /zones/zone123/dns_records")
        printf '{"success":true,"result":{"id":"cname-1"}}\n' ;;
      *)
        printf '{"success":false}\n' ;;
    esac
  }

  sbcf_deploy_or_update_sb
  sbcf_setup_argo

  grep -Fq '"originServerName":"node1.example.com"' "$ARGO_API_LOG"
  grep -Fq '"noTLSVerify":true' "$ARGO_API_LOG"
  grep -Fq '"type":"CNAME","name":"argo-node1.example.com","content":"tun-uuid-999.cfargotunnel.com","ttl":1,"proxied":true' "$ARGO_API_LOG"

  [ -s "$SBCF_SB_DIR/vmess-ws-argo.txt" ]
  [ "$(wc -l < "$SBCF_SB_DIR/links.txt" | tr -d ' ')" -eq 6 ]
  grep -Fq "argo-node1.example.com" "$SBCF_SB_DIR/mihomo.yaml"
  [ "$(jq -r '[.outbounds[] | select(.tag | startswith("vm-argo-"))] | length' "$SBCF_SB_DIR/sing-box-client.json")" -eq 1 ]

  # Switch to --no-argo and verify 6th node is removed from links, mihomo.yaml, sing-box-client.json, and summary
  SBCF_ARGO="false"
  sbcf_setup_argo
  [ -f "$BATS_TEST_TMPDIR/argo-stopped" ]
  [ ! -e "$SBCF_SB_DIR/vmess-ws-argo.txt" ]
  [ "$(wc -l < "$SBCF_SB_DIR/links.txt" | tr -d ' ')" -eq 5 ]
  ! grep -Fq "argo-node1.example.com" "$SBCF_SB_DIR/mihomo.yaml"
  [ "$(jq -r '[.outbounds[] | select(.tag | startswith("vm-argo-"))] | length' "$SBCF_SB_DIR/sing-box-client.json")" -eq 0 ]
}

@test "sbcf_setup_argo skips gracefully in auto mode when token lacks tunnel permission, but fails under --argo" {
  CF_ACCOUNT_ID="0123456789abcdef0123456789abcdef"
  CF_API_TOKEN="dns-only-token"
  SBCF_DOMAIN="node1.example.com"
  SBCF_CF_ZONE_ID="zone123"
  SBCF_CF_ZONE_NAME="example.com"
  printf '{"inbounds":[{"type":"vless","users":[{"uuid":"u1"}]},{"type":"vmess","listen_port":8443,"transport":{"path":"/u1-vm"}}]}\n' > "$SBCF_SB_DIR/config.json"

  # shellcheck disable=SC2317,SC2329
  sbcf_cf_api() { printf '{"success":false,"errors":[{"code":10000,"message":"Authentication error"}]}\n'; }

  SBCF_ARGO="auto"
  run sbcf_setup_argo
  [ "$status" -eq 0 ]
  [[ "$output" == *"Cloudflare Tunnel"* ]]
  [ ! -e "$SBCF_SB_DIR/vmess-ws-argo.txt" ]

  SBCF_ARGO="true"
  run sbcf_setup_argo
  [ "$status" -ne 0 ]
}

@test "sbcf_setup_ssh_key_auth installs pubkey, writes hardening conf, reloads sshd, and prevents root lockout" {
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
  [ "$(wc -l < "$RELOAD_LOG" | tr -d ' ')" -eq 1 ]

  # Prevent lockout when PermitRootLogin=no overrides drop-in
  rm -f "$SBCF_SSHD_HARDENING_CONF" "$RELOAD_LOG"
  # shellcheck disable=SC2317,SC2329
  sshd() {
    case "${1:-}" in
      -t) return 0 ;;
      -T) printf 'pubkeyauthentication yes\npermitrootlogin no\npasswordauthentication no\n' ;;
    esac
  }
  run sbcf_setup_ssh_key_auth
  [ "$status" -ne 0 ]
  [[ "$output" == *"PermitRootLogin=no"* ]]
  [ ! -e "$SBCF_SSHD_HARDENING_CONF" ]
  [ ! -e "$RELOAD_LOG" ]
}

@test "sbcf_setup_fail2ban binds detected SSH port, enables systemd backend without auth.log, and checks active status" {
  SBCF_FAIL2BAN="true"
  SBCF_AUTH_LOG_FILE="$BATS_TEST_TMPDIR/nonexistent-auth.log"
  SBCF_SECURE_LOG_FILE="$BATS_TEST_TMPDIR/nonexistent-secure.log"

  # shellcheck disable=SC2317,SC2329
  command() {
    if [[ "${1:-}" == "-v" ]]; then
      case "${2:-}" in
        fail2ban-client|systemctl|sshd) return 0 ;;
        apk) return 1 ;;
      esac
    fi
    builtin command "$@"
  }
  # shellcheck disable=SC2317,SC2329
  sshd() { printf 'port 2222\n'; }
  # shellcheck disable=SC2317,SC2329
  systemctl() { return 0; }

  SBCF_OPT_SUMMARY=""
  sbcf_setup_fail2ban
  grep -Fxq 'port = 2222' "$SBCF_FAIL2BAN_JAIL_FILE"
  grep -Fxq 'backend = systemd' "$SBCF_FAIL2BAN_JAIL_FILE"
  [[ "$SBCF_OPT_SUMMARY" == *"fail2ban "* ]]
}

@test "sbcf_setup_ufw and sbcf_preflight_ufw enforce port rules and reject unsupported OS cleanly" {
  SBCF_UFW="true"
  SBCF_UFW_EXTRA_PORTS="2096,8080/tcp"
  UFW_LOG="$BATS_TEST_TMPDIR/ufw.log"

  cat > "$SBCF_SB_DIR/config.json" <<'EOF'
{
  "inbounds": [
    { "type": "vless", "listen_port": 443 },
    { "type": "vmess", "listen_port": 8443 },
    { "type": "hysteria2", "listen_port": 443 },
    { "type": "tuic", "listen_port": 34430 },
    { "type": "anytls", "listen_port": 44430 }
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

  unset -f ufw
  # shellcheck disable=SC2317,SC2329
  command() {
    if [[ "${1:-}" == "-v" && ( "${2:-}" == "ufw" || "${2:-}" == "apt-get" ) ]]; then
      return 1
    fi
    builtin command "$@"
  }
  run sbcf_preflight_ufw
  [ "$status" -ne 0 ]
  [[ "$output" == *"不支持 --ufw"* ]]
}

@test "sbcf_preflight_singbox_service guards against overwriting unrelated sing-box.service" {
  mkdir -p "$(dirname "$SBCF_SINGBOX_SERVICE_FILE")"
  printf 'ExecStart=/usr/bin/sing-box run -c /etc/sing-box/config.json\n' > "$SBCF_SINGBOX_SERVICE_FILE"
  run sbcf_preflight_singbox_service
  [ "$status" -ne 0 ]
  [[ "$output" == *"为避免覆盖现有服务"* ]]

  # Adopting an existing service that already manages SBCF_SB_DIR/config.json is allowed
  printf 'ExecStart=/etc/sb-cf/sing-box run -c %s/config.json\n' "$SBCF_SB_DIR" > "$SBCF_SINGBOX_SERVICE_FILE"
  run sbcf_preflight_singbox_service
  [ "$status" -eq 0 ]
}
