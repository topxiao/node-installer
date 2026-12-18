#!/usr/bin/env bash
set -euo pipefail

# Xiao Node Installer single-file distribution.
# Integrated from kittui-mobile-v0.2.0-beta.3.tar.gz.
# Upstream SHA-256:
# 185708092eb1de8107861f2b9a35ac09953d332dc17bcd245269634dd01a58e7
#
# Upstream module bodies remain in their original load order. Downstream
# identity, standalone persistence, safety hardening, and optional downstream
# transport modes are documented in UPSTREAM.md.
# --- upstream: lib/constants.sh ---
# shellcheck disable=SC2034  # retained in the generated runtime identity header
XIAO_NAME="Xiao Node Installer"
XIAO_VERSION="${XIAO_VERSION:-0.3.1}"
XIAO_ROOT="${XIAO_ROOT:-/opt/xiao}"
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
XIAO_COMMAND="/usr/local/bin/xiao"
XIAO_SYSCTL_CONFIG="${XIAO_SYSCTL_CONFIG:-/etc/sysctl.d/99-xiao-bbr.conf}"

XIAO_XRAY_SERVICE="xiao-xray.service"
XIAO_HYSTERIA_SERVICE="xiao-hysteria2.service"
XIAO_HYSTERIA_FALLBACK_SERVICE="xiao-hysteria2-fallback.service"
XIAO_HYSTERIA_HOP_SERVICE="xiao-hysteria2-hop.service"
XIAO_HYSTERIA_HOP_TABLE="xiao_hysteria_hop"
XIAO_HYSTERIA_HOP_CONFIG="$XIAO_HYSTERIA_CONFIG_DIR/hop.nft"
XIAO_XRAY_USER="xiao-xray"
XIAO_HYSTERIA_USER="xiao-hysteria"

XRAY_VERSION="${XRAY_VERSION:-v26.3.27}"
XRAY_AMD64_SHA256="23cd9af937744d97776ee35ecad4972cf4b2109d1e0fe6be9930467608f7c8ae"
XRAY_ARM64_SHA256="4d30283ae614e3057f30f67cd088a42be6fdf91f8639d82cb69e48cde80413c"
HYSTERIA_VERSION="${HYSTERIA_VERSION:-app/v2.10.0}"
HYSTERIA_VERSION_URL="${HYSTERIA_VERSION_URL:-app%2Fv2.10.0}"
HYSTERIA_AMD64_SHA256="04f7804159ef1d798de12a817d73aab4b9040ebe45fc62e223000c5c59e987fe"
HYSTERIA_ARM64_SHA256="8995b33085f7b07769955e23c1c53468064ebf6c408b1d7b663044556898426a"
SING_BOX_ECH_VERSION="${SING_BOX_ECH_VERSION:-1.13.12}"
SING_BOX_ECH_AMD64_SHA256="1540533adb3df24f5ad5f14b5c7ca3dbc2401b10a1c1eb278fcadcada47ec6c4"
SING_BOX_ECH_ARM64_SHA256="1ffa3b48ad6fa98f9fd810482e39bdd5b6157782ef11ce37d67bdcfd9338547a"

REALITY_TARGET_CANDIDATES="${REALITY_TARGET_CANDIDATES:-www.intel.com:443}"
REALITY_FINGERPRINT="chrome"
HYSTERIA_DEFAULT_SNI="xiao.local"
HYSTERIA_DEFAULT_MASQUERADE_URL="https://www.bing.com/"

XIAO_TESTED_MIHOMO_VERSION="${XIAO_TESTED_MIHOMO_VERSION:-v1.19.28}"
XIAO_TESTED_SING_BOX_LEGACY_VERSION="${XIAO_TESTED_SING_BOX_LEGACY_VERSION:-v1.10.7}"
XIAO_TESTED_SING_BOX_MODERN_VERSION="${XIAO_TESTED_SING_BOX_MODERN_VERSION:-v1.13.12}"

REALITY_TCP_CANDIDATES="443 8443 2083 2087 2096"
HYSTERIA_UDP_CANDIDATES="443 8443 2053 2083 2087 2096"

# --- upstream: lib/log.sh ---
xiao_now() {
  date '+%Y-%m-%d %H:%M:%S'
}

xiao_info() {
  printf '[%s] %s\n' "$(xiao_now)" "$*"
}

xiao_warn() {
  printf '[%s] 警告：%s\n' "$(xiao_now)" "$*" >&2
}

xiao_error() {
  printf '[%s] 错误：%s\n' "$(xiao_now)" "$*" >&2
}

xiao_die() {
  xiao_error "$*"
  exit 1
}

# --- upstream: lib/os.sh ---
xiao_require_root() {
  [[ "$(id -u)" == "0" ]] || xiao_die "请切换到 root 后运行，例如：bash install.sh"
}

xiao_arch() {
  local raw
  raw="$(uname -m)"
  case "$raw" in
    x86_64|amd64) printf 'amd64\n' ;;
    aarch64|arm64) printf 'arm64\n' ;;
    *) xiao_die "不支持的 CPU 架构：$raw" ;;
  esac
}

xiao_xray_asset() {
  case "$(xiao_arch)" in
    amd64) printf 'Xray-linux-64.zip\n' ;;
    arm64) printf 'Xray-linux-arm64-v8a.zip\n' ;;
  esac
}

xiao_hysteria_asset() {
  case "$(xiao_arch)" in
    amd64) printf 'hysteria-linux-amd64\n' ;;
    arm64) printf 'hysteria-linux-arm64\n' ;;
  esac
}

xiao_sing_box_ech_asset() {
  printf 'sing-box-%s-linux-%s.tar.gz\n' "$SING_BOX_ECH_VERSION" "$(xiao_arch)"
}

xiao_sing_box_ech_sha256() {
  case "$(xiao_arch)" in
    amd64) printf '%s\n' "$SING_BOX_ECH_AMD64_SHA256" ;;
    arm64) printf '%s\n' "$SING_BOX_ECH_ARM64_SHA256" ;;
  esac
}

xiao_require_supported_os() {
  [[ -r /etc/os-release ]] || xiao_die "无法读取 /etc/os-release"
  # shellcheck disable=SC1091
  source /etc/os-release
  case "${ID:-}" in
    ubuntu|debian) : ;;
    *) xiao_die "当前仅支持 Ubuntu / Debian，检测到：${ID:-unknown}" ;;
  esac
  case "${VERSION_ID:-}" in
    22.04|24.04|11|12) : ;;
    *) xiao_warn "未在 ${PRETTY_NAME:-当前系统} 上完成验证，继续前请谨慎。" ;;
  esac
}

xiao_pkg_install() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends "$@"
}

xiao_install_dependencies() {
  xiao_info "安装最小依赖：ca-certificates curl openssl jq iproute2 kmod procps tar unzip util-linux"
  xiao_pkg_install ca-certificates curl openssl jq iproute2 kmod procps tar unzip util-linux
  if apt-get install -y --no-install-recommends qrencode; then
    xiao_info "已安装可选依赖 qrencode，将生成独立二维码。"
  else
    xiao_warn "qrencode 安装失败或不可用，将跳过二维码 PNG 生成。"
  fi
}

xiao_detect_public_host() {
  local endpoint ip
  for endpoint in https://api.ipify.org https://ifconfig.me/ip https://icanhazip.com; do
    ip="$(curl -fsS --proto '=https' --tlsv1.2 --max-time 6 "$endpoint" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ -n "$ip" ]] && { xiao_is_ipv4 "$ip" || xiao_is_ipv6 "$ip"; }; then
      printf '%s\n' "$ip"
      return 0
    fi
  done
  hostname -I 2>/dev/null | awk '{print $1}'
}

# --- upstream: lib/state.sh ---
xiao_json_escape() {
  jq -Rsa . <<<"${1:-}" | tr -d '\n'
}

xiao_prepare_dirs() {
  install -d -m 0751 "$XIAO_ROOT" "$XIAO_BIN_DIR" "$XIAO_CONFIG_DIR" "$XIAO_LOG_DIR"
  install -d -m 0750 "$XIAO_XRAY_CONFIG_DIR" "$XIAO_HYSTERIA_CONFIG_DIR" "$XIAO_CERT_DIR" "$XIAO_ACME_DIR" \
    "$XIAO_XRAY_LOG_DIR" "$XIAO_HYSTERIA_LOG_DIR" "$XIAO_BACKUP_DIR"
  install -d -m 0700 "$XIAO_OUTPUT_DIR"
}

xiao_state_write_atomic() {
  local state_dir tmp
  xiao_require_managed_path "$XIAO_STATE_FILE"
  state_dir="$(dirname "$XIAO_STATE_FILE")"
  tmp="$(mktemp "$state_dir/.state.XXXXXX")"
  chmod 0600 "$tmp"
  if ! jq "$@" > "$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  mv -f -- "$tmp" "$XIAO_STATE_FILE"
}

xiao_state_migrate() {
  xiao_state_write_atomic --arg version "$XIAO_VERSION" --arg masquerade "$HYSTERIA_DEFAULT_MASQUERADE_URL" '
    .version = $version |
    .reality //= {} |
    .hysteria2 //= {} |
    (if (.reality | has("enabled")) then . else .reality.enabled = ((.reality.uuid // "") | length > 0) end) |
    (if (.hysteria2 | has("enabled")) then . else .hysteria2.enabled = ((.hysteria2.password // "") | length > 0) end) |
    .firewall.created_rules //= [] |
    .firewall.hop //= {owned:false, range:"", target_port:0} |
    .network //= {} |
    .network.bbr //= {owned:false, previous_congestion_control:"", previous_default_qdisc:""} |
    .hysteria2.cert_mode //= "self-signed" |
    .hysteria2.masquerade_url //= $masquerade |
    .hysteria2.acme //= {email:""} |
    .hysteria2.ech //= {enabled:false, public_name:"", key_path:"", config:""} |
    .hysteria2.fallback //= {enabled:false}
  ' "$XIAO_STATE_FILE" || xiao_die "state.json 迁移失败；原文件未被覆盖。"
}

xiao_state_init() {
  xiao_require_permission_scope
  xiao_require_managed_path "$XIAO_ROOT"
  xiao_prepare_dirs
  xiao_require_managed_path "$XIAO_STATE_FILE"
  if [[ ! -s "$XIAO_STATE_FILE" ]]; then
    xiao_state_write_atomic -n \
      --arg version "$XIAO_VERSION" \
      --arg root "$XIAO_ROOT" \
      '{version:$version, root:$root, created_at:now|todate, server_host:"", force_replace:false, firewall:{mode:"auto",detected:"unknown",created_rules:[]}, network:{bbr:{owned:false,previous_congestion_control:"",previous_default_qdisc:""}}, binaries:{}, services:{}, users:{created:[]}, reality:{enabled:false}, hysteria2:{enabled:false}, backups:[]}' \
      || xiao_die "初始化 state.json 失败。"
  fi
  xiao_state_migrate
  chmod 0600 "$XIAO_STATE_FILE"
}

xiao_protocol_enabled() {
  local enabled
  case "${1:-}" in
    reality)
      enabled="$(xiao_state_get '.reality.enabled')"
      [[ "$enabled" == "true" || ( -z "$enabled" && -n "$(xiao_state_get '.reality.uuid')" ) ]]
      ;;
    hysteria2)
      enabled="$(xiao_state_get '.hysteria2.enabled')"
      [[ "$enabled" == "true" || ( -z "$enabled" && -n "$(xiao_state_get '.hysteria2.password')" ) ]]
      ;;
    *) return 1 ;;
  esac
}

xiao_protocol_selected() {
  case "${XIAO_PROTOCOL:-all}:$1" in
    all:reality|all:hysteria2|reality:reality|hysteria2:hysteria2) return 0 ;;
    *) return 1 ;;
  esac
}

xiao_require_existing_state() {
  xiao_require_standard_project_paths
  xiao_require_managed_path "$XIAO_STATE_FILE"
  [[ -f "$XIAO_STATE_FILE" && ! -L "$XIAO_STATE_FILE" && -s "$XIAO_STATE_FILE" ]] ||
    xiao_die "缺少有效的项目 state.json；该命令不会自动创建空状态。"
  jq -e --arg root "$XIAO_ROOT" \
    'type == "object" and .root == $root' \
    "$XIAO_STATE_FILE" >/dev/null 2>&1 ||
    xiao_die "state.json 无法读取、格式无效或记录的项目目录不匹配。"
}

xiao_require_repairable_state() {
  xiao_require_existing_state
  xiao_state_migrate
  jq -e '
    def nonempty: type == "string" and length > 0;
    def valid_port: type == "number" and floor == . and . >= 1 and . <= 65535;
    (.server_host | nonempty) and
    ((.reality.enabled == true) or (.hysteria2.enabled == true)) and
    ((.reality.enabled != true) or (
      (.reality.uuid | nonempty) and
      (.reality.private_key | nonempty) and
      (.reality.public_key | nonempty) and
      (.reality.short_id | nonempty) and
      (.reality.port | valid_port) and
      (.reality.sni | nonempty) and
      (.reality.target | nonempty)
    )) and
    ((.hysteria2.enabled != true) or (
      (.hysteria2.password | nonempty) and
      (.hysteria2.port | valid_port) and
      ((.hysteria2.cert_mode // "self-signed") != "acme-http" or (.hysteria2.acme.email | nonempty)) and
      ((.hysteria2.fallback.enabled // false) != true or (
        (.hysteria2.fallback.password | nonempty) and
        (.hysteria2.fallback.obfs_password | nonempty) and
        (.hysteria2.fallback.port | valid_port)
      ))
    ))
  ' "$XIAO_STATE_FILE" >/dev/null 2>&1 ||
    xiao_die "state.json 缺少修复所需的节点身份、密钥或端口；为避免意外轮换凭据，已停止修复。"
}

xiao_state_get() {
  local filter="$1"
  [[ -s "$XIAO_STATE_FILE" ]] || return 0
  jq -r "$filter // empty" "$XIAO_STATE_FILE"
}

xiao_state_set_string() {
  local filter="$1" value="$2"
  xiao_state_write_atomic --arg value "$value" "$filter = \$value" "$XIAO_STATE_FILE"
}

xiao_state_set_bool() {
  local filter="$1" value="$2"
  xiao_state_write_atomic --argjson value "$value" "$filter = \$value" "$XIAO_STATE_FILE"
}

xiao_state_set_number() {
  local filter="$1" value="$2"
  xiao_state_write_atomic --argjson value "$value" "$filter = \$value" "$XIAO_STATE_FILE"
}

xiao_state_set_json() {
  local filter="$1" value="$2"
  xiao_state_write_atomic --argjson value "$value" "$filter = \$value" "$XIAO_STATE_FILE"
}

xiao_state_append_json() {
  local filter="$1" json="$2"
  xiao_state_write_atomic --argjson item "$json" "$filter += [\$item]" "$XIAO_STATE_FILE"
}

# --- downstream: reversible network tuning ---
xiao_require_sysctl_scope() {
  [[ "$XIAO_SYSCTL_CONFIG" == "/etc/sysctl.d/99-xiao-bbr.conf" ]] ||
    xiao_die "拒绝修改非标准 sysctl 配置路径：$XIAO_SYSCTL_CONFIG"
  [[ ! -L "$XIAO_SYSCTL_CONFIG" ]] ||
    xiao_die "检测到 sysctl 配置路径是符号链接，拒绝修改：$XIAO_SYSCTL_CONFIG"
}

xiao_sysctl_set() {
  local key="$1" value="$2"
  case "$key" in
    net.core.default_qdisc|net.ipv4.tcp_congestion_control) ;;
    *) xiao_die "拒绝修改未授权的 sysctl：$key" ;;
  esac
  [[ "$value" =~ ^[A-Za-z0-9_-]+$ ]] || xiao_die "sysctl 值格式无效：$key"
  sysctl -q "$key=$value"
}

xiao_bbr_available() {
  grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null
}

xiao_enable_bbr() {
  local owned previous_cc="" previous_qdisc="" tmp
  xiao_require_sysctl_scope
  owned="$(xiao_state_get '.network.bbr.owned')"

  if [[ "$owned" != "true" ]]; then
    [[ ! -e "$XIAO_SYSCTL_CONFIG" ]] ||
      xiao_die "检测到未由 Xiao 管理的 $XIAO_SYSCTL_CONFIG，拒绝覆盖。"
    previous_cc="$(sysctl -n net.ipv4.tcp_congestion_control)"
    previous_qdisc="$(sysctl -n net.core.default_qdisc)"
    [[ -n "$previous_cc" && -n "$previous_qdisc" ]] ||
      xiao_die "无法读取安装前的 TCP 拥塞控制或默认队列规则。"
  fi

  command -v modprobe >/dev/null 2>&1 && modprobe tcp_bbr >/dev/null 2>&1 || true
  command -v modprobe >/dev/null 2>&1 && modprobe sch_fq >/dev/null 2>&1 || true
  xiao_bbr_available || xiao_die "当前内核不支持 BBR，未修改拥塞控制。"

  tmp="$(mktemp)"
  printf '%s\n' \
    '# Managed by Xiao Node Installer.' \
    'net.core.default_qdisc = fq' \
    'net.ipv4.tcp_congestion_control = bbr' > "$tmp"
  if ! install -m 0644 "$tmp" "$XIAO_SYSCTL_CONFIG"; then
    rm -f -- "$tmp"
    xiao_die "写入 BBR sysctl 配置失败：$XIAO_SYSCTL_CONFIG"
  fi
  rm -f -- "$tmp"

  if ! xiao_sysctl_set net.core.default_qdisc fq || ! xiao_sysctl_set net.ipv4.tcp_congestion_control bbr; then
    if [[ "$owned" != "true" ]]; then
      rm -f -- "$XIAO_SYSCTL_CONFIG"
      xiao_sysctl_set net.core.default_qdisc "$previous_qdisc" >/dev/null 2>&1 || true
      xiao_sysctl_set net.ipv4.tcp_congestion_control "$previous_cc" >/dev/null 2>&1 || true
    fi
    xiao_die "无法应用内核 BBR + fq 参数。"
  fi

  if [[ "$owned" != "true" ]]; then
    xiao_state_set_string '.network.bbr.previous_congestion_control' "$previous_cc"
    xiao_state_set_string '.network.bbr.previous_default_qdisc' "$previous_qdisc"
    xiao_state_set_bool '.network.bbr.owned' true
  fi
  xiao_info "已启用内核 BBR + fq。"
}

xiao_restore_bbr() {
  local previous_cc previous_qdisc
  [[ "$(xiao_state_get '.network.bbr.owned')" == "true" ]] || return 0
  xiao_require_sysctl_scope
  previous_cc="$(xiao_state_get '.network.bbr.previous_congestion_control')"
  previous_qdisc="$(xiao_state_get '.network.bbr.previous_default_qdisc')"
  [[ -n "$previous_cc" && -n "$previous_qdisc" ]] ||
    xiao_die "缺少安装前的 BBR/fq 状态，拒绝删除托管配置。"

  rm -f -- "$XIAO_SYSCTL_CONFIG"
  xiao_sysctl_set net.core.default_qdisc "$previous_qdisc"
  xiao_sysctl_set net.ipv4.tcp_congestion_control "$previous_cc"
  xiao_state_set_bool '.network.bbr.owned' false
  xiao_info "已移除 Xiao 的 BBR + fq 配置并恢复安装前状态。"
}

xiao_validate_bbr() {
  [[ "$(xiao_state_get '.network.bbr.owned')" == "true" ]] || return 1
  xiao_require_sysctl_scope
  [[ -f "$XIAO_SYSCTL_CONFIG" && ! -L "$XIAO_SYSCTL_CONFIG" ]] || return 1
  [[ "$(sysctl -n net.core.default_qdisc)" == "fq" ]] || return 1
  [[ "$(sysctl -n net.ipv4.tcp_congestion_control)" == "bbr" ]] || return 1
}

# --- upstream: lib/ports.sh ---
xiao_port_candidates() {
  case "$1" in
    tcp) printf '%s\n' "$REALITY_TCP_CANDIDATES" ;;
    udp) printf '%s\n' "$HYSTERIA_UDP_CANDIDATES" ;;
    *) return 1 ;;
  esac
}

xiao_proto_upper() {
  printf '%s' "$1" | tr '[:lower:]' '[:upper:]'
}

xiao_port_in_use() {
  local port="$1" proto="$2" flag
  [[ "$proto" == "udp" ]] && flag="-Hlunp" || flag="-Hltnp"
  ss $flag 2>/dev/null | awk -v port=":$port" '
    $4 ~ port "$" { found = 1; exit }
    END { exit !found }
  '
}

xiao_port_owner() {
  local port="$1" proto="$2" flag line owner
  [[ "$proto" == "udp" ]] && flag="-Hlunp" || flag="-Hltnp"
  line="$(ss $flag 2>/dev/null | awk -v port=":$port" '$4 ~ port "$" {print; exit}')"
  owner="$(grep -oE 'users:\(\("[^"]+"' <<<"$line" | head -n1 | sed -E 's/.*\("//;s/"$//')"
  printf '%s\n' "${owner:-unknown}"
}

xiao_choose_port() {
  local label="$1" proto="$2" candidates first port owner
  candidates="$(xiao_port_candidates "$proto")"
  first="$(awk '{print $1}' <<<"$candidates")"
  for port in $candidates; do
    if ! xiao_port_in_use "$port" "$proto"; then
      if [[ "$port" != "$first" ]]; then
        owner="$(xiao_port_owner "$first" "$proto")"
        xiao_warn "检测到 ${first}/$(xiao_proto_upper "$proto") 已被 ${owner} 占用，${label} 自动选择 ${port}/$(xiao_proto_upper "$proto")。非 443 端口可能影响部分客户端或网络兼容性。"
      fi
      printf '%s\n' "$port"
      return 0
    fi
  done
  xiao_die "${label} 无可用 $(xiao_proto_upper "$proto") 端口。候选：$candidates"
}

xiao_choose_fallback_port() {
  local main_port="$1" port
  for port in $HYSTERIA_UDP_CANDIDATES; do
    [[ "$port" != "$main_port" ]] || continue
    if ! xiao_port_in_use "$port" udp; then
      printf '%s\n' "$port"
      return 0
    fi
  done
  xiao_die "Hysteria2 备用服务没有可用 UDP 端口。候选：$HYSTERIA_UDP_CANDIDATES"
}

xiao_assert_listening() {
  local port="$1" proto="$2" attempt
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if xiao_port_in_use "$port" "$proto"; then
      return 0
    fi
    [[ "$attempt" -lt 10 ]] && sleep 0.5
  done
  xiao_die "验证失败：未检测到 ${port}/$(xiao_proto_upper "$proto") 监听。"
}

# --- upstream: lib/conflicts.sh ---
xiao_service_exists() {
  [[ -n "$(systemctl list-unit-files --no-legend "$1" 2>/dev/null)" ]] || systemctl cat "$1" >/dev/null 2>&1
}

xiao_path_exists_nonempty() {
  [[ -e "$1" ]] || return 1
  if [[ -d "$1" ]]; then
    find "$1" -mindepth 1 -maxdepth 1 2>/dev/null | read -r _
  else
    [[ -s "$1" ]]
  fi
}

xiao_detect_conflicts() {
  local conflicts=()
  local services=(x-ui.service) paths=(/opt/kittui /opt/kittui-mobile)
  if xiao_protocol_selected reality; then
    services+=(xray.service kittui-mobile-xray.service)
    paths+=(/usr/local/etc/xray /etc/xray)
  fi
  if xiao_protocol_selected hysteria2; then
    services+=(hysteria2.service kittui-mobile-hysteria2.service)
    paths+=(/etc/hysteria)
  fi
  # Detect generic services and legacy upstream service names for selected protocols.
  for service in "${services[@]}"; do
    if xiao_service_exists "$service"; then
      conflicts+=("service:$service")
    fi
  done
  if pgrep -fa 'x-ui|3x-ui|3X-UI' >/dev/null 2>&1; then
    conflicts+=("process:3X-UI")
  fi
  # Keep legacy paths in conflict detection so a rebranded install cannot
  # silently overlap an existing upstream deployment.
  for path in "${paths[@]}"; do
    if xiao_path_exists_nonempty "$path"; then
      conflicts+=("path:$path")
    fi
  done
  if [[ -e "$XIAO_ROOT" && ! -s "$XIAO_STATE_FILE" ]]; then
    conflicts+=("path:$XIAO_ROOT without Xiao state")
  fi
  if xiao_protocol_selected reality && xiao_service_exists "$XIAO_XRAY_SERVICE" && [[ ! -s "$XIAO_STATE_FILE" ]]; then
    conflicts+=("service:$XIAO_XRAY_SERVICE without state")
  fi
  if xiao_protocol_selected hysteria2 && xiao_service_exists "$XIAO_HYSTERIA_SERVICE" && [[ ! -s "$XIAO_STATE_FILE" ]]; then
    conflicts+=("service:$XIAO_HYSTERIA_SERVICE without state")
  fi
  if xiao_protocol_selected hysteria2 && xiao_service_exists "$XIAO_HYSTERIA_FALLBACK_SERVICE" && [[ ! -s "$XIAO_STATE_FILE" ]]; then
    conflicts+=("service:$XIAO_HYSTERIA_FALLBACK_SERVICE without state")
  fi
  if xiao_protocol_selected hysteria2 && xiao_service_exists "$XIAO_HYSTERIA_HOP_SERVICE" && [[ ! -s "$XIAO_STATE_FILE" ]]; then
    conflicts+=("service:$XIAO_HYSTERIA_HOP_SERVICE without state")
  fi
  printf '%s\n' "${conflicts[@]:-}"
}

xiao_backup_conflict_path() {
  local item="$1" stamp="$2" src dest
  case "$item" in
    path:*) src="${item#path:}" ;;
    service:*) src="/etc/systemd/system/${item#service:}" ;;
    *) return 0 ;;
  esac
  src="${src% without state}"
  src="${src% without Xiao state}"
  [[ -e "$src" ]] || return 0
  dest="$XIAO_BACKUP_DIR/$stamp$(tr '/' '_' <<<"$src")"
  cp -a "$src" "$dest"
  xiao_state_append_json '.backups' "$(jq -n --arg source "$src" --arg backup "$dest" --arg at "$stamp" '{source:$source, backup:$backup, created_at:$at}')"
  printf '  - %s -> %s\n' "$src" "$dest"
}

xiao_guard_existing_environment() {
  local force="$1" stamp conflicts item
  mapfile -t conflicts < <(xiao_detect_conflicts)
  [[ "${#conflicts[@]}" -eq 0 || -z "${conflicts[0]:-}" ]] && return 0
  if [[ "$force" != "true" ]]; then
    printf '\n检测到现有Xray、Hysteria2或3X-UI环境。为避免覆盖已有节点，本次安装已取消。\n\n' >&2
    printf '检测结果：\n' >&2
    printf '  - %s\n' "${conflicts[@]}" >&2
    printf '\n如确认要在备份后继续，请显式使用 --force-replace。\n' >&2
    exit 1
  fi
  stamp="$(date '+%Y%m%d-%H%M%S')"
  xiao_info "已启用 --force-replace，先创建备份并列出检测对象。"
  printf '准备替换或绕过的对象：\n'
  printf '  - %s\n' "${conflicts[@]}"
  printf '备份路径：%s\n' "$XIAO_BACKUP_DIR"
  for item in "${conflicts[@]}"; do
    xiao_backup_conflict_path "$item" "$stamp"
  done
  xiao_state_set_bool '.force_replace' true
}

xiao_abort_on_conflicts_without_force() {
  local force="$1" conflicts
  mapfile -t conflicts < <(xiao_detect_conflicts)
  [[ "${#conflicts[@]}" -eq 0 || -z "${conflicts[0]:-}" ]] && return 0
  [[ "$force" == "true" ]] && return 0
  printf '\n检测到现有Xray、Hysteria2或3X-UI环境。为避免覆盖已有节点，本次安装已取消。\n\n' >&2
  printf '检测结果：\n' >&2
  printf '  - %s\n' "${conflicts[@]}" >&2
  printf '\n如确认要在备份后继续，请显式使用 --force-replace。\n' >&2
  exit 1
}

xiao_restore_backups() {
  local backup source copy failed=0
  [[ -s "$XIAO_STATE_FILE" ]] || return 0
  while IFS= read -r backup; do
    source="$(jq -r '.source // empty' <<<"$backup")"
    copy="$(jq -r '.backup // empty' <<<"$backup")"
    [[ -n "$source" && -n "$copy" && -e "$copy" ]] || continue
    xiao_require_managed_path "$copy"
    case "$source" in
      "$XIAO_ROOT"|"$XIAO_ROOT"/*|/|""|*"/.."*|*"../"*)
        xiao_warn "跳过非法备份恢复路径：$source"
        failed=1
        continue
        ;;
      /etc/systemd/system/*.service|/opt/*|/usr/local/etc/xray|/etc/xray|/etc/hysteria)
        ;;
      *)
        xiao_warn "跳过超出备份恢复范围的路径：$source"
        failed=1
        continue
        ;;
    esac
    if [[ -L "$source" ]]; then
      xiao_warn "跳过符号链接恢复目标：$source"
      failed=1
      continue
    fi
    if ! rm -rf -- "$source" || ! cp -a -- "$copy" "$source"; then
      xiao_warn "恢复冲突备份失败：$source"
      failed=1
    fi
  done < <(jq -c '.backups[]?' "$XIAO_STATE_FILE")
  return "$failed"
}

xiao_rollback_if_force() {
  if [[ "$(xiao_state_get '.force_replace')" == "true" ]]; then
    xiao_warn "新服务验证失败，正在按备份记录回滚。"
    xiao_restore_backups
  fi
}

xiao_create_reconfigure_snapshot() {
  local stamp snapshot unit source
  xiao_require_existing_state
  stamp="$(date '+%Y%m%d-%H%M%S')-$$"
  snapshot="$XIAO_BACKUP_DIR/reconfigure-$stamp"
  xiao_require_managed_path "$snapshot"
  install -d -m 0700 "$snapshot/units"
  install -m 0600 "$XIAO_STATE_FILE" "$snapshot/state.json"
  for source in "$XIAO_CONFIG_DIR" "$XIAO_CERT_DIR" "$XIAO_ACME_DIR" "$XIAO_OUTPUT_DIR" "$XIAO_ROOT/app"; do
    if [[ -e "$source" && ! -L "$source" ]]; then
      cp -a "$source" "$snapshot/"
    fi
  done
  for unit in "$XIAO_XRAY_SERVICE" "$XIAO_HYSTERIA_SERVICE" "$XIAO_HYSTERIA_FALLBACK_SERVICE" \
    "$XIAO_HYSTERIA_HOP_SERVICE"; do
    if [[ -f "/etc/systemd/system/$unit" && ! -L "/etc/systemd/system/$unit" ]]; then
      cp -a "/etc/systemd/system/$unit" "$snapshot/units/$unit"
    fi
  done
  printf '%s\n' "$snapshot"
}

xiao_restore_reconfigure_snapshot() {
  local snapshot="$1" managed unit firewall_mode
  [[ -n "$snapshot" ]] || return 1
  xiao_require_managed_path "$snapshot"
  [[ -d "$snapshot" && ! -L "$snapshot" && -s "$snapshot/state.json" ]] || return 1

  xiao_warn "重新配置失败，正在恢复安装前的 Xiao 配置与服务。"
  systemctl disable --now "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
  if [[ -s "$XIAO_STATE_FILE" ]] && jq empty "$XIAO_STATE_FILE" >/dev/null 2>&1; then
    xiao_firewall_remove_recorded || true
    if [[ "$(xiao_state_get '.network.bbr.owned')" == "true" ]] &&
      [[ "$(jq -r '.network.bbr.owned // false' "$snapshot/state.json")" != "true" ]]; then
      xiao_restore_bbr || return 1
    fi
  fi

  for managed in "$XIAO_CONFIG_DIR" "$XIAO_CERT_DIR" "$XIAO_ACME_DIR" "$XIAO_OUTPUT_DIR" "$XIAO_ROOT/app"; do
    xiao_require_managed_path "$managed"
    rm -rf -- "$managed"
  done
  for managed in config certs acme output app; do
    if [[ -e "$snapshot/$managed" && ! -L "$snapshot/$managed" ]]; then
      cp -a "$snapshot/$managed" "$XIAO_ROOT/$managed"
    fi
  done
  install -o root -g root -m 0600 "$snapshot/state.json" "$XIAO_STATE_FILE"

  for unit in "$XIAO_XRAY_SERVICE" "$XIAO_HYSTERIA_SERVICE" "$XIAO_HYSTERIA_FALLBACK_SERVICE" \
    "$XIAO_HYSTERIA_HOP_SERVICE"; do
    rm -f -- "/etc/systemd/system/$unit"
    if [[ -f "$snapshot/units/$unit" && ! -L "$snapshot/units/$unit" ]]; then
      install -o root -g root -m 0644 "$snapshot/units/$unit" "/etc/systemd/system/$unit"
    fi
  done
  systemctl daemon-reload
  xiao_apply_runtime_permissions

  firewall_mode="$(xiao_state_get '.firewall.mode')"
  case "$firewall_mode" in auto|none) ;; *) firewall_mode="none" ;; esac
  xiao_state_set_json '.firewall.created_rules' '[]'
  xiao_state_set_bool '.firewall.hop.owned' false
  if xiao_protocol_enabled reality; then
    xiao_firewall_apply_port "$(xiao_state_get '.reality.port')" tcp "Xiao Reality" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.port')" udp "Xiao Hysteria2" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.cert_mode')" == "acme-http" ]]; then
    xiao_firewall_apply_port 80 tcp "Xiao Hysteria2 ACME" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.fallback.port')" udp "Xiao Hysteria2 Fallback" "$firewall_mode"
    xiao_firewall_apply_hop \
      "$(xiao_state_get '.hysteria2.fallback.hop_ports')" \
      "$(xiao_state_get '.hysteria2.fallback.port')"
  fi

  if xiao_protocol_enabled reality; then
    xiao_service_enable_start "$XIAO_XRAY_SERVICE" || return 1
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_service_enable_start "$XIAO_HYSTERIA_SERVICE" || return 1
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_service_enable_start "$XIAO_HYSTERIA_FALLBACK_SERVICE" || return 1
  fi
}

xiao_cleanup_failed_install() {
  local preserve_backups="false"
  xiao_require_standard_project_paths
  xiao_warn "首次安装未完成，正在清理本次创建的 Xiao 资源。"

  if [[ -s "$XIAO_STATE_FILE" ]] && jq empty "$XIAO_STATE_FILE" >/dev/null 2>&1; then
    if ! xiao_rollback_if_force; then
      preserve_backups="true"
      xiao_warn "部分冲突备份未能自动恢复；已保留备份目录供人工检查：$XIAO_BACKUP_DIR"
    fi
    xiao_firewall_remove_recorded ||
      xiao_warn "部分防火墙规则未能自动撤销，请根据安装输出手动检查。"
    xiao_restore_bbr || {
      xiao_warn "BBR + fq 未能自动恢复；已保留 state.json 和现场，请人工检查。"
      return 1
    }
  fi

  systemctl disable --now "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
  rm -f -- "/etc/systemd/system/$XIAO_XRAY_SERVICE" "/etc/systemd/system/$XIAO_HYSTERIA_SERVICE" \
    "/etc/systemd/system/$XIAO_HYSTERIA_FALLBACK_SERVICE" "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE"
  systemctl daemon-reload >/dev/null 2>&1 || true

  if [[ -s "$XIAO_STATE_FILE" ]] && jq empty "$XIAO_STATE_FILE" >/dev/null 2>&1; then
    xiao_remove_recorded_service_users
  fi
  rm -f -- "$XIAO_COMMAND"
  if [[ "$preserve_backups" == "true" ]]; then
    rm -rf -- "$XIAO_BIN_DIR" "$XIAO_CONFIG_DIR" "$XIAO_CERT_DIR" "$XIAO_ACME_DIR" \
      "$XIAO_OUTPUT_DIR" "$XIAO_LOG_DIR" "$XIAO_ROOT/app" "$XIAO_STATE_FILE"
  else
    rm -rf -- "$XIAO_ROOT"
  fi
}

# --- upstream: lib/users.sh ---
xiao_ensure_service_user() {
  local user="$1"
  if id "$user" >/dev/null 2>&1; then
    getent group "$user" >/dev/null 2>&1 ||
      xiao_die "现有服务账户缺少同名组，拒绝修改该账户：$user"
    return 0
  fi
  useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$user"
  xiao_state_append_json '.users.created' "$(jq -n --arg user "$user" '$user')"
}

xiao_remove_recorded_service_users() {
  local user
  [[ -s "$XIAO_STATE_FILE" ]] || return 0
  while IFS= read -r user; do
    case "$user" in
      "$XIAO_XRAY_USER"|"$XIAO_HYSTERIA_USER")
        if ! userdel "$user" >/dev/null 2>&1; then
          xiao_warn "无法删除本项目记录的服务账户：$user"
        fi
        ;;
    esac
  done < <(jq -r '.users.created[]?' "$XIAO_STATE_FILE")
}

# --- upstream: lib/permissions.sh ---
xiao_require_permission_scope() {
  [[ "$XIAO_ROOT" == "/opt/xiao" ]] ||
    xiao_die "拒绝修改非标准项目目录权限：$XIAO_ROOT"
  [[ "$XIAO_BIN_DIR" == "$XIAO_ROOT/bin" &&
    "$XIAO_CONFIG_DIR" == "$XIAO_ROOT/config" &&
    "$XIAO_XRAY_CONFIG_DIR" == "$XIAO_CONFIG_DIR/xray" &&
    "$XIAO_HYSTERIA_CONFIG_DIR" == "$XIAO_CONFIG_DIR/hysteria2" &&
    "$XIAO_CERT_DIR" == "$XIAO_ROOT/certs" &&
    "$XIAO_ACME_DIR" == "$XIAO_ROOT/acme" &&
    "$XIAO_OUTPUT_DIR" == "$XIAO_ROOT/output" &&
    "$XIAO_LOG_DIR" == "$XIAO_ROOT/logs" &&
    "$XIAO_XRAY_LOG_DIR" == "$XIAO_LOG_DIR/xray" &&
    "$XIAO_HYSTERIA_LOG_DIR" == "$XIAO_LOG_DIR/hysteria2" ]] ||
    xiao_die "项目运行时路径不一致，拒绝修改权限。"
}

xiao_require_managed_path() {
  local path="$1"
  local current

  case "$path" in
    "$XIAO_ROOT"|"$XIAO_ROOT"/*) ;;
    *) xiao_die "路径超出项目目录，拒绝修改权限：$path" ;;
  esac

  current="$path"
  while [[ "$current" == "$XIAO_ROOT" || "$current" == "$XIAO_ROOT"/* ]]; do
    [[ ! -L "$current" ]] || xiao_die "检测到项目路径符号链接，拒绝修改权限：$current"
    [[ "$current" == "$XIAO_ROOT" ]] && break
    current="${current%/*}"
  done
}

xiao_set_owner_mode() {
  local path="$1" owner="$2" mode="$3"

  xiao_require_managed_path "$path"
  [[ -e "$path" ]] || return 0
  chown "$owner" "$path"
  chmod "$mode" "$path"
}

xiao_ensure_service_log_file() {
  local path="$1" owner="$2"

  xiao_require_managed_path "$path"
  if [[ ! -e "$path" ]]; then
    touch "$path"
  fi
  xiao_set_owner_mode "$path" "$owner" 0640
}

xiao_apply_xray_permissions() {
  xiao_require_permission_scope
  xiao_set_owner_mode "$XIAO_XRAY_CONFIG_DIR" "root:$XIAO_XRAY_USER" 0750
  xiao_set_owner_mode "$XIAO_XRAY_CONFIG_DIR/config.json" "root:$XIAO_XRAY_USER" 0640
  xiao_set_owner_mode "$XIAO_XRAY_LOG_DIR" "$XIAO_XRAY_USER:$XIAO_XRAY_USER" 0750
  xiao_ensure_service_log_file "$XIAO_XRAY_LOG_DIR/access.log" "$XIAO_XRAY_USER:$XIAO_XRAY_USER"
  xiao_ensure_service_log_file "$XIAO_XRAY_LOG_DIR/error.log" "$XIAO_XRAY_USER:$XIAO_XRAY_USER"
}

xiao_apply_hysteria_permissions() {
  xiao_require_permission_scope
  xiao_set_owner_mode "$XIAO_HYSTERIA_CONFIG_DIR" "root:$XIAO_HYSTERIA_USER" 0750
  xiao_set_owner_mode "$XIAO_HYSTERIA_CONFIG_DIR/config.yaml" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_HYSTERIA_CONFIG_DIR/fallback.yaml" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_HYSTERIA_HOP_CONFIG" root:root 0600
  xiao_set_owner_mode "$XIAO_CERT_DIR" "root:$XIAO_HYSTERIA_USER" 0750
  xiao_set_owner_mode "$XIAO_CERT_DIR/hysteria2.crt" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_CERT_DIR/hysteria2.key" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_CERT_DIR/hysteria2-ech.pem" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_CERT_DIR/hysteria2-fallback.crt" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_CERT_DIR/hysteria2-fallback.key" "root:$XIAO_HYSTERIA_USER" 0640
  xiao_set_owner_mode "$XIAO_ACME_DIR" "$XIAO_HYSTERIA_USER:$XIAO_HYSTERIA_USER" 0750
  xiao_set_owner_mode "$XIAO_HYSTERIA_LOG_DIR" "$XIAO_HYSTERIA_USER:$XIAO_HYSTERIA_USER" 0750
}

xiao_apply_output_permissions() {
  local file

  xiao_require_permission_scope
  xiao_set_owner_mode "$XIAO_OUTPUT_DIR" root:root 0700
  for file in "$XIAO_OUTPUT_DIR"/*; do
    [[ -e "$file" || -L "$file" ]] || continue
    xiao_require_managed_path "$file"
    if [[ -f "$file" && ! -L "$file" ]]; then
      chown root:root "$file"
      chmod 0600 "$file"
    fi
  done
}

xiao_apply_runtime_permissions() {
  xiao_require_permission_scope

  xiao_set_owner_mode "$XIAO_ROOT" root:root 0751
  xiao_set_owner_mode "$XIAO_BIN_DIR" root:root 0751
  xiao_set_owner_mode "$XIAO_CONFIG_DIR" root:root 0751
  xiao_set_owner_mode "$XIAO_LOG_DIR" root:root 0751
  if xiao_protocol_enabled reality; then
    xiao_set_owner_mode "$XIAO_BIN_DIR/xray" root:root 0755
    xiao_apply_xray_permissions
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_set_owner_mode "$XIAO_BIN_DIR/hysteria" root:root 0755
    xiao_apply_hysteria_permissions
  fi
  xiao_apply_output_permissions
}

# --- upstream: lib/download.sh ---
xiao_sha256() {
  sha256sum "$1" | awk '{print $1}'
}

xiao_verify_sha256() {
  local file="$1" expected="$2" actual expected_lc actual_lc
  [[ "$expected" =~ ^[0-9A-Fa-f]{64}$ ]] || xiao_die "缺少或无效的 SHA-256 校验值：$file"
  actual="$(xiao_sha256 "$file")"
  expected_lc="$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')"
  actual_lc="$(printf '%s' "$actual" | tr '[:upper:]' '[:lower:]')"
  [[ "$actual_lc" == "$expected_lc" ]] || xiao_die "SHA-256 校验失败：$file expected=$expected actual=$actual"
}

xiao_download() {
  local url="$1" dest="$2"
  curl -fL --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --retry 3 --connect-timeout 12 "$url" -o "$dest"
}

xiao_install_xray_binary() (
  local asset url dgst_url tmp expected pinned_sha="" binary_sha replacement exit_code
  local recorded_version recorded_binary_sha actual_binary_sha
  xiao_require_permission_scope
  xiao_require_managed_path "$XIAO_BIN_DIR/xray"
  if [[ -x "$XIAO_BIN_DIR/xray" ]]; then
    recorded_version="$(xiao_state_get '.binaries.xray.version')"
    recorded_binary_sha="$(xiao_state_get '.binaries.xray.binary_sha256')"
    actual_binary_sha="$(xiao_sha256 "$XIAO_BIN_DIR/xray")"
    if [[ "$recorded_version" == "$XRAY_VERSION" &&
      -n "$recorded_binary_sha" &&
      "$actual_binary_sha" == "$recorded_binary_sha" ]]; then
      xiao_set_owner_mode "$XIAO_BIN_DIR/xray" root:root 0755
      return 0
    fi
    xiao_warn "现有 Xray 版本或二进制哈希与状态记录不匹配，将下载固定版本重新校验。"
  fi
  asset="$(xiao_xray_asset)"
  url="https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION/$asset"
  dgst_url="$url.dgst"
  tmp="$(mktemp -d)"
  replacement="$XIAO_BIN_DIR/.xray.new.$$"
  trap 'exit_code=$?; rm -f -- "$replacement"; rm -rf -- "$tmp"; exit "$exit_code"' EXIT
  xiao_info "下载固定版本 Xray：$XRAY_VERSION / $asset"
  xiao_download "$url" "$tmp/$asset"
  xiao_download "$dgst_url" "$tmp/$asset.dgst"
  expected="$(grep -m1 -E '^(SHA2-256|SHA256)=' "$tmp/$asset.dgst" | sed -E 's/^(SHA2-256|SHA256)=[[:space:]]*//' | tr -d '[:space:]' || true)"
  if [[ "$XRAY_VERSION" == "v26.3.27" ]]; then
    case "$(xiao_arch)" in
      amd64) pinned_sha="$XRAY_AMD64_SHA256" ;;
      arm64) pinned_sha="$XRAY_ARM64_SHA256" ;;
    esac
    [[ "$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')" == "$pinned_sha" ]] ||
      xiao_die "Xray 官方校验文件与脚本固定 SHA-256 不一致：expected=$pinned_sha actual=${expected:-empty}"
  fi
  xiao_verify_sha256 "$tmp/$asset" "$expected"
  unzip -q "$tmp/$asset" -d "$tmp/xray"
  install -o root -g root -m 0755 "$tmp/xray/xray" "$replacement"
  binary_sha="$(xiao_sha256 "$replacement")"
  mv -f "$replacement" "$XIAO_BIN_DIR/xray"
  xiao_state_write_atomic --arg version "$XRAY_VERSION" --arg asset "$asset" --arg sha "$expected" --arg binary_sha "$binary_sha" \
    '.binaries.xray={version:$version,asset:$asset,sha256:$sha,binary_sha256:$binary_sha,path:"/opt/xiao/bin/xray"}' \
    "$XIAO_STATE_FILE"
)

xiao_install_hysteria_binary() (
  local asset url hashes_url tmp expected pinned_sha="" binary_sha replacement exit_code
  local recorded_version recorded_binary_sha actual_binary_sha
  xiao_require_permission_scope
  xiao_require_managed_path "$XIAO_BIN_DIR/hysteria"
  if [[ -x "$XIAO_BIN_DIR/hysteria" ]]; then
    recorded_version="$(xiao_state_get '.binaries.hysteria2.version')"
    recorded_binary_sha="$(xiao_state_get '.binaries.hysteria2.binary_sha256 // .binaries.hysteria2.sha256')"
    actual_binary_sha="$(xiao_sha256 "$XIAO_BIN_DIR/hysteria")"
    if [[ "$recorded_version" == "$HYSTERIA_VERSION" &&
      -n "$recorded_binary_sha" &&
      "$actual_binary_sha" == "$recorded_binary_sha" ]]; then
      xiao_set_owner_mode "$XIAO_BIN_DIR/hysteria" root:root 0755
      return 0
    fi
    xiao_warn "现有 Hysteria2 版本或二进制哈希与状态记录不匹配，将下载固定版本重新校验。"
  fi
  asset="$(xiao_hysteria_asset)"
  url="https://github.com/apernet/hysteria/releases/download/$HYSTERIA_VERSION_URL/$asset"
  hashes_url="https://github.com/apernet/hysteria/releases/download/$HYSTERIA_VERSION_URL/hashes.txt"
  tmp="$(mktemp -d)"
  replacement="$XIAO_BIN_DIR/.hysteria.new.$$"
  trap 'exit_code=$?; rm -f -- "$replacement"; rm -rf -- "$tmp"; exit "$exit_code"' EXIT
  xiao_info "下载固定版本 Hysteria2：$HYSTERIA_VERSION / $asset"
  xiao_download "$url" "$tmp/$asset"
  xiao_download "$hashes_url" "$tmp/hashes.txt"
  expected="$(awk -v asset="$asset" -v build_asset="build/$asset" '$2 == build_asset || $2 == asset {print $1; exit}' "$tmp/hashes.txt")"
  if [[ "$HYSTERIA_VERSION" == "app/v2.10.0" ]]; then
    case "$(xiao_arch)" in
      amd64) pinned_sha="$HYSTERIA_AMD64_SHA256" ;;
      arm64) pinned_sha="$HYSTERIA_ARM64_SHA256" ;;
    esac
    [[ "$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]')" == "$pinned_sha" ]] ||
      xiao_die "Hysteria2 官方校验文件与脚本固定 SHA-256 不一致：expected=$pinned_sha actual=${expected:-empty}"
  fi
  xiao_verify_sha256 "$tmp/$asset" "$expected"
  install -o root -g root -m 0755 "$tmp/$asset" "$replacement"
  binary_sha="$(xiao_sha256 "$replacement")"
  mv -f "$replacement" "$XIAO_BIN_DIR/hysteria"
  xiao_state_write_atomic --arg version "$HYSTERIA_VERSION" --arg asset "$asset" --arg sha "$expected" --arg binary_sha "$binary_sha" \
    '.binaries.hysteria2={version:$version,asset:$asset,sha256:$sha,binary_sha256:$binary_sha,path:"/opt/xiao/bin/hysteria"}' \
    "$XIAO_STATE_FILE"
)

# --- upstream: lib/firewall.sh ---
xiao_firewall_detect() {
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi '^Status: active'; then
    printf 'ufw\n'
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    printf 'firewalld\n'
  elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | grep -q .; then
    printf 'nftables\n'
  elif command -v iptables >/dev/null 2>&1 && iptables -S 2>/dev/null | grep -q -- '^-A'; then
    printf 'iptables\n'
  else
    printf 'none\n'
  fi
}

xiao_firewall_record_rule() {
  local kind="$1" value="$2"
  xiao_state_append_json '.firewall.created_rules' "$(jq -n --arg kind "$kind" --arg value "$value" '{kind:$kind,value:$value}')"
}

xiao_firewall_apply_port() {
  local port="$1" proto="$2" label="$3" mode="$4" detected
  detected="$(xiao_firewall_detect)"
  xiao_state_set_string '.firewall.detected' "$detected"
  xiao_state_set_string '.firewall.mode' "$mode"
  if [[ "$mode" == "none" ]]; then
    xiao_warn "已指定 --no-firewall，未修改防火墙。请手动放行 ${port}/$(xiao_proto_upper "$proto")。"
    return 0
  fi
  case "$detected" in
    ufw)
      if ! ufw status numbered | grep -Eq "^([[:space:]]*\\[[[:space:]]*[0-9]+\\][[:space:]]*)?${port}/${proto}([[:space:]]+\\(v6\\))?[[:space:]]+ALLOW([[:space:]]+IN)?[[:space:]]+Anywhere([[:space:]]|$)"; then
        ufw allow "$port/$proto" comment "$label"
        xiao_firewall_record_rule ufw "$port/$proto"
      fi
      ;;
    firewalld)
      if ! firewall-cmd --query-port="$port/$proto" >/dev/null 2>&1; then
        firewall-cmd --add-port="$port/$proto" --permanent
        firewall-cmd --reload
        xiao_firewall_record_rule firewalld "$port/$proto"
      fi
      ;;
    nftables|iptables)
      xiao_warn "检测到自定义 $detected 规则，默认不自动修改。请确认放行 ${port}/$(xiao_proto_upper "$proto")。"
      printf '参考命令：iptables -I INPUT -p %s --dport %s -j ACCEPT\n' "$proto" "$port"
      ;;
    none)
      xiao_warn "未检测到活动防火墙，脚本不会启用防火墙。请同时检查 VPS 云防火墙。"
      ;;
  esac
}

xiao_firewall_remove_hop() {
  [[ -s "$XIAO_STATE_FILE" ]] || return 0
  systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
  if [[ "$(xiao_state_get '.firewall.hop.owned')" == "true" ]] &&
    command -v nft >/dev/null 2>&1 &&
    nft list table inet "$XIAO_HYSTERIA_HOP_TABLE" >/dev/null 2>&1; then
    nft delete table inet "$XIAO_HYSTERIA_HOP_TABLE"
  fi
  xiao_require_managed_path "$XIAO_HYSTERIA_HOP_CONFIG"
  rm -f -- "$XIAO_HYSTERIA_HOP_CONFIG" "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE"
  systemctl daemon-reload >/dev/null 2>&1 || true
  xiao_state_set_bool '.firewall.hop.owned' false
  xiao_state_set_string '.firewall.hop.range' ""
  xiao_state_set_number '.firewall.hop.target_port' 0
}

xiao_firewall_apply_hop() {
  local range="$1" target_port="$2" start end owned tmp
  if [[ -z "$range" ]]; then
    xiao_firewall_remove_hop
    return 0
  fi
  xiao_validate_port_range "$range"
  xiao_validate_port "$target_port"
  start="${range%-*}"
  end="${range#*-}"
  if ! command -v nft >/dev/null 2>&1; then
    xiao_info "端口跳跃按需安装 nftables。"
    xiao_pkg_install nftables
  fi
  owned="$(xiao_state_get '.firewall.hop.owned')"
  systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
  if nft list table inet "$XIAO_HYSTERIA_HOP_TABLE" >/dev/null 2>&1; then
    [[ "$owned" == "true" ]] ||
      xiao_die "检测到非本项目记录的 nftables 表 $XIAO_HYSTERIA_HOP_TABLE，拒绝覆盖。"
    nft delete table inet "$XIAO_HYSTERIA_HOP_TABLE"
  fi
  xiao_require_managed_path "$XIAO_HYSTERIA_HOP_CONFIG"
  tmp="$(mktemp "$XIAO_HYSTERIA_CONFIG_DIR/.hop.XXXXXX")"
  cat > "$tmp" <<EOF
table inet $XIAO_HYSTERIA_HOP_TABLE
flush table inet $XIAO_HYSTERIA_HOP_TABLE
table inet $XIAO_HYSTERIA_HOP_TABLE {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    udp dport $start-$end redirect to :$target_port
  }
}
EOF
  chmod 0600 "$tmp"
  chown root:root "$tmp"
  mv -f -- "$tmp" "$XIAO_HYSTERIA_HOP_CONFIG"
  xiao_write_unit_file "$XIAO_HYSTERIA_HOP_SERVICE" xiao_render_hysteria_hop_unit
  systemctl daemon-reload
  if ! systemctl enable --now "$XIAO_HYSTERIA_HOP_SERVICE"; then
    systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
    nft delete table inet "$XIAO_HYSTERIA_HOP_TABLE" >/dev/null 2>&1 || true
    rm -f -- "$XIAO_HYSTERIA_HOP_CONFIG" "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    xiao_die "无法启动 Hysteria2 端口跳跃辅助单元。"
  fi
  systemctl is-active --quiet "$XIAO_HYSTERIA_HOP_SERVICE" ||
    xiao_die "Hysteria2 端口跳跃辅助单元未 active。"
  nft list table inet "$XIAO_HYSTERIA_HOP_TABLE" >/dev/null 2>&1 ||
    xiao_die "Hysteria2 端口跳跃 nftables 表未生效。"
  xiao_state_set_bool '.firewall.hop.owned' true
  xiao_state_set_string '.firewall.hop.range' "$range"
  xiao_state_set_number '.firewall.hop.target_port' "$target_port"
  xiao_warn "已启用 UDP 端口跳跃 $range -> $target_port。云防火墙必须放行原始端口范围 $range/UDP。"
}

xiao_firewall_remove_recorded() {
  [[ -s "$XIAO_STATE_FILE" ]] || return 0
  jq -c '.firewall.created_rules[]?' "$XIAO_STATE_FILE" | while read -r rule; do
    local kind value
    kind="$(jq -r '.kind' <<<"$rule")"
    value="$(jq -r '.value' <<<"$rule")"
    case "$kind" in
      ufw)
        if command -v ufw >/dev/null 2>&1; then
          ufw --force delete allow "$value" || true
        fi
        ;;
      firewalld)
        if command -v firewall-cmd >/dev/null 2>&1; then
          if firewall-cmd --remove-port="$value" --permanent; then
            firewall-cmd --reload || true
          fi
        fi
        ;;
    esac
  done
  xiao_firewall_remove_hop
}

# --- upstream: lib/service.sh ---
# --- standalone runtime persistence glue ---
xiao_emit_runtime_script() {
  local destination="$1"
  local function_name

  [[ -n "$destination" ]] || {
    printf 'Error: managed script destination is empty.\n' >&2
    return 1
  }

  {
    cat <<'XIAO_RUNTIME_HEADER'
#!/usr/bin/env bash
set -euo pipefail

# Generated by the Xiao Node Installer single-file installer.
# This file is self-contained and does not source repository-side libraries.

XIAO_NAME="Xiao Node Installer"
XIAO_VERSION="${XIAO_VERSION:-0.3.1}"
XIAO_ROOT="${XIAO_ROOT:-/opt/xiao}"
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
XIAO_COMMAND="/usr/local/bin/xiao"
XIAO_SYSCTL_CONFIG="${XIAO_SYSCTL_CONFIG:-/etc/sysctl.d/99-xiao-bbr.conf}"

XIAO_XRAY_SERVICE="xiao-xray.service"
XIAO_HYSTERIA_SERVICE="xiao-hysteria2.service"
XIAO_HYSTERIA_FALLBACK_SERVICE="xiao-hysteria2-fallback.service"
XIAO_HYSTERIA_HOP_SERVICE="xiao-hysteria2-hop.service"
XIAO_HYSTERIA_HOP_TABLE="xiao_hysteria_hop"
XIAO_HYSTERIA_HOP_CONFIG="$XIAO_HYSTERIA_CONFIG_DIR/hop.nft"
XIAO_XRAY_USER="xiao-xray"
XIAO_HYSTERIA_USER="xiao-hysteria"

XRAY_VERSION="${XRAY_VERSION:-v26.3.27}"
XRAY_AMD64_SHA256="23cd9af937744d97776ee35ecad4972cf4b2109d1e0fe6be9930467608f7c8ae"
XRAY_ARM64_SHA256="4d30283ae614e3057f30f67cd088a42be6fdf91f8639d82cb69e48cde80413c"
HYSTERIA_VERSION="${HYSTERIA_VERSION:-app/v2.10.0}"
HYSTERIA_VERSION_URL="${HYSTERIA_VERSION_URL:-app%2Fv2.10.0}"
HYSTERIA_AMD64_SHA256="04f7804159ef1d798de12a817d73aab4b9040ebe45fc62e223000c5c59e987fe"
HYSTERIA_ARM64_SHA256="8995b33085f7b07769955e23c1c53468064ebf6c408b1d7b663044556898426a"
SING_BOX_ECH_VERSION="${SING_BOX_ECH_VERSION:-1.13.12}"
SING_BOX_ECH_AMD64_SHA256="1540533adb3df24f5ad5f14b5c7ca3dbc2401b10a1c1eb278fcadcada47ec6c4"
SING_BOX_ECH_ARM64_SHA256="1ffa3b48ad6fa98f9fd810482e39bdd5b6157782ef11ce37d67bdcfd9338547a"

REALITY_TARGET_CANDIDATES="${REALITY_TARGET_CANDIDATES:-www.intel.com:443}"
REALITY_FINGERPRINT="chrome"
HYSTERIA_DEFAULT_SNI="xiao.local"
HYSTERIA_DEFAULT_MASQUERADE_URL="https://www.bing.com/"

XIAO_TESTED_MIHOMO_VERSION="${XIAO_TESTED_MIHOMO_VERSION:-v1.19.28}"
XIAO_TESTED_SING_BOX_LEGACY_VERSION="${XIAO_TESTED_SING_BOX_LEGACY_VERSION:-v1.10.7}"
XIAO_TESTED_SING_BOX_MODERN_VERSION="${XIAO_TESTED_SING_BOX_MODERN_VERSION:-v1.13.12}"

REALITY_TCP_CANDIDATES="443 8443 2083 2087 2096"
HYSTERIA_UDP_CANDIDATES="443 8443 2053 2083 2087 2096"

XIAO_RUNTIME_HEADER

    while IFS= read -r function_name; do
      case "$function_name" in
        xiao_*)
          declare -f "$function_name"
          printf '\n'
          ;;
      esac
    done < <(declare -F | awk '{print $3}' | LC_ALL=C sort)

    cat <<'XIAO_RUNTIME_FOOTER'
if [[ "${BASH_SOURCE[0]:-}" == "$0" || -z "${BASH_SOURCE[0]:-}" ]]; then
  xiao_main "$@"
fi
XIAO_RUNTIME_FOOTER
  } > "$destination"
}
xiao_render_xray_unit() {
  cat <<EOF
[Unit]
Description=Xiao Node Installer Xray Reality
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple
User=$XIAO_XRAY_USER
Group=$XIAO_XRAY_USER
ExecStart=$XIAO_BIN_DIR/xray run -config $XIAO_XRAY_CONFIG_DIR/config.json
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=$XIAO_XRAY_LOG_DIR

[Install]
WantedBy=multi-user.target
EOF
}

xiao_render_hysteria_unit() {
  cat <<EOF
[Unit]
Description=Xiao Node Installer Hysteria2
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple
User=$XIAO_HYSTERIA_USER
Group=$XIAO_HYSTERIA_USER
ExecStart=$XIAO_BIN_DIR/hysteria server -c $XIAO_HYSTERIA_CONFIG_DIR/config.yaml
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=$XIAO_HYSTERIA_LOG_DIR $XIAO_ACME_DIR

[Install]
WantedBy=multi-user.target
EOF
}

xiao_render_hysteria_fallback_unit() {
  cat <<EOF
[Unit]
Description=Xiao Node Installer Hysteria2 Salamander Fallback
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple
User=$XIAO_HYSTERIA_USER
Group=$XIAO_HYSTERIA_USER
ExecStart=$XIAO_BIN_DIR/hysteria server -c $XIAO_HYSTERIA_CONFIG_DIR/fallback.yaml
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=$XIAO_HYSTERIA_LOG_DIR

[Install]
WantedBy=multi-user.target
EOF
}

xiao_render_hysteria_hop_unit() {
  cat <<EOF
[Unit]
Description=Xiao Node Installer Hysteria2 Port Hopping
After=network-pre.target
Before=$XIAO_HYSTERIA_FALLBACK_SERVICE

[Service]
Type=oneshot
ExecStart=/usr/sbin/nft -f $XIAO_HYSTERIA_HOP_CONFIG
ExecStop=-/usr/sbin/nft delete table inet $XIAO_HYSTERIA_HOP_TABLE
RemainAfterExit=true
CapabilityBoundingSet=CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_ADMIN
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
}

xiao_write_unit_file() {
  local unit="$1" renderer="$2" dest tmp
  dest="/etc/systemd/system/$unit"
  [[ ! -L "$dest" ]] || xiao_die "检测到 systemd unit 路径是符号链接，拒绝写入：$dest"
  tmp="$(mktemp)"
  if ! "$renderer" > "$tmp"; then
    rm -f -- "$tmp"
    xiao_die "生成 systemd unit 失败：$unit"
  fi
  if ! install -o root -g root -m 0644 "$tmp" "$dest"; then
    rm -f -- "$tmp"
    xiao_die "写入 systemd unit 失败：$dest"
  fi
  rm -f -- "$tmp"
}

xiao_write_systemd_units() {
  if xiao_protocol_enabled reality; then
    xiao_write_unit_file "$XIAO_XRAY_SERVICE" xiao_render_xray_unit
  else
    systemctl disable --now "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
    rm -f -- "/etc/systemd/system/$XIAO_XRAY_SERVICE"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_write_unit_file "$XIAO_HYSTERIA_SERVICE" xiao_render_hysteria_unit
  else
    systemctl disable --now "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
    rm -f -- "/etc/systemd/system/$XIAO_HYSTERIA_SERVICE"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_write_unit_file "$XIAO_HYSTERIA_FALLBACK_SERVICE" xiao_render_hysteria_fallback_unit
  else
    systemctl disable --now "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
    rm -f -- "/etc/systemd/system/$XIAO_HYSTERIA_FALLBACK_SERVICE"
  fi
  if ! xiao_protocol_enabled hysteria2 || [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" != "true" ||
    -z "$(xiao_state_get '.hysteria2.fallback.hop_ports')" ]]; then
    systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
    rm -f -- "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE"
  fi
  systemctl daemon-reload
}

xiao_validate_xray_service_account() {
  command -v runuser >/dev/null 2>&1 || {
    xiao_error "缺少 runuser，无法验证 Xray 服务账户。"
    return 1
  }
  runuser -u "$XIAO_XRAY_USER" -- test -x "$XIAO_BIN_DIR/xray" || {
    xiao_error "Xray 服务账户无法执行二进制：$XIAO_BIN_DIR/xray"
    return 1
  }
  runuser -u "$XIAO_XRAY_USER" -- test -r "$XIAO_XRAY_CONFIG_DIR/config.json" || {
    xiao_error "Xray 服务账户无法读取配置：$XIAO_XRAY_CONFIG_DIR/config.json"
    return 1
  }
  runuser -u "$XIAO_XRAY_USER" -- "$XIAO_BIN_DIR/xray" version >/dev/null 2>&1 || {
    xiao_error "Xray 服务账户执行二进制失败：$XIAO_BIN_DIR/xray"
    return 1
  }
  runuser -u "$XIAO_XRAY_USER" -- "$XIAO_BIN_DIR/xray" run -test \
    -config "$XIAO_XRAY_CONFIG_DIR/config.json" >/dev/null 2>&1 || {
    xiao_error "Xray 服务账户配置测试失败：$XIAO_XRAY_CONFIG_DIR/config.json"
    return 1
  }
  if runuser -u "$XIAO_XRAY_USER" -- test -r "$XIAO_CERT_DIR/hysteria2.key"; then
    xiao_error "Xray 服务账户不应读取 Hysteria2 证书私钥。"
    return 1
  fi
  if runuser -u "$XIAO_XRAY_USER" -- test -r "$XIAO_OUTPUT_DIR/share-links.txt"; then
    xiao_error "Xray 服务账户不应读取客户端输出。"
    return 1
  fi
}

xiao_validate_hysteria_service_account() {
  local cert_mode ech_enabled
  command -v runuser >/dev/null 2>&1 || {
    xiao_error "缺少 runuser，无法验证 Hysteria2 服务账户。"
    return 1
  }
  runuser -u "$XIAO_HYSTERIA_USER" -- test -x "$XIAO_BIN_DIR/hysteria" || {
    xiao_error "Hysteria2 服务账户无法执行二进制：$XIAO_BIN_DIR/hysteria"
    return 1
  }
  runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_HYSTERIA_CONFIG_DIR/config.yaml" || {
    xiao_error "Hysteria2 服务账户无法读取配置：$XIAO_HYSTERIA_CONFIG_DIR/config.yaml"
    return 1
  }
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  if [[ "$cert_mode" != "acme-http" ]]; then
    runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_CERT_DIR/hysteria2.crt" || {
      xiao_error "Hysteria2 服务账户无法读取证书：$XIAO_CERT_DIR/hysteria2.crt"
      return 1
    }
    runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_CERT_DIR/hysteria2.key" || {
      xiao_error "Hysteria2 服务账户无法读取证书私钥：$XIAO_CERT_DIR/hysteria2.key"
      return 1
    }
  else
    runuser -u "$XIAO_HYSTERIA_USER" -- test -w "$XIAO_ACME_DIR" || {
      xiao_error "Hysteria2 服务账户无法写入 ACME 目录：$XIAO_ACME_DIR"
      return 1
    }
  fi
  ech_enabled="$(xiao_state_get '.hysteria2.ech.enabled')"
  if [[ "$ech_enabled" == "true" ]]; then
    runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_CERT_DIR/hysteria2-ech.pem" || {
      xiao_error "Hysteria2 服务账户无法读取 ECH 密钥。"
      return 1
    }
  fi
  runuser -u "$XIAO_HYSTERIA_USER" -- "$XIAO_BIN_DIR/hysteria" version >/dev/null 2>&1 || {
    xiao_error "Hysteria2 服务账户执行二进制失败：$XIAO_BIN_DIR/hysteria"
    return 1
  }
  if runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_XRAY_CONFIG_DIR/config.json"; then
    xiao_error "Hysteria2 服务账户不应读取 Reality 配置。"
    return 1
  fi
  if runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_OUTPUT_DIR/share-links.txt"; then
    xiao_error "Hysteria2 服务账户不应读取客户端输出。"
    return 1
  fi
}

xiao_validate_hysteria_fallback_service_account() {
  runuser -u "$XIAO_HYSTERIA_USER" -- test -x "$XIAO_BIN_DIR/hysteria" || {
    xiao_error "Hysteria2 备用服务账户无法执行二进制。"
    return 1
  }
  runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_HYSTERIA_CONFIG_DIR/fallback.yaml" || {
    xiao_error "Hysteria2 备用服务账户无法读取配置。"
    return 1
  }
  runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_CERT_DIR/hysteria2-fallback.crt" || {
    xiao_error "Hysteria2 备用服务账户无法读取证书。"
    return 1
  }
  runuser -u "$XIAO_HYSTERIA_USER" -- test -r "$XIAO_CERT_DIR/hysteria2-fallback.key" || {
    xiao_error "Hysteria2 备用服务账户无法读取证书私钥。"
    return 1
  }
}

xiao_service_preflight() {
  case "$1" in
    "$XIAO_XRAY_SERVICE") xiao_validate_xray_service_account ;;
    "$XIAO_HYSTERIA_SERVICE") xiao_validate_hysteria_service_account ;;
    "$XIAO_HYSTERIA_FALLBACK_SERVICE") xiao_validate_hysteria_fallback_service_account ;;
    *)
      xiao_error "未知项目服务，拒绝启动：$1"
      return 1
      ;;
  esac
}

xiao_service_diagnostics() {
  local service="$1" log_file="$2"

  {
    printf '\n===== systemctl status =====\n'
    systemctl status --no-pager --full "$service" || true
    printf '\n===== recent journal (50 lines) =====\n'
    journalctl -u "$service" -n 50 --no-pager || true
  } >> "$log_file" 2>&1
  tail -n 80 "$log_file" >&2 || true
}

xiao_service_enable_start() {
  local service="$1"
  local log_file="$XIAO_LOG_DIR/$service.log"

  if ! xiao_service_preflight "$service"; then
    systemctl stop "$service" >/dev/null 2>&1 || true
    xiao_service_diagnostics "$service" "$log_file"
    return 1
  fi
  if ! systemctl enable "$service" >"$log_file" 2>&1; then
    systemctl stop "$service" >/dev/null 2>&1 || true
    xiao_service_diagnostics "$service" "$log_file"
    return 1
  fi
  systemctl reset-failed "$service" >/dev/null 2>&1 || true
  if ! systemctl restart "$service" >>"$log_file" 2>&1; then
    systemctl stop "$service" >/dev/null 2>&1 || true
    xiao_service_diagnostics "$service" "$log_file"
    return 1
  fi
  if ! systemctl is-active --quiet "$service"; then
    systemctl stop "$service" >/dev/null 2>&1 || true
    xiao_service_diagnostics "$service" "$log_file"
    return 1
  fi
}

xiao_install_command() {
  local app_dir="$XIAO_ROOT/app"
  local runtime_script="$app_dir/install.sh"
  local runtime_tmp

  install -d -o root -g root -m 0750 "$app_dir"
  runtime_tmp="$(mktemp "$app_dir/.xiao.XXXXXX")"

  if ! xiao_emit_runtime_script "$runtime_tmp"; then
    rm -f -- "$runtime_tmp"
    xiao_die "Unable to generate the managed single-file script."
  fi
  if ! bash -n "$runtime_tmp"; then
    rm -f -- "$runtime_tmp"
    xiao_die "The generated managed script failed Bash syntax validation."
  fi

  install -o root -g root -m 0755 "$runtime_tmp" "$runtime_script"
  rm -f -- "$runtime_tmp"

  cat > "$XIAO_COMMAND" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec "$runtime_script" "\$@"
EOF
  chown root:root "$XIAO_COMMAND"
  chmod 0755 "$XIAO_COMMAND"
}

# --- upstream: lib/xray.sh ---
xiao_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    uuidgen | tr '[:upper:]' '[:lower:]'
  else
    od -An -tx1 -N16 /dev/urandom | tr -d ' \n' | sed -E 's/(.{8})(.{4})(.{4})(.{4})(.{12})/\1-\2-\3-\4-\5/'
  fi
}

xiao_xray_keys() {
  local output private public
  if ! output="$("$XIAO_BIN_DIR/xray" x25519 2>/dev/null)"; then
    xiao_die "无法生成 Reality X25519 密钥。"
  fi
  private="$(awk -F':[[:space:]]*' '/^(PrivateKey|Private key):/ {print $2; exit}' <<<"$output")"
  public="$(awk -F':[[:space:]]*' '/^(Password \(PublicKey\)|Public key):/ {print $2; exit}' <<<"$output")"
  [[ -n "$private" && -n "$public" ]] || xiao_die "无法生成 Reality X25519 密钥。"
  printf '%s %s\n' "$private" "$public"
}

xiao_parse_reality_target() {
  local target="$1" host port
  if [[ "$target" == \[*\]:* ]]; then
    host="${target%%]*}"
    host="${host#\[}"
    port="${target##*:}"
  else
    [[ "$target" == *:* && "${target%:*}" != *:* ]] || xiao_die "--reality-target 必须使用 HOST:PORT；IPv6 必须写成 [IPv6]:PORT。"
    host="${target%:*}"
    port="${target##*:}"
  fi
  host="$(xiao_normalize_server_host "$host")"
  xiao_validate_port "$port"
  printf '%s %s\n' "$host" "$port"
}

xiao_validate_reality_sni() {
  local sni="$1"
  xiao_is_ascii_domain "$sni" || xiao_die "--reality-sni 必须是与 target 证书匹配的 ASCII/Punycode 域名：$sni"
}

xiao_reality_probe_target() (
  local target="$1" sni="$2" mode="${3:-required}"
  local parsed target_host target_port connect_host server_host cert_file probe_file probe_timeout exit_code
  parsed="$(xiao_parse_reality_target "$target")" || {
    [[ "$mode" == "candidate" ]] && return 1
    exit 1
  }
  read -r target_host target_port <<<"$parsed"
  [[ -n "$target_host" && -n "$target_port" ]] || return 1
  if ! xiao_validate_reality_sni "$sni"; then
    [[ "$mode" == "candidate" ]] && return 1
    exit 1
  fi
  case "$target_host" in
    127.*|0.0.0.0|::1|::|localhost|*.localhost)
      [[ "$mode" == "candidate" ]] && return 1
      xiao_die "Reality target 不得指向本机回环地址：$target"
      ;;
  esac
  server_host="$(xiao_state_get '.server_host')"
  if [[ -n "$server_host" && "$(xiao_normalize_server_host "$server_host")" == "$target_host" ]]; then
    [[ "$mode" == "candidate" ]] && return 1
    xiao_die "Reality target 不得指向 VPS 自身：$target"
  fi
  if command -v getent >/dev/null 2>&1 && [[ -n "$server_host" ]] &&
    { xiao_is_ipv4 "$server_host" || xiao_is_ipv6 "$server_host"; }; then
    if {
      getent ahosts "$target_host" 2>/dev/null || true
      getent ahostsv6 "$target_host" 2>/dev/null || true
    } | awk '{print $1}' | grep -Fixq "$server_host"; then
      [[ "$mode" == "candidate" ]] && return 1
      xiao_die "Reality target 解析到 VPS 自身地址：$target"
    fi
  fi
  connect_host="$target_host"
  [[ "$target_host" != *:* ]] || connect_host="[$target_host]"
  cert_file="$(mktemp)"
  probe_file="$(mktemp)"
  trap 'exit_code=$?; rm -f -- "$cert_file" "$probe_file"; exit "$exit_code"' EXIT
  probe_timeout=15
  [[ "$mode" != "candidate" ]] || probe_timeout=6
  if [[ "$mode" == "candidate" ]]; then
    if ! timeout "$probe_timeout" openssl s_client -connect "$connect_host:$target_port" -servername "$sni" -tls1_3 -alpn h2 -showcerts </dev/null 2>/dev/null |
      tee "$probe_file" | openssl x509 -outform PEM > "$cert_file"; then
      return 1
    fi
    if ! grep -Fq 'ALPN protocol: h2' "$probe_file"; then
      return 1
    fi
  elif ! timeout "$probe_timeout" openssl s_client -connect "$connect_host:$target_port" -servername "$sni" -tls1_3 -showcerts </dev/null 2>/dev/null |
    openssl x509 -outform PEM > "$cert_file"; then
    xiao_die "Reality target TCP/TLS 1.3 探测失败：$target（SNI: $sni）。"
  fi
  if ! openssl x509 -in "$cert_file" -noout -checkhost "$sni" >/dev/null 2>&1; then
    [[ "$mode" == "candidate" ]] && return 1
    xiao_die "Reality SNI 不在 target 返回证书的 SAN 中：$sni"
  fi
)

xiao_select_reality_target() {
  local candidate candidate_sni
  local -a candidates=()
  read -r -a candidates <<< "$REALITY_TARGET_CANDIDATES"
  for candidate in "${candidates[@]}"; do
    candidate_sni="${candidate%:*}"
    xiao_info "自动探测 Reality target：$candidate"
    if xiao_reality_probe_target "$candidate" "$candidate_sni" candidate; then
      XIAO_SELECTED_REALITY_TARGET="$candidate"
      XIAO_SELECTED_REALITY_SNI="$candidate_sni"
      xiao_info "已选择 Reality target：$candidate"
      return 0
    fi
  done
  xiao_die "没有候选 Reality target 通过 TLS 1.3、H2 和证书校验；请使用 --reality-target/--reality-sni 显式指定。"
}

xiao_xray_render_config() {
  local uuid="$1" private_key="$2" short_id="$3" port="$4" target="$5" sni="$6"
  jq -n \
    --arg log_dir "$XIAO_XRAY_LOG_DIR" --arg uuid "$uuid" --arg private_key "$private_key" \
    --arg short_id "$short_id" --arg target "$target" --arg sni "$sni" --argjson port "$port" \
    '{
      log:{loglevel:"warning",access:"none",error:($log_dir + "/error.log")},
      inbounds:[{
        listen:"0.0.0.0",port:$port,protocol:"vless",
        settings:{clients:[{id:$uuid,flow:"xtls-rprx-vision"}],decryption:"none"},
        streamSettings:{network:"tcp",security:"reality",realitySettings:{
          show:false,target:$target,serverNames:[$sni],privateKey:$private_key,shortIds:[$short_id]
        }}
      }],
      outbounds:[{protocol:"freedom",tag:"direct"}]
    }'
}

xiao_configure_xray() {
  local requested_target="${1:-}" requested_sni="${2:-}"
  local uuid private_key public_key short_id port existing target sni tmp
  existing="$(xiao_state_get '.reality.uuid')"
  uuid="${existing:-$(xiao_uuid)}"
  private_key="$(xiao_state_get '.reality.private_key')"
  public_key="$(xiao_state_get '.reality.public_key')"
  if [[ -z "$private_key" || -z "$public_key" ]]; then
    read -r private_key public_key < <(xiao_xray_keys)
  fi
  short_id="$(xiao_state_get '.reality.short_id')"
  [[ -n "$short_id" ]] || short_id="$(openssl rand -hex 8)"
  port="$(xiao_state_get '.reality.port')"
  [[ -n "$port" ]] || port="$(xiao_choose_port "Reality" tcp)"
  target="${requested_target:-$(xiao_state_get '.reality.target')}"
  sni="${requested_sni:-$(xiao_state_get '.reality.sni')}"
  if [[ -z "$target" && -z "$sni" ]]; then
    xiao_select_reality_target
    target="$XIAO_SELECTED_REALITY_TARGET"
    sni="$XIAO_SELECTED_REALITY_SNI"
  elif [[ -z "$target" || -z "$sni" ]]; then
    xiao_die "Reality target 和 SNI 必须同时提供；请同时设置 --reality-target 与 --reality-sni。"
  fi

  xiao_reality_probe_target "$target" "$sni"
  xiao_require_managed_path "$XIAO_XRAY_CONFIG_DIR/config.json"
  tmp="$(mktemp "$XIAO_XRAY_CONFIG_DIR/.config.XXXXXX")"
  chmod 0640 "$tmp"
  if ! xiao_xray_render_config "$uuid" "$private_key" "$short_id" "$port" "$target" "$sni" > "$tmp" ||
    ! jq empty "$tmp"; then
    rm -f -- "$tmp"
    xiao_die "生成 Reality 配置失败。"
  fi
  if ! "$XIAO_BIN_DIR/xray" run -test -config "$tmp" >"$XIAO_LOG_DIR/xray-config-test.log" 2>&1; then
    rm -f -- "$tmp"
    xiao_die "Reality 配置测试失败，未启动服务。日志：$XIAO_LOG_DIR/xray-config-test.log"
  fi
  mv -f -- "$tmp" "$XIAO_XRAY_CONFIG_DIR/config.json"
  xiao_apply_xray_permissions

  xiao_state_set_string '.reality.uuid' "$uuid"
  xiao_state_set_string '.reality.private_key' "$private_key"
  xiao_state_set_string '.reality.public_key' "$public_key"
  xiao_state_set_string '.reality.short_id' "$short_id"
  xiao_state_set_number '.reality.port' "$port"
  xiao_state_set_string '.reality.sni' "$sni"
  xiao_state_set_string '.reality.target' "$target"
  xiao_state_set_string '.reality.dest' "$target"
  xiao_state_set_string '.reality.fingerprint' "$REALITY_FINGERPRINT"
}

# --- upstream: lib/hysteria2.sh ---
xiao_random_password() {
  openssl rand -base64 32 | tr -d '=+/[:space:]' | cut -c1-32
}

xiao_cert_fingerprint_colon() {
  openssl x509 -noout -fingerprint -sha256 -in "$1" | sed -E 's/^sha256 Fingerprint=//I'
}

xiao_cert_spki_sha256_base64() {
  openssl x509 -in "$1" -pubkey -noout |
    openssl pkey -pubin -outform der |
    openssl dgst -sha256 -binary |
    openssl enc -base64 -A
}

xiao_validate_https_url() {
  local url="$1"
  [[ "$url" =~ ^https://[^[:space:]]+$ ]] ||
    xiao_die "Hysteria2 伪装地址必须是无空白字符的 HTTPS URL：$url"
  [[ "$url" != *"@"* ]] ||
    xiao_die "Hysteria2 伪装地址不得包含用户名或密码。"
}

xiao_validate_acme_email() {
  local email="$1"
  [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] ||
    xiao_die "ACME 邮箱格式无效：$email"
}

xiao_validate_certificate_pair() {
  local cert="$1" key="$2" domain="$3" cert_pub key_pub
  [[ -f "$cert" && -s "$cert" ]] ||
    xiao_die "证书文件不存在或为空：$cert"
  [[ -f "$key" && -s "$key" ]] ||
    xiao_die "证书私钥不存在或为空：$key"
  openssl x509 -in "$cert" -noout >/dev/null 2>&1 ||
    xiao_die "无法解析 Hysteria2 证书：$cert"
  openssl pkey -in "$key" -passin pass: -noout >/dev/null 2>&1 ||
    xiao_die "无法解析 Hysteria2 未加密私钥：$key"
  openssl x509 -in "$cert" -noout -checkhost "$domain" >/dev/null 2>&1 ||
    xiao_die "Hysteria2 域名不在证书 SAN 中：$domain"
  openssl x509 -in "$cert" -noout -checkend 86400 >/dev/null 2>&1 ||
    xiao_die "Hysteria2 证书将在 24 小时内过期：$cert"
  cert_pub="$(
    openssl x509 -in "$cert" -pubkey -noout |
      openssl pkey -pubin -outform der 2>/dev/null |
      sha256sum | awk '{print $1}'
  )"
  key_pub="$(
    openssl pkey -in "$key" -passin pass: -pubout -outform der 2>/dev/null |
      sha256sum | awk '{print $1}'
  )"
  [[ -n "$cert_pub" && "$cert_pub" == "$key_pub" ]] ||
    xiao_die "Hysteria2 证书与私钥不匹配。"
}

xiao_install_custom_certificate_pair() (
  local source_cert="$1" source_key="$2" domain="$3" tmp replacement_cert replacement_key exit_code
  xiao_require_managed_path "$XIAO_CERT_DIR/hysteria2.crt"
  xiao_require_managed_path "$XIAO_CERT_DIR/hysteria2.key"
  xiao_validate_certificate_pair "$source_cert" "$source_key" "$domain"
  tmp="$(mktemp -d)"
  replacement_cert="$XIAO_CERT_DIR/.hysteria2.crt.new.$$"
  replacement_key="$XIAO_CERT_DIR/.hysteria2.key.new.$$"
  trap 'exit_code=$?; rm -f -- "$replacement_cert" "$replacement_key"; rm -rf -- "$tmp"; exit "$exit_code"' EXIT
  cp -- "$source_cert" "$tmp/cert"
  cp -- "$source_key" "$tmp/key"
  install -o root -g "$XIAO_HYSTERIA_USER" -m 0640 "$tmp/cert" "$replacement_cert"
  install -o root -g "$XIAO_HYSTERIA_USER" -m 0640 "$tmp/key" "$replacement_key"
  mv -f "$replacement_cert" "$XIAO_CERT_DIR/hysteria2.crt"
  mv -f "$replacement_key" "$XIAO_CERT_DIR/hysteria2.key"
)

xiao_generate_self_signed_certificate() (
  local domain="$1" cert_destination="${2:-$XIAO_CERT_DIR/hysteria2.crt}"
  local key_destination="${3:-$XIAO_CERT_DIR/hysteria2.key}"
  local tmp replacement_cert replacement_key exit_code
  xiao_require_managed_path "$cert_destination"
  xiao_require_managed_path "$key_destination"
  tmp="$(mktemp -d)"
  replacement_cert="${cert_destination}.new.$$"
  replacement_key="${key_destination}.new.$$"
  trap 'exit_code=$?; rm -f -- "$replacement_cert" "$replacement_key"; rm -rf -- "$tmp"; exit "$exit_code"' EXIT
  openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$tmp/key" \
    -out "$tmp/cert" \
    -subj "/CN=$domain" \
    -addext "subjectAltName=DNS:$domain" >/dev/null 2>&1
  install -o root -g "$XIAO_HYSTERIA_USER" -m 0640 "$tmp/cert" "$replacement_cert"
  install -o root -g "$XIAO_HYSTERIA_USER" -m 0640 "$tmp/key" "$replacement_key"
  mv -f "$replacement_cert" "$cert_destination"
  mv -f "$replacement_key" "$key_destination"
)

xiao_ech_config_from_pem() {
  local pem="$1"
  awk '
    /-----BEGIN ECH CONFIGS-----/ { capture=1; next }
    /-----END ECH CONFIGS-----/ { capture=0 }
    capture { printf "%s", $0 }
  ' "$pem"
}

xiao_generate_ech_keypair() (
  local public_name="$1" destination="$2" asset expected url tmp extracted binary config replacement exit_code
  asset="$(xiao_sing_box_ech_asset)"
  xiao_require_managed_path "$destination"
  [[ ! -L "$destination" ]] || xiao_die "ECH 目标路径不得是符号链接：$destination"
  expected="$(xiao_sing_box_ech_sha256)"
  url="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_ECH_VERSION}/${asset}"
  tmp="$(mktemp -d)"
  replacement="$XIAO_CERT_DIR/.hysteria2-ech.pem.new.$$"
  trap 'exit_code=$?; rm -f -- "$replacement"; rm -rf -- "$tmp"; exit "$exit_code"' EXIT
  xiao_info "按需下载固定版本 sing-box 生成 ECH：v$SING_BOX_ECH_VERSION / $asset"
  xiao_download "$url" "$tmp/$asset"
  xiao_verify_sha256 "$tmp/$asset" "$expected"
  tar -xzf "$tmp/$asset" -C "$tmp"
  extracted="${asset%.tar.gz}"
  binary="$tmp/$extracted/sing-box"
  [[ -x "$binary" ]] || xiao_die "sing-box ECH 生成工具缺少可执行文件。"
  "$binary" generate ech-keypair "$public_name" > "$tmp/ech.pem"
  grep -Fq -- '-----BEGIN ECH CONFIGS-----' "$tmp/ech.pem" ||
    xiao_die "sing-box 未生成 ECH CONFIGS。"
  grep -Fq -- '-----BEGIN ECH KEYS-----' "$tmp/ech.pem" ||
    xiao_die "sing-box 未生成 ECH KEYS。"
  config="$(xiao_ech_config_from_pem "$tmp/ech.pem")"
  [[ -n "$config" ]] || xiao_die "无法提取 ECH 客户端配置。"
  install -o root -g "$XIAO_HYSTERIA_USER" -m 0640 "$tmp/ech.pem" "$replacement"
  mv -f "$replacement" "$destination"
)

xiao_hysteria_render_config() {
  local password="$1" port="$2" cert_mode="$3" sni="$4" cert="$5" key="$6"
  local acme_email="$7" masquerade_url="$8" ech_key_path="$9"
  printf 'listen: :%s\n' "$port"
  case "$cert_mode" in
    self-signed|custom)
      cat <<EOF
tls:
  cert: $(xiao_yaml_quote "$cert")
  key: $(xiao_yaml_quote "$key")
  sniGuard: strict
EOF
      ;;
    acme-http)
      cat <<EOF
acme:
  domains:
    - $(xiao_yaml_quote "$sni")
  email: $(xiao_yaml_quote "$acme_email")
  ca: letsencrypt
  dir: $(xiao_yaml_quote "$XIAO_ACME_DIR")
  type: http
  http:
    altPort: 80
EOF
      ;;
    *) xiao_die "未知 Hysteria2 证书模式：$cert_mode" ;;
  esac
  if [[ -n "$ech_key_path" ]]; then
    cat <<EOF
ech:
  keyPath: $(xiao_yaml_quote "$ech_key_path")
EOF
  fi
  cat <<EOF
auth:
  type: password
  password: $(xiao_yaml_quote "$password")
congestion:
  type: bbr
  bbrProfile: standard
masquerade:
  type: proxy
  proxy:
    url: $(xiao_yaml_quote "$masquerade_url")
    rewriteHost: true
EOF
}

xiao_configure_hysteria2() {
  local password port existing_port cert key fingerprint spki cert_mode existing_mode sni masquerade_url acme_email port_owner
  local ech_enabled ech_mode ech_public_name ech_key_path ech_config tmp
  password="$(xiao_state_get '.hysteria2.password')"
  [[ -n "$password" ]] || password="$(xiao_random_password)"
  existing_port="$(xiao_state_get '.hysteria2.port')"
  port="${XIAO_HYSTERIA_PORT:-}"
  [[ -n "$port" ]] || port="$existing_port"
  [[ -n "$port" ]] || port="$(xiao_choose_port "Hysteria2" udp)"
  xiao_validate_port "$port"
  if [[ -n "${XIAO_HYSTERIA_PORT:-}" && "$port" != "$existing_port" ]] &&
    xiao_port_in_use "$port" udp; then
    port_owner="$(xiao_port_owner "$port" udp)"
    xiao_die "Hysteria2 端口 $port/UDP 已被 $port_owner 占用。"
  fi

  cert="$XIAO_CERT_DIR/hysteria2.crt"
  key="$XIAO_CERT_DIR/hysteria2.key"
  existing_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  [[ -n "$existing_mode" ]] || existing_mode="self-signed"
  cert_mode="${XIAO_HYSTERIA_CERT_MODE:-}"
  if [[ -z "$cert_mode" && -n "${XIAO_HYSTERIA_DOMAIN:-}" ]]; then
    if [[ -n "${XIAO_HYSTERIA_ACME_EMAIL:-}" ]]; then
      cert_mode="acme-http"
    elif [[ -n "${XIAO_HYSTERIA_CERT:-}" || -n "${XIAO_HYSTERIA_KEY:-}" ]]; then
      cert_mode="custom"
    else
      xiao_die "--hysteria-domain 需要同时指定证书模式及其参数。"
    fi
  fi
  cert_mode="${cert_mode:-$existing_mode}"
  case "$cert_mode" in
    self-signed|acme-http|custom) ;;
    *) xiao_die "--hysteria-cert-mode 仅支持 self-signed、acme-http 或 custom。" ;;
  esac

  sni="${XIAO_HYSTERIA_DOMAIN:-}"
  [[ -n "$sni" ]] || sni="$(xiao_state_get '.hysteria2.sni')"
  [[ -n "$sni" ]] || sni="$HYSTERIA_DEFAULT_SNI"
  xiao_is_ascii_domain "$sni" || xiao_die "Hysteria2 域名必须是 ASCII/Punycode 域名：$sni"
  masquerade_url="${XIAO_HYSTERIA_MASQUERADE_URL:-}"
  [[ -n "$masquerade_url" ]] || masquerade_url="$(xiao_state_get '.hysteria2.masquerade_url')"
  masquerade_url="${masquerade_url:-$HYSTERIA_DEFAULT_MASQUERADE_URL}"
  xiao_validate_https_url "$masquerade_url"

  acme_email=""
  fingerprint=""
  spki=""
  case "$cert_mode" in
    self-signed)
      [[ -z "${XIAO_HYSTERIA_ACME_EMAIL:-}${XIAO_HYSTERIA_CERT:-}${XIAO_HYSTERIA_KEY:-}" ]] ||
        xiao_die "self-signed 模式不能同时使用 ACME 邮箱或自定义证书参数。"
      if [[ ! -s "$cert" || ! -s "$key" ]] ||
        ! openssl x509 -in "$cert" -noout -checkhost "$sni" >/dev/null 2>&1; then
        xiao_generate_self_signed_certificate "$sni"
      fi
      xiao_validate_certificate_pair "$cert" "$key" "$sni"
      fingerprint="$(xiao_cert_fingerprint_colon "$cert")"
      spki="$(xiao_cert_spki_sha256_base64 "$cert")"
      ;;
    custom)
      [[ -z "${XIAO_HYSTERIA_ACME_EMAIL:-}" ]] ||
        xiao_die "custom 模式不能使用 --hysteria-acme-email。"
      if [[ -n "${XIAO_HYSTERIA_CERT:-}" || -n "${XIAO_HYSTERIA_KEY:-}" ]]; then
        [[ -n "${XIAO_HYSTERIA_CERT:-}" && -n "${XIAO_HYSTERIA_KEY:-}" ]] ||
          xiao_die "custom 模式必须同时指定 --hysteria-cert 和 --hysteria-key。"
        xiao_install_custom_certificate_pair "$XIAO_HYSTERIA_CERT" "$XIAO_HYSTERIA_KEY" "$sni"
      fi
      xiao_validate_certificate_pair "$cert" "$key" "$sni"
      fingerprint="$(xiao_cert_fingerprint_colon "$cert")"
      spki="$(xiao_cert_spki_sha256_base64 "$cert")"
      ;;
    acme-http)
      [[ "$sni" != *.local ]] || xiao_die "ACME 模式不能使用 .local 域名。"
      [[ -z "${XIAO_HYSTERIA_CERT:-}${XIAO_HYSTERIA_KEY:-}" ]] ||
        xiao_die "acme-http 模式不能同时使用自定义证书文件。"
      acme_email="${XIAO_HYSTERIA_ACME_EMAIL:-}"
      [[ -n "$acme_email" ]] || acme_email="$(xiao_state_get '.hysteria2.acme.email')"
      [[ -n "$acme_email" ]] || xiao_die "acme-http 模式需要 --hysteria-acme-email。"
      xiao_validate_acme_email "$acme_email"
      if xiao_port_in_use 80 tcp; then
        port_owner="$(xiao_port_owner 80 tcp)"
        [[ "$port_owner" == "hysteria" ]] ||
          xiao_die "ACME HTTP-01 需要 80/TCP，但该端口已被 $port_owner 占用。可改用 custom 模式传入 DNS-01 证书。"
      fi
      ;;
  esac

  ech_mode="${XIAO_HYSTERIA_ECH_MODE:-preserve}"
  ech_enabled="$(xiao_state_get '.hysteria2.ech.enabled')"
  [[ "$ech_enabled" == "true" ]] || ech_enabled="false"
  case "$ech_mode" in
    enable) ech_enabled="true" ;;
    disable) ech_enabled="false" ;;
    preserve) ;;
    *) xiao_die "内部 ECH 模式无效：$ech_mode" ;;
  esac
  ech_public_name="${XIAO_HYSTERIA_ECH_PUBLIC_NAME:-}"
  [[ -n "$ech_public_name" ]] || ech_public_name="$(xiao_state_get '.hysteria2.ech.public_name')"
  ech_key_path=""
  ech_config=""
  if [[ "$ech_enabled" == "true" ]]; then
    [[ "$cert_mode" != "self-signed" ]] ||
      xiao_die "ECH 要求公共可信证书；不能与 self-signed 模式组合。"
    [[ -n "$ech_public_name" ]] || xiao_die "启用 ECH 需要 --hysteria-ech-public-name。"
    xiao_is_ascii_domain "$ech_public_name" ||
      xiao_die "ECH public name 必须是 ASCII/Punycode 域名：$ech_public_name"
    ech_key_path="$XIAO_CERT_DIR/hysteria2-ech.pem"
    if [[ ! -s "$ech_key_path" ||
      "$ech_public_name" != "$(xiao_state_get '.hysteria2.ech.public_name')" ]]; then
      xiao_generate_ech_keypair "$ech_public_name" "$ech_key_path"
    fi
    ech_config="$(xiao_ech_config_from_pem "$ech_key_path")"
    [[ -n "$ech_config" ]] || xiao_die "ECH 密钥存在但无法提取客户端配置。"
  else
    xiao_require_managed_path "$XIAO_CERT_DIR/hysteria2-ech.pem"
    rm -f -- "$XIAO_CERT_DIR/hysteria2-ech.pem"
  fi

  xiao_require_managed_path "$XIAO_HYSTERIA_CONFIG_DIR/config.yaml"
  tmp="$(mktemp "$XIAO_HYSTERIA_CONFIG_DIR/.config.XXXXXX")"
  chmod 0640 "$tmp"
  if ! xiao_hysteria_render_config \
    "$password" "$port" "$cert_mode" "$sni" "$cert" "$key" \
    "$acme_email" "$masquerade_url" "$ech_key_path" > "$tmp" ||
    ! xiao_validate_yaml_basic "$tmp"; then
    rm -f -- "$tmp"
    xiao_die "生成 Hysteria2 配置失败。"
  fi
  mv -f -- "$tmp" "$XIAO_HYSTERIA_CONFIG_DIR/config.yaml"
  xiao_apply_hysteria_permissions

  xiao_state_set_string '.hysteria2.password' "$password"
  xiao_state_set_number '.hysteria2.port' "$port"
  xiao_state_set_string '.hysteria2.cert_mode' "$cert_mode"
  xiao_state_set_string '.hysteria2.sni' "$sni"
  xiao_state_set_string '.hysteria2.masquerade_url' "$masquerade_url"
  xiao_state_set_string '.hysteria2.acme.email' "$acme_email"
  if [[ "$cert_mode" == "acme-http" ]]; then
    xiao_state_set_string '.hysteria2.cert' ""
    xiao_state_set_string '.hysteria2.key' ""
  else
    xiao_state_set_string '.hysteria2.cert' "$cert"
    xiao_state_set_string '.hysteria2.key' "$key"
  fi
  xiao_state_set_string '.hysteria2.cert_fingerprint_sha256' "$fingerprint"
  xiao_state_set_string '.hysteria2.spki_sha256_base64' "$spki"
  xiao_state_set_bool '.hysteria2.ech.enabled' "$ech_enabled"
  xiao_state_set_string '.hysteria2.ech.public_name' "$ech_public_name"
  xiao_state_set_string '.hysteria2.ech.key_path' "$ech_key_path"
  xiao_state_set_string '.hysteria2.ech.config' "$ech_config"
}

xiao_hysteria_render_fallback_config() {
  local password="$1" obfs_password="$2" port="$3" sni="$4" cert="$5" key="$6" masquerade_url="$7"
  cat <<EOF
listen: :$port
tls:
  cert: $(xiao_yaml_quote "$cert")
  key: $(xiao_yaml_quote "$key")
  sniGuard: strict
obfs:
  type: salamander
  salamander:
    password: $(xiao_yaml_quote "$obfs_password")
auth:
  type: password
  password: $(xiao_yaml_quote "$password")
congestion:
  type: bbr
  bbrProfile: standard
masquerade:
  type: proxy
  proxy:
    url: $(xiao_yaml_quote "$masquerade_url")
    rewriteHost: true
EOF
}

xiao_configure_hysteria2_fallback() {
  local requested_mode enabled main_port port existing_port password obfs_password sni masquerade_url
  local cert key fingerprint spki hop_ports hop_mode hop_start hop_end port_owner tmp
  requested_mode="${XIAO_HYSTERIA_FALLBACK_MODE:-preserve}"
  enabled="$(xiao_state_get '.hysteria2.fallback.enabled')"
  [[ "$enabled" == "true" ]] || enabled="false"
  case "$requested_mode" in
    enable) enabled="true" ;;
    disable) enabled="false" ;;
    preserve) ;;
    *) xiao_die "内部 Hysteria2 备用模式无效：$requested_mode" ;;
  esac
  xiao_state_set_bool '.hysteria2.fallback.enabled' "$enabled"
  if [[ "$enabled" != "true" ]]; then
    return 0
  fi

  main_port="$(xiao_state_get '.hysteria2.port')"
  existing_port="$(xiao_state_get '.hysteria2.fallback.port')"
  port="${XIAO_HYSTERIA_FALLBACK_PORT:-$existing_port}"
  [[ -n "$port" ]] || port="$(xiao_choose_fallback_port "$main_port")"
  xiao_validate_port "$port"
  [[ "$port" != "$main_port" ]] ||
    xiao_die "Hysteria2 主服务与备用服务不能使用相同 UDP 端口：$port"
  if [[ -n "${XIAO_HYSTERIA_FALLBACK_PORT:-}" &&
    "$port" != "$existing_port" ]] &&
    xiao_port_in_use "$port" udp; then
    port_owner="$(xiao_port_owner "$port" udp)"
    xiao_die "Hysteria2 备用端口 $port/UDP 已被 $port_owner 占用。"
  fi

  password="$(xiao_state_get '.hysteria2.fallback.password')"
  [[ -n "$password" ]] || password="$(xiao_random_password)"
  obfs_password="$(xiao_state_get '.hysteria2.fallback.obfs_password')"
  [[ -n "$obfs_password" ]] || obfs_password="$(xiao_random_password)"
  sni="$(xiao_state_get '.hysteria2.sni')"
  masquerade_url="$(xiao_state_get '.hysteria2.masquerade_url')"
  cert="$XIAO_CERT_DIR/hysteria2-fallback.crt"
  key="$XIAO_CERT_DIR/hysteria2-fallback.key"
  if [[ ! -s "$cert" || ! -s "$key" ]] ||
    ! openssl x509 -in "$cert" -noout -checkhost "$sni" >/dev/null 2>&1; then
    xiao_generate_self_signed_certificate "$sni" "$cert" "$key"
  fi
  xiao_validate_certificate_pair "$cert" "$key" "$sni"
  fingerprint="$(xiao_cert_fingerprint_colon "$cert")"
  spki="$(xiao_cert_spki_sha256_base64 "$cert")"

  hop_mode="${XIAO_HYSTERIA_HOP_MODE:-preserve}"
  hop_ports="$(xiao_state_get '.hysteria2.fallback.hop_ports')"
  case "$hop_mode" in
    set) hop_ports="${XIAO_HYSTERIA_HOP_PORTS:-}" ;;
    disable) hop_ports="" ;;
    preserve) ;;
    *) xiao_die "内部端口跳跃模式无效：$hop_mode" ;;
  esac
  if [[ -n "$hop_ports" ]]; then
    xiao_validate_port_range "$hop_ports"
    hop_start="${hop_ports%-*}"
    hop_end="${hop_ports#*-}"
    if [[ "$main_port" -ge "$hop_start" && "$main_port" -le "$hop_end" ]]; then
      xiao_die "端口跳跃范围 $hop_ports 包含 Hysteria2 主端口 $main_port，会劫持主链路。"
    fi
  fi

  xiao_require_managed_path "$XIAO_HYSTERIA_CONFIG_DIR/fallback.yaml"
  tmp="$(mktemp "$XIAO_HYSTERIA_CONFIG_DIR/.fallback.XXXXXX")"
  chmod 0640 "$tmp"
  if ! xiao_hysteria_render_fallback_config \
    "$password" "$obfs_password" "$port" "$sni" "$cert" "$key" "$masquerade_url" > "$tmp" ||
    ! xiao_validate_yaml_basic "$tmp"; then
    rm -f -- "$tmp"
    xiao_die "生成 Hysteria2 备用配置失败。"
  fi
  mv -f -- "$tmp" "$XIAO_HYSTERIA_CONFIG_DIR/fallback.yaml"
  xiao_apply_hysteria_permissions

  xiao_state_set_string '.hysteria2.fallback.type' "salamander"
  xiao_state_set_number '.hysteria2.fallback.port' "$port"
  xiao_state_set_string '.hysteria2.fallback.password' "$password"
  xiao_state_set_string '.hysteria2.fallback.obfs_password' "$obfs_password"
  xiao_state_set_string '.hysteria2.fallback.cert' "$cert"
  xiao_state_set_string '.hysteria2.fallback.key' "$key"
  xiao_state_set_string '.hysteria2.fallback.cert_fingerprint_sha256' "$fingerprint"
  xiao_state_set_string '.hysteria2.fallback.spki_sha256_base64' "$spki"
  xiao_state_set_string '.hysteria2.fallback.hop_ports' "$hop_ports"
}

# --- upstream: lib/validate.sh ---
xiao_validate_yaml_basic() {
  local file="$1"
  awk '
    /^[[:space:]]*\t/ { exit 2 }
    /^[^#[:space:]][^:]*$/ { exit 3 }
    { next }
  ' "$file" || xiao_die "YAML 基础语法检查失败：$file"
}

xiao_validate_outputs() {
  local file cert_mode expected_nodes=0
  for file in sing-box-outbounds-modern.json sing-box-complete-modern.json sing-box-outbounds-legacy.json sing-box-complete-legacy.json \
    sing-box-outbounds.json sing-box-complete.json; do
    jq empty "$XIAO_OUTPUT_DIR/$file"
  done
  xiao_validate_yaml_basic "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  xiao_validate_yaml_basic "$XIAO_OUTPUT_DIR/mihomo-complete.yaml"
  for file in share-links.txt \
    subscription-recommended-raw.txt subscription-recommended-base64.txt subscription-compat-raw.txt subscription-compat-base64.txt \
    subscription-raw.txt subscription-base64.txt mihomo-complete.yaml mihomo-provider.yaml \
    sing-box-complete-modern.json sing-box-outbounds-modern.json sing-box-complete-legacy.json sing-box-outbounds-legacy.json \
    sing-box-complete.json sing-box-outbounds.json install-summary.txt; do
    [[ -s "$XIAO_OUTPUT_DIR/$file" ]] || xiao_die "输出文件缺失或为空：$file"
  done
  if xiao_protocol_enabled reality; then
    [[ -s "$XIAO_OUTPUT_DIR/reality.txt" ]] || xiao_die "Reality 输出文件缺失。"
    expected_nodes=$((expected_nodes + 1))
  fi
  if xiao_protocol_enabled hysteria2; then
    for file in hysteria2.txt hysteria2-secure.txt hysteria2-compat.txt hysteria2-hy2-alias.txt; do
      [[ -s "$XIAO_OUTPUT_DIR/$file" ]] || xiao_die "Hysteria2 输出文件缺失：$file"
    done
    expected_nodes=$((expected_nodes + 1))
  fi
  for file in subscription-recommended-raw.txt subscription-compat-raw.txt subscription-raw.txt; do
    [[ "$(wc -l < "$XIAO_OUTPUT_DIR/$file" | tr -d ' ')" == "$expected_nodes" ]] || xiao_die "订阅节点数量不正确：$file"
    [[ "$(cut -d'#' -f2- "$XIAO_OUTPUT_DIR/$file" | sort -u | wc -l | tr -d ' ')" == "$expected_nodes" ]] || xiao_die "订阅包含重复节点名称：$file"
  done
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  if xiao_protocol_enabled hysteria2 && [[ "$cert_mode" == "self-signed" ]]; then
    jq -e '.[] | select(.tag == "Xiao-Hysteria2") | .tls.certificate_public_key_sha256 | type == "array" and length == 1' \
      "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" >/dev/null
    jq -e '.[] | select(.tag == "Xiao-Hysteria2") | .tls | has("certificate_public_key_sha256") | not' \
      "$XIAO_OUTPUT_DIR/sing-box-outbounds-legacy.json" >/dev/null
  elif xiao_protocol_enabled hysteria2; then
    jq -e '.[] | select(.tag == "Xiao-Hysteria2") | .tls.insecure == false and (.tls | has("certificate_public_key_sha256") | not)' \
      "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" >/dev/null
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.ech.enabled')" == "true" ]]; then
    [[ -s "$XIAO_OUTPUT_DIR/hysteria2-ech.txt" ]] ||
      xiao_die "ECH 已启用但客户端链接缺失。"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    [[ -s "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt" ]] ||
      xiao_die "Hysteria2 备用服务已启用但客户端链接缺失。"
    grep -Fq 'obfs=salamander' "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt" ||
      xiao_die "Hysteria2 备用链接缺少 Salamander 参数。"
    jq -e '
      .[] | select(.tag == "Xiao-Hysteria2-Fallback") |
      .obfs.type == "salamander" and
      (.obfs.password | type == "string" and length > 0) and
      (.tls.certificate_public_key_sha256 | type == "array" and length == 1)
    ' "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" >/dev/null ||
      xiao_die "sing-box modern 备用节点配置无效。"
    jq -e '
      .[] | select(.tag == "Xiao-Hysteria2-Fallback") |
      (.tls | has("certificate_public_key_sha256") | not)
    ' "$XIAO_OUTPUT_DIR/sing-box-outbounds-legacy.json" >/dev/null ||
      xiao_die "sing-box legacy 备用节点配置无效。"
    grep -Fq 'Xiao-Hysteria2-Fallback' "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" ||
      xiao_die "Mihomo 备用节点配置缺失。"
  fi
  if grep -r "private_key\\|privateKey" "$XIAO_OUTPUT_DIR" >/dev/null 2>&1; then
    xiao_die "输出目录疑似泄露 Reality 私钥，已停止。"
  fi
  if xiao_protocol_enabled reality; then
    local reality_private_key
    reality_private_key="$(xiao_state_get '.reality.private_key')"
    if [[ -n "$reality_private_key" ]] && grep -rFq -- "$reality_private_key" "$XIAO_OUTPUT_DIR" 2>/dev/null; then
      xiao_die "输出目录检测到 Reality 私钥内容，已停止。"
    fi
  fi
}

xiao_validate_install() {
  local reality_port hysteria_port fallback_port
  xiao_validate_bbr || xiao_die "内核 BBR + fq 验证失败。"
  if xiao_protocol_enabled reality; then
    xiao_validate_xray_service_account || xiao_die "Reality 服务账户验证失败。"
    systemctl is-active --quiet "$XIAO_XRAY_SERVICE" || xiao_die "Reality 服务未 active。"
    reality_port="$(xiao_state_get '.reality.port')"
    xiao_assert_listening "$reality_port" tcp
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_validate_hysteria_service_account || xiao_die "Hysteria2 服务账户验证失败。"
    systemctl is-active --quiet "$XIAO_HYSTERIA_SERVICE" || xiao_die "Hysteria2 服务未 active。"
    hysteria_port="$(xiao_state_get '.hysteria2.port')"
    xiao_assert_listening "$hysteria_port" udp
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_validate_hysteria_fallback_service_account ||
      xiao_die "Hysteria2 备用服务账户验证失败。"
    systemctl is-active --quiet "$XIAO_HYSTERIA_FALLBACK_SERVICE" ||
      xiao_die "Hysteria2 备用服务未 active。"
    fallback_port="$(xiao_state_get '.hysteria2.fallback.port')"
    xiao_assert_listening "$fallback_port" udp
    if [[ -n "$(xiao_state_get '.hysteria2.fallback.hop_ports')" ]]; then
      systemctl is-active --quiet "$XIAO_HYSTERIA_HOP_SERVICE" ||
        xiao_die "Hysteria2 端口跳跃辅助单元未 active。"
      nft list table inet "$XIAO_HYSTERIA_HOP_TABLE" >/dev/null 2>&1 ||
        xiao_die "Hysteria2 端口跳跃 nftables 表缺失。"
    fi
  fi
  xiao_validate_outputs
}

# --- upstream: lib/output.sh ---
xiao_is_ipv4() {
  local host="$1" octet
  case "$host" in
    *[!0-9.]*|.*|*.) return 1 ;;
  esac
  [[ "$(awk -F. '{print NF}' <<<"$host")" == "4" ]] || return 1
  while IFS= read -r octet; do
    [[ "$octet" =~ ^(0|[1-9][0-9]{0,2})$ && "$octet" -le 255 ]] || return 1
  done < <(tr '.' '\n' <<<"$host")
}

xiao_is_ipv6() {
  local host="$1"
  awk -v address="$host" '
    function valid_ipv4(value, parts, count, i) {
      count = split(value, parts, ".")
      if (count != 4) return 0
      for (i = 1; i <= count; i++) {
        if (parts[i] !~ /^[0-9]+$/ || parts[i] < 0 || parts[i] > 255) return 0
      }
      return 1
    }
    BEGIN {
      if (address !~ /^[0-9A-Fa-f:.]+$/ || address ~ /:::/) exit 1
      compact = address
      double_count = gsub(/::/, "", compact)
      if (double_count > 1) exit 1
      if (substr(address, 1, 1) == ":" && substr(address, 1, 2) != "::") exit 1
      if (substr(address, length(address), 1) == ":" && substr(address, length(address) - 1) != "::") exit 1
      count = split(address, groups, ":")
      units = 0
      for (i = 1; i <= count; i++) {
        if (groups[i] == "") continue
        if (groups[i] ~ /\./) {
          if (i != count || !valid_ipv4(groups[i])) exit 1
          units += 2
        } else {
          if (groups[i] !~ /^[0-9A-Fa-f]+$/ || length(groups[i]) > 4) exit 1
          units++
        }
      }
      if (double_count == 1) exit !(units < 8)
      exit !(units == 8)
    }
  '
}

xiao_is_ascii_domain() {
  local host="$1"
  [[ "${#host}" -le 253 ]] || return 1
  awk -F. '
    NF < 2 { exit 1 }
    {
      for (i = 1; i <= NF; i++) {
        if (length($i) < 1 || length($i) > 63) exit 1
        if ($i !~ /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$/) exit 1
      }
    }
  ' <<<"$host"
}

xiao_normalize_server_host() {
  local input="${1:-}" host
  [[ -n "$input" ]] || xiao_die "--server-host 不能为空。"
  case "$input" in
    *[[:space:]]*|*://*|*/*|*\?*|*\#*|*@*) xiao_die "--server-host 只能是 IPv4、IPv6 或 ASCII/Punycode 域名，不能包含 URL、路径、空格或端口：$input" ;;
  esac
  if [[ "$input" == \[*\] ]]; then
    host="${input#\[}"
    host="${host%\]}"
    xiao_is_ipv6 "$host" || xiao_die "无效的 IPv6 地址：$input"
  else
    host="$input"
    [[ "$host" != *"["* && "$host" != *"]"* ]] || xiao_die "无效的主机地址：$input"
    if [[ "$host" == *:* ]]; then
      xiao_is_ipv6 "$host" || xiao_die "--server-host 不得混入端口：$input"
    elif ! xiao_is_ipv4 "$host" && ! xiao_is_ascii_domain "$host"; then
      xiao_die "无效的 IPv4、IPv6 或 ASCII/Punycode 域名：$input"
    fi
  fi
  printf '%s\n' "$host"
}

xiao_uri_host() {
  local host
  host="$(xiao_normalize_server_host "$1")"
  if [[ "$host" == *:* ]]; then
    printf '[%s]\n' "$host"
  else
    printf '%s\n' "$host"
  fi
}

xiao_uri_encode() {
  jq -rn --arg value "$1" '$value|@uri'
}

xiao_uri_fragment_encode() {
  xiao_uri_encode "$1"
}

xiao_yaml_quote() {
  jq -Rn --arg value "$1" '$value'
}

xiao_validate_port() {
  local port="$1"
  [[ "$port" =~ ^[1-9][0-9]*$ ]] || xiao_die "端口必须是 1 到 65535 之间的十进制数字：$port"
  [[ "$port" -ge 1 && "$port" -le 65535 ]] || xiao_die "端口超出范围：$port"
}

xiao_validate_port_range() {
  local range="$1" start end
  [[ "$range" =~ ^[0-9]+-[0-9]+$ ]] ||
    xiao_die "端口跳跃范围必须是 START-END：$range"
  start="${range%-*}"
  end="${range#*-}"
  xiao_validate_port "$start"
  xiao_validate_port "$end"
  [[ "$start" -lt "$end" ]] || xiao_die "端口跳跃起始端口必须小于结束端口：$range"
  [[ $((end - start + 1)) -le 1000 ]] ||
    xiao_die "端口跳跃范围最多包含 1000 个端口：$range"
}

xiao_validate_output_state() {
  local uuid public_key short_id reality_port hysteria_port password fingerprint spki spki_bytes cert_mode
  if xiao_protocol_enabled reality; then
    uuid="$(xiao_state_get '.reality.uuid')"
    public_key="$(xiao_state_get '.reality.public_key')"
    short_id="$(xiao_state_get '.reality.short_id')"
    reality_port="$(xiao_state_get '.reality.port')"
    [[ "$uuid" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] || xiao_die "Reality UUID 为空或格式无效。"
    [[ -n "$public_key" ]] || xiao_die "Reality public key 不能为空。"
    [[ "$short_id" =~ ^([0-9A-Fa-f]{2}){1,8}$ ]] || xiao_die "Reality Short ID 必须是 2 到 16 个偶数位十六进制字符。"
    xiao_validate_port "$reality_port"
  fi
  if xiao_protocol_enabled hysteria2; then
    hysteria_port="$(xiao_state_get '.hysteria2.port')"
    password="$(xiao_state_get '.hysteria2.password')"
    fingerprint="$(xiao_state_get '.hysteria2.cert_fingerprint_sha256')"
    spki="$(xiao_state_get '.hysteria2.spki_sha256_base64')"
    cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
    cert_mode="${cert_mode:-self-signed}"
    [[ -n "$password" ]] || xiao_die "Hysteria2 认证密码不能为空。"
    if [[ "$cert_mode" == "self-signed" ]]; then
      [[ "$fingerprint" =~ ^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$ ]] || xiao_die "Hysteria2 证书 SHA-256 指纹格式无效。"
      spki_bytes="$(printf '%s' "$spki" | openssl enc -base64 -d -A 2>/dev/null | wc -c | tr -d ' ')"
      [[ "$spki_bytes" == "32" ]] || xiao_die "Hysteria2 SPKI SHA-256 必须是可解码为 32 字节的 Base64。"
      [[ "$fingerprint" != "$spki" ]] || xiao_die "证书指纹和 SPKI SHA-256 不得错误地相同。"
    fi
    xiao_validate_port "$hysteria_port"
  fi
}

xiao_prepare_output_state() {
  local target cert fingerprint spki cert_mode
  if xiao_protocol_enabled reality; then
    target="$(xiao_state_get '.reality.target')"
    [[ -n "$target" ]] || target="$(xiao_state_get '.reality.dest')"
    [[ -n "$target" ]] || xiao_die "state.json 缺少 Reality target，无法生成客户端输出；请运行 repair。"
    xiao_state_set_string '.reality.target' "$target"
    if [[ -z "$(xiao_state_get '.reality.fingerprint')" ]]; then
      # shellcheck disable=SC2153
      xiao_state_set_string '.reality.fingerprint' "$REALITY_FINGERPRINT"
    fi
  fi

  xiao_protocol_enabled hysteria2 || return 0
  fingerprint="$(xiao_state_get '.hysteria2.cert_fingerprint_sha256')"
  spki="$(xiao_state_get '.hysteria2.spki_sha256_base64')"
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  if [[ "$cert_mode" == "self-signed" && ( -z "$fingerprint" || -z "$spki" ) ]]; then
    cert="$(xiao_state_get '.hysteria2.cert')"
    [[ -n "$cert" && -s "$cert" ]] || xiao_die "缺少 Hysteria2 证书，无法迁移证书指纹状态。请运行 repair。"
    xiao_state_set_string '.hysteria2.cert_fingerprint_sha256' "$(xiao_cert_fingerprint_colon "$cert")"
    xiao_state_set_string '.hysteria2.spki_sha256_base64' "$(xiao_cert_spki_sha256_base64 "$cert")"
  fi
}

xiao_server_host() {
  local host
  host="$(xiao_state_get '.server_host')"
  [[ -n "$host" ]] || host="$(xiao_detect_public_host)"
  [[ -n "$host" ]] || xiao_die "无法检测 VPS 公网地址，请使用 --server-host 指定。"
  host="$(xiao_normalize_server_host "$host")"
  xiao_state_set_string '.server_host' "$host"
  printf '%s\n' "$host"
}

xiao_reality_link() {
  local host uuid port public_key short_id sni fingerprint fragment
  host="$(xiao_uri_host "$(xiao_server_host)")"
  uuid="$(xiao_uri_encode "$(xiao_state_get '.reality.uuid')")"
  port="$(xiao_state_get '.reality.port')"
  public_key="$(xiao_uri_encode "$(xiao_state_get '.reality.public_key')")"
  short_id="$(xiao_uri_encode "$(xiao_state_get '.reality.short_id')")"
  sni="$(xiao_uri_encode "$(xiao_state_get '.reality.sni')")"
  fingerprint="$(xiao_uri_encode "$(xiao_state_get '.reality.fingerprint')")"
  fragment="$(xiao_uri_fragment_encode 'Xiao-Reality')"
  printf 'vless://%s@%s:%s?encryption=%s&security=%s&sni=%s&fp=%s&pbk=%s&sid=%s&type=%s&flow=%s#%s\n' \
    "$uuid" "$host" "$port" "$(xiao_uri_encode none)" "$(xiao_uri_encode reality)" "$sni" "$fingerprint" \
    "$public_key" "$short_id" "$(xiao_uri_encode tcp)" "$(xiao_uri_encode xtls-rprx-vision)" "$fragment"
}

xiao_hysteria_link_for_scheme() {
  local scheme="$1" secure="$2" node_name="$3" use_ech="${4:-false}"
  local host password port sni pin fragment cert_mode params ech_config
  host="$(xiao_uri_host "$(xiao_server_host)")"
  password="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.password')")"
  port="$(xiao_state_get '.hysteria2.port')"
  sni="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.sni')")"
  pin="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.cert_fingerprint_sha256')")"
  fragment="$(xiao_uri_fragment_encode "$node_name")"
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  params="sni=$sni"
  if [[ "$cert_mode" == "self-signed" ]]; then
    params="${params}&insecure=1"
    if [[ "$secure" == "true" ]]; then
      params="${params}&pinSHA256=$pin"
    fi
  fi
  if [[ "$use_ech" == "true" ]]; then
    [[ "$(xiao_state_get '.hysteria2.ech.enabled')" == "true" ]] ||
      xiao_die "请求生成 ECH 链接，但 ECH 未启用。"
    ech_config="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.ech.config')")"
    [[ -n "$ech_config" ]] || xiao_die "ECH 客户端配置为空。"
    params="${params}&ech=$ech_config"
  fi
  printf '%s://%s@%s:%s/?%s#%s\n' "$scheme" "$password" "$host" "$port" "$params" "$fragment"
}

xiao_hysteria_fallback_link_for_scheme() {
  local scheme="$1" host password obfs_password port_spec sni pin fragment
  [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]] ||
    xiao_die "请求生成 Hysteria2 备用链接，但备用服务未启用。"
  host="$(xiao_uri_host "$(xiao_server_host)")"
  password="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.fallback.password')")"
  obfs_password="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.fallback.obfs_password')")"
  port_spec="$(xiao_state_get '.hysteria2.fallback.hop_ports')"
  [[ -n "$port_spec" ]] || port_spec="$(xiao_state_get '.hysteria2.fallback.port')"
  sni="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.sni')")"
  pin="$(xiao_uri_encode "$(xiao_state_get '.hysteria2.fallback.cert_fingerprint_sha256')")"
  fragment="$(xiao_uri_fragment_encode 'Xiao-Hysteria2-Fallback')"
  printf '%s://%s@%s:%s/?sni=%s&insecure=1&pinSHA256=%s&obfs=salamander&obfs-password=%s#%s\n' \
    "$scheme" "$password" "$host" "$port_spec" "$sni" "$pin" "$obfs_password" "$fragment"
}

xiao_write_mihomo() {
  local host reality_port hysteria_port uuid public_key short_id password reality_sni reality_fingerprint hysteria_sni pin cert_mode
  local fallback_enabled fallback_port fallback_password fallback_obfs_password fallback_pin
  host="$(xiao_server_host)"
  reality_port="$(xiao_state_get '.reality.port')"
  hysteria_port="$(xiao_state_get '.hysteria2.port')"
  uuid="$(xiao_state_get '.reality.uuid')"
  public_key="$(xiao_state_get '.reality.public_key')"
  short_id="$(xiao_state_get '.reality.short_id')"
  password="$(xiao_state_get '.hysteria2.password')"
  reality_sni="$(xiao_state_get '.reality.sni')"
  reality_fingerprint="$(xiao_state_get '.reality.fingerprint')"
  hysteria_sni="$(xiao_state_get '.hysteria2.sni')"
  pin="$(xiao_state_get '.hysteria2.cert_fingerprint_sha256')"
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  fallback_enabled="$(xiao_state_get '.hysteria2.fallback.enabled')"

  printf 'proxies:\n' > "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  if xiao_protocol_enabled reality; then
    cat >> "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" <<EOF
  - name: $(xiao_yaml_quote 'Xiao-Reality')
    type: vless
    server: $(xiao_yaml_quote "$host")
    port: $reality_port
    uuid: $(xiao_yaml_quote "$uuid")
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    packet-encoding: xudp
    servername: $(xiao_yaml_quote "$reality_sni")
    client-fingerprint: $(xiao_yaml_quote "$reality_fingerprint")
    reality-opts:
      public-key: $(xiao_yaml_quote "$public_key")
      short-id: $(xiao_yaml_quote "$short_id")
EOF
  fi
  if xiao_protocol_enabled hysteria2; then
    cat >> "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" <<EOF
  - name: $(xiao_yaml_quote 'Xiao-Hysteria2')
    type: hysteria2
    server: $(xiao_yaml_quote "$host")
    port: $hysteria_port
    password: $(xiao_yaml_quote "$password")
    sni: $(xiao_yaml_quote "$hysteria_sni")
EOF
  if [[ "$cert_mode" == "self-signed" ]]; then
    cat >> "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" <<EOF
    skip-cert-verify: true
    fingerprint: $(xiao_yaml_quote "$pin")
EOF
  else
    cat >> "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" <<'EOF'
    skip-cert-verify: false
EOF
  fi
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$fallback_enabled" == "true" ]]; then
    fallback_port="$(xiao_state_get '.hysteria2.fallback.port')"
    fallback_password="$(xiao_state_get '.hysteria2.fallback.password')"
    fallback_obfs_password="$(xiao_state_get '.hysteria2.fallback.obfs_password')"
    fallback_pin="$(xiao_state_get '.hysteria2.fallback.cert_fingerprint_sha256')"
    cat >> "$XIAO_OUTPUT_DIR/mihomo-provider.yaml" <<EOF
  - name: $(xiao_yaml_quote 'Xiao-Hysteria2-Fallback')
    type: hysteria2
    server: $(xiao_yaml_quote "$host")
    port: $fallback_port
    password: $(xiao_yaml_quote "$fallback_password")
    sni: $(xiao_yaml_quote "$hysteria_sni")
    skip-cert-verify: true
    fingerprint: $(xiao_yaml_quote "$fallback_pin")
    obfs: salamander
    obfs-password: $(xiao_yaml_quote "$fallback_obfs_password")
EOF
  fi

  {
    cat <<'EOF'
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
EOF
    cat "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
    cat <<'EOF'
proxy-groups:
  - name: "PROXY"
    type: select
    proxies:
EOF
    if xiao_protocol_enabled reality; then
      printf '      - "Xiao-Reality"\n'
    fi
    if xiao_protocol_enabled hysteria2; then
      printf '      - "Xiao-Hysteria2"\n'
    fi
    if xiao_protocol_enabled hysteria2 && [[ "$fallback_enabled" == "true" ]]; then
      printf '      - "Xiao-Hysteria2-Fallback"\n'
    fi
    cat <<'EOF'
      - "DIRECT"
rules:
  - "MATCH,PROXY"
EOF
  } > "$XIAO_OUTPUT_DIR/mihomo-complete.yaml"
}

xiao_write_sing_box_variant() {
  local variant="$1" outbounds_file="$2" complete_file="$3"
  local host reality_port hysteria_port uuid public_key short_id password reality_sni reality_fingerprint hysteria_sni spki cert_mode
  local fallback_enabled fallback_port fallback_password fallback_obfs_password fallback_spki
  host="$(xiao_server_host)"
  reality_port="$(xiao_state_get '.reality.port')"
  hysteria_port="$(xiao_state_get '.hysteria2.port')"
  uuid="$(xiao_state_get '.reality.uuid')"
  public_key="$(xiao_state_get '.reality.public_key')"
  short_id="$(xiao_state_get '.reality.short_id')"
  password="$(xiao_state_get '.hysteria2.password')"
  reality_sni="$(xiao_state_get '.reality.sni')"
  reality_fingerprint="$(xiao_state_get '.reality.fingerprint')"
  hysteria_sni="$(xiao_state_get '.hysteria2.sni')"
  spki="$(xiao_state_get '.hysteria2.spki_sha256_base64')"
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  fallback_enabled="$(xiao_state_get '.hysteria2.fallback.enabled')"
  fallback_port="$(xiao_state_get '.hysteria2.fallback.port')"
  fallback_password="$(xiao_state_get '.hysteria2.fallback.password')"
  fallback_obfs_password="$(xiao_state_get '.hysteria2.fallback.obfs_password')"
  fallback_spki="$(xiao_state_get '.hysteria2.fallback.spki_sha256_base64')"

  local reality_enabled=false hysteria_enabled=false default_tag="Xiao-Reality"
  xiao_protocol_enabled reality && reality_enabled=true
  if xiao_protocol_enabled hysteria2; then
    hysteria_enabled=true
    [[ "$reality_enabled" == "true" ]] || default_tag="Xiao-Hysteria2"
  fi

  jq -n \
    --arg variant "$variant" --arg host "$host" \
    --argjson reality_enabled "$reality_enabled" --argjson hysteria_enabled "$hysteria_enabled" \
    --argjson reality_port "${reality_port:-0}" --argjson hysteria_port "${hysteria_port:-0}" \
    --arg uuid "$uuid" --arg public_key "$public_key" --arg short_id "$short_id" \
    --arg password "$password" --arg reality_sni "$reality_sni" --arg reality_fingerprint "$reality_fingerprint" --arg cert_mode "$cert_mode" \
    --arg hysteria_sni "$hysteria_sni" --arg spki "$spki" \
    --argjson fallback_enabled "${fallback_enabled:-false}" \
    --argjson fallback_port "${fallback_port:-0}" \
    --arg fallback_password "$fallback_password" \
    --arg fallback_obfs_password "$fallback_obfs_password" \
    --arg fallback_spki "$fallback_spki" \
    '((if $reality_enabled then [
      {type:"vless",tag:"Xiao-Reality",server:$host,server_port:$reality_port,uuid:$uuid,flow:"xtls-rprx-vision",packet_encoding:"xudp",tls:{enabled:true,server_name:$reality_sni,utls:{enabled:true,fingerprint:$reality_fingerprint},reality:{enabled:true,public_key:$public_key,short_id:$short_id}}}
    ] else [] end) + (if $hysteria_enabled then [
      {type:"hysteria2",tag:"Xiao-Hysteria2",server:$host,server_port:$hysteria_port,password:$password,tls:(
        {enabled:true,server_name:$hysteria_sni,insecure:($cert_mode == "self-signed")} +
        if $cert_mode == "self-signed" and $variant == "modern" then {certificate_public_key_sha256:[$spki]} else {} end
      )}
    ] else [] end) + if $hysteria_enabled and $fallback_enabled then [
      {type:"hysteria2",tag:"Xiao-Hysteria2-Fallback",server:$host,server_port:$fallback_port,password:$fallback_password,obfs:{type:"salamander",password:$fallback_obfs_password},tls:(
        {enabled:true,server_name:$hysteria_sni,insecure:true} +
        if $variant == "modern" then {certificate_public_key_sha256:[$fallback_spki]} else {} end
      )}
    ] else [] end)' > "$outbounds_file"

  jq -n --slurpfile outbounds "$outbounds_file" --arg default_tag "$default_tag" \
    '{log:{level:"info"},inbounds:[{type:"mixed",tag:"mixed-in",listen:"127.0.0.1",listen_port:2080}],outbounds:($outbounds[0] + [{type:"direct",tag:"direct"}]),route:{rules:[],final:$default_tag}}' \
    > "$complete_file"
}

xiao_write_sing_box() {
  xiao_write_sing_box_variant modern \
    "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" "$XIAO_OUTPUT_DIR/sing-box-complete-modern.json"
  xiao_write_sing_box_variant legacy \
    "$XIAO_OUTPUT_DIR/sing-box-outbounds-legacy.json" "$XIAO_OUTPUT_DIR/sing-box-complete-legacy.json"
  cp "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json" "$XIAO_OUTPUT_DIR/sing-box-outbounds.json"
  cp "$XIAO_OUTPUT_DIR/sing-box-complete-modern.json" "$XIAO_OUTPUT_DIR/sing-box-complete.json"
}

xiao_write_subscription_pair() {
  local raw_file="$1" base64_file="$2"
  shift 2
  printf '%s\n' "$@" > "$raw_file"
  base64 < "$raw_file" | tr -d '\n' > "$base64_file"
  printf '\n' >> "$base64_file"
}

xiao_generate_outputs() (
  local reality_link hy2_secure hy2_compat hy2_alias hy2_ech hy2_fallback legacy_bad_qr
  local -a recommended_links=() compat_links=()
  umask 077
  install -d -m 0700 "$XIAO_OUTPUT_DIR"
  legacy_bad_qr="$XIAO_OUTPUT_DIR/hysteria2-q.png"
  xiao_require_managed_path "$legacy_bad_qr"
  if [[ -f "$legacy_bad_qr" && ! -L "$legacy_bad_qr" ]]; then
    rm -f "$legacy_bad_qr"
  fi
  xiao_prepare_output_state
  xiao_validate_output_state
  reality_link=""
  hy2_secure=""
  hy2_compat=""
  hy2_alias=""
  if xiao_protocol_enabled reality; then
    reality_link="$(xiao_reality_link)"
    recommended_links+=("$reality_link")
    compat_links+=("$reality_link")
  fi
  hy2_ech=""
  hy2_fallback=""
  if xiao_protocol_enabled hysteria2; then
    hy2_secure="$(xiao_hysteria_link_for_scheme hysteria2 true 'Xiao-Hysteria2-Secure')"
    hy2_compat="$(xiao_hysteria_link_for_scheme hysteria2 false 'Xiao-Hysteria2-Compat')"
    hy2_alias="$(xiao_hysteria_link_for_scheme hy2 false 'Xiao-Hysteria2-Alias')"
    recommended_links+=("$hy2_secure")
    compat_links+=("$hy2_compat")
    if [[ "$(xiao_state_get '.hysteria2.ech.enabled')" == "true" ]]; then
      hy2_ech="$(xiao_hysteria_link_for_scheme hysteria2 true 'Xiao-Hysteria2-ECH' true)"
    fi
    if [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
      hy2_fallback="$(xiao_hysteria_fallback_link_for_scheme hysteria2)"
    fi
  fi

  if [[ -n "$reality_link" ]]; then
    printf '%s\n' "$reality_link" > "$XIAO_OUTPUT_DIR/reality.txt"
  else
    rm -f "$XIAO_OUTPUT_DIR/reality.txt" "$XIAO_OUTPUT_DIR/reality-qr.png"
  fi
  if [[ -n "$hy2_secure" ]]; then
    printf '%s\n' "$hy2_secure" > "$XIAO_OUTPUT_DIR/hysteria2-secure.txt"
    printf '%s\n' "$hy2_compat" > "$XIAO_OUTPUT_DIR/hysteria2-compat.txt"
    printf '%s\n' "$hy2_alias" > "$XIAO_OUTPUT_DIR/hysteria2-hy2-alias.txt"
  else
    rm -f "$XIAO_OUTPUT_DIR"/hysteria2*.txt "$XIAO_OUTPUT_DIR"/hysteria2*-qr.png
  fi
  if [[ -n "$hy2_ech" ]]; then
    printf '%s\n' "$hy2_ech" > "$XIAO_OUTPUT_DIR/hysteria2-ech.txt"
  else
    rm -f "$XIAO_OUTPUT_DIR/hysteria2-ech.txt" "$XIAO_OUTPUT_DIR/hysteria2-ech-qr.png"
  fi
  if [[ -n "$hy2_fallback" ]]; then
    printf '%s\n' "$hy2_fallback" > "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt"
  else
    rm -f "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt" "$XIAO_OUTPUT_DIR/hysteria2-fallback-qr.png"
  fi
  if xiao_protocol_enabled hysteria2; then {
    printf '# 安全推荐版\n%s\n' "$hy2_secure"
    printf '# 最大兼容版\n%s\n' "$hy2_compat"
    printf '# hy2:// 备用别名，不进入订阅\n%s\n' "$hy2_alias"
    if [[ -n "$hy2_ech" ]]; then
      printf '# 原生 Hysteria2 ECH 链接，不进入通用订阅\n%s\n' "$hy2_ech"
    fi
    if [[ -n "$hy2_fallback" ]]; then
      printf '# Salamander 备用链接，不进入通用订阅\n%s\n' "$hy2_fallback"
    fi
  } > "$XIAO_OUTPUT_DIR/hysteria2.txt"; fi
  {
    [[ -z "$reality_link" ]] || printf '# Reality\n%s\n' "$reality_link"
    [[ -z "$hy2_secure" ]] || printf '# Hysteria2 安全推荐版\n%s\n' "$hy2_secure"
  } > "$XIAO_OUTPUT_DIR/share-links.txt"

  xiao_write_subscription_pair \
    "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt" "$XIAO_OUTPUT_DIR/subscription-recommended-base64.txt" \
    "${recommended_links[@]}"
  xiao_write_subscription_pair \
    "$XIAO_OUTPUT_DIR/subscription-compat-raw.txt" "$XIAO_OUTPUT_DIR/subscription-compat-base64.txt" \
    "${compat_links[@]}"
  cp "$XIAO_OUTPUT_DIR/subscription-compat-raw.txt" "$XIAO_OUTPUT_DIR/subscription-raw.txt"
  cp "$XIAO_OUTPUT_DIR/subscription-compat-base64.txt" "$XIAO_OUTPUT_DIR/subscription-base64.txt"

  xiao_write_mihomo
  xiao_write_sing_box

  {
    printf 'Xiao Node Installer 安装摘要\n\n'
    if xiao_protocol_enabled reality; then
      printf 'Reality: %s/TCP\nReality target: %s\nReality SNI: %s\n' \
        "$(xiao_state_get '.reality.port')" "$(xiao_state_get '.reality.target')" "$(xiao_state_get '.reality.sni')"
    fi
    if xiao_protocol_enabled hysteria2; then
      printf 'Hysteria2: %s/UDP\nHysteria2 TLS SNI: %s\nHysteria2 certificate mode: %s\n' \
        "$(xiao_state_get '.hysteria2.port')" "$(xiao_state_get '.hysteria2.sni')" "$(xiao_state_get '.hysteria2.cert_mode')"
      printf 'Hysteria2 masquerade: %s\nHysteria2 ECH: %s\nHysteria2 fallback: %s\n' \
        "$(xiao_state_get '.hysteria2.masquerade_url')" "$(xiao_state_get '.hysteria2.ech.enabled')" "$(xiao_state_get '.hysteria2.fallback.enabled')"
      if [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
        printf 'Hysteria2 fallback port: %s\nHysteria2 fallback hop ports: %s\n' \
          "$(xiao_state_get '.hysteria2.fallback.port')" "$(xiao_state_get '.hysteria2.fallback.hop_ports')"
      fi
      printf 'Hysteria2 QUIC: 官方默认值（服务端配置不写 quic 区块）\n'
    fi
    cat <<EOF

固定服务端版本：
$(xiao_protocol_enabled reality && printf '%s\n' "- Xray: $XRAY_VERSION")
$(xiao_protocol_enabled hysteria2 && printf '%s\n' "- Hysteria2: $HYSTERIA_VERSION")

本仓库配置验证基线：
- Mihomo: $XIAO_TESTED_MIHOMO_VERSION
- sing-box legacy: $XIAO_TESTED_SING_BOX_LEGACY_VERSION
- sing-box modern: $XIAO_TESTED_SING_BOX_MODERN_VERSION

输出目录：$XIAO_OUTPUT_DIR
旧 subscription-raw/base64 文件映射到最大兼容版。
旧 sing-box-complete/outbounds.json 文件映射到 modern 版。

请检查 VPS 服务商是否提供云防火墙、安全组或前置 ACL，并确认已放行上述 TCP 和 UDP 端口。
EOF
  } > "$XIAO_OUTPUT_DIR/install-summary.txt"

  xiao_validate_outputs

  if command -v qrencode >/dev/null 2>&1; then
    if [[ -n "$reality_link" ]] && ! qrencode -o "$XIAO_OUTPUT_DIR/reality-qr.png" "$reality_link"; then
      rm -f "$XIAO_OUTPUT_DIR/reality-qr.png"
      xiao_warn "Reality PNG 二维码生成失败，可直接使用节点链接。"
    fi
    if [[ -n "$hy2_secure" ]] && ! qrencode -o "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png" "$hy2_secure"; then
      rm -f "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png" "$XIAO_OUTPUT_DIR/hysteria2-qr.png"
      xiao_warn "Hysteria2 推荐版 PNG 二维码生成失败，可直接使用节点链接。"
    fi
    if [[ -n "$hy2_compat" ]] && ! qrencode -o "$XIAO_OUTPUT_DIR/hysteria2-compat-qr.png" "$hy2_compat"; then
      rm -f "$XIAO_OUTPUT_DIR/hysteria2-compat-qr.png"
      xiao_warn "Hysteria2 兼容版 PNG 二维码生成失败，可直接使用节点链接。"
    fi
    if [[ -n "$hy2_ech" ]] &&
      ! qrencode -o "$XIAO_OUTPUT_DIR/hysteria2-ech-qr.png" "$hy2_ech"; then
      rm -f "$XIAO_OUTPUT_DIR/hysteria2-ech-qr.png"
      xiao_warn "ECH 链接较长，PNG 二维码生成失败；请使用文本链接。"
    fi
    if [[ -n "$hy2_fallback" ]] &&
      ! qrencode -o "$XIAO_OUTPUT_DIR/hysteria2-fallback-qr.png" "$hy2_fallback"; then
      rm -f "$XIAO_OUTPUT_DIR/hysteria2-fallback-qr.png"
      xiao_warn "Hysteria2 备用链接二维码生成失败；请使用文本链接。"
    fi
    if [[ -s "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png" ]]; then
      cp "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png" "$XIAO_OUTPUT_DIR/hysteria2-qr.png"
    fi
  fi
  xiao_apply_output_permissions
)

# --- upstream: lib/client_output.sh ---
xiao_output_supported_clients() {
  printf '%s\n' 'shadowrocket, v2rayn, v2rayng, mihomo, sing-box, all, skip'
}

xiao_output_normalize_client() {
  local input="${1:-}"
  local normalized

  [[ -n "$input" && "$input" != *[!A-Za-z0-9_-]* ]] || {
    xiao_error "不支持的客户端输入。支持值：$(xiao_output_supported_clients)"
    return 1
  }
  normalized="$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')"
  case "$normalized" in
    shadowrocket|shadowrocket-ios|sr) printf 'shadowrocket\n' ;;
    v2rayn) printf 'v2rayn\n' ;;
    v2rayng) printf 'v2rayng\n' ;;
    mihomo|clash-meta|clashmeta) printf 'mihomo\n' ;;
    sing-box|singbox) printf 'sing-box\n' ;;
    all) printf 'all\n' ;;
    skip) printf 'skip\n' ;;
    *)
      xiao_error "不支持的客户端：$input"
      xiao_error "支持值：$(xiao_output_supported_clients)"
      return 1
      ;;
  esac
}

xiao_output_client_from_choice() {
  case "${1:-}" in
    1) printf 'shadowrocket\n' ;;
    2) printf 'v2rayn\n' ;;
    3) printf 'v2rayng\n' ;;
    4) printf 'mihomo\n' ;;
    5) printf 'sing-box\n' ;;
    6) printf 'all\n' ;;
    7) printf 'skip\n' ;;
    *) return 1 ;;
  esac
}

xiao_output_is_interactive() {
  [[ -t 0 && -t 1 ]]
}

xiao_output_stdout_is_tty() {
  [[ -t 1 ]]
}

xiao_output_select_client() {
  local choice client

  for _ in 1 2 3; do
    cat >&2 <<'EOF'

请选择你正在使用的客户端：

1. Shadowrocket
2. v2rayN
3. v2rayNG
4. Mihomo / Clash Meta
5. sing-box
6. 显示全部格式
7. 暂不显示

EOF
    printf '请输入编号 [1-7]：' >&2
    if ! IFS= read -r choice; then
      printf '\n' >&2
      xiao_warn "未读取到客户端选择，已自动跳过展示。"
      printf 'skip\n'
      return 0
    fi
    if client="$(xiao_output_client_from_choice "$choice")"; then
      printf '%s\n' "$client"
      return 0
    fi
    xiao_warn "无效选择，请输入 1 到 7。"
  done

  xiao_warn "连续三次选择无效，已自动跳过展示。"
  printf 'skip\n'
}

xiao_output_require_file() {
  local path="$1"

  xiao_require_permission_scope
  case "$path" in
    "$XIAO_OUTPUT_DIR"/*) ;;
    *)
      xiao_error "输出文件路径超出项目目录。"
      return 1
      ;;
  esac
  xiao_require_managed_path "$path"
  [[ -f "$path" && ! -L "$path" ]]
}

xiao_output_read_uri() {
  local path="$1" scheme_pattern="$2" label="$3" uri

  if ! xiao_output_require_file "$path"; then
    xiao_warn "$label 文件缺失或不可安全读取。"
    return 1
  fi
  uri="$(tr -d '\r' < "$path" | awk -v pattern="$scheme_pattern" '$0 ~ pattern {print; exit}')"
  if [[ -z "$uri" ]]; then
    xiao_warn "$label 文件中没有有效节点 URI。"
    return 1
  fi
  printf '%s\n' "$uri"
}

xiao_output_read_reality_uri() {
  xiao_protocol_enabled reality || return 1
  xiao_output_read_uri "$XIAO_OUTPUT_DIR/reality.txt" '^vless://' "Reality"
}

xiao_output_read_hysteria_secure_uri() {
  xiao_protocol_enabled hysteria2 || return 1
  xiao_output_read_uri "$XIAO_OUTPUT_DIR/hysteria2-secure.txt" '^(hysteria2|hy2)://' "Hysteria2 推荐版"
}

xiao_output_read_hysteria_compat_uri() {
  xiao_protocol_enabled hysteria2 || return 1
  xiao_output_read_uri "$XIAO_OUTPUT_DIR/hysteria2-compat.txt" '^(hysteria2|hy2)://' "Hysteria2 兼容版"
}

xiao_output_read_hysteria_ech_uri() {
  xiao_protocol_enabled hysteria2 || return 1
  xiao_output_read_uri "$XIAO_OUTPUT_DIR/hysteria2-ech.txt" '^(hysteria2|hy2)://' "Hysteria2 ECH"
}

xiao_output_read_hysteria_fallback_uri() {
  xiao_protocol_enabled hysteria2 || return 1
  xiao_output_read_uri "$XIAO_OUTPUT_DIR/hysteria2-fallback.txt" '^(hysteria2|hy2)://' "Hysteria2 Salamander 备用节点"
}

xiao_output_terminal_width() {
  if command -v tput >/dev/null 2>&1; then
    tput cols 2>/dev/null || printf '80\n'
  else
    printf '80\n'
  fi
}

xiao_output_terminal_qr() {
  local link="$1" title="$2" width

  if [[ -z "$link" ]]; then
    xiao_warn "$title 内容为空，已跳过终端二维码。"
    return 0
  fi
  xiao_output_stdout_is_tty || return 0
  if ! command -v qrencode >/dev/null 2>&1; then
    xiao_warn "未找到 qrencode，已跳过终端二维码；可使用节点链接或 PNG 文件。"
    return 0
  fi
  width="$(xiao_output_terminal_width)"
  if [[ "$width" =~ ^[0-9]+$ && "$width" -lt 50 ]]; then
    xiao_warn "终端宽度不足，已跳过 $title；请使用 PNG 文件。"
    return 0
  fi
  printf '\n%s\n' "$title"
  if ! qrencode -t ANSIUTF8 "$link"; then
    xiao_warn "$title 生成失败；可使用节点链接或 PNG 文件。"
  fi
}

xiao_output_secret_warning() {
  local context="${1:-show}"

  if [[ "$context" == "install" ]]; then
    printf '\n警告：以下节点链接包含访问凭据，请勿公开分享、录屏或提交到 GitHub。\n'
  else
    printf '\n警告：以下节点链接和二维码包含访问凭据，请勿公开分享、录屏或提交到 GitHub。\n'
  fi
}

xiao_output_show_uri() {
  local title="$1" uri="$2" show_terminal_qr="${3:-true}"
  [[ -n "$uri" ]] || return 0
  printf '\n%s\n%s\n' "$title" "$uri"
  if [[ "$show_terminal_qr" == "true" ]]; then
    xiao_output_terminal_qr "$uri" "$title 终端二维码"
  fi
}

xiao_output_show_path() {
  local label="$1" path="$2"
  if xiao_output_require_file "$path"; then
    printf '%s：\n%s\n' "$label" "$path"
  else
    xiao_warn "$label 文件缺失或不可安全读取：$path"
  fi
}

xiao_output_require_core_uri() {
  local reality secure compat
  reality="$(xiao_output_read_reality_uri 2>/dev/null)" || reality=""
  secure="$(xiao_output_read_hysteria_secure_uri 2>/dev/null)" || secure=""
  compat="$(xiao_output_read_hysteria_compat_uri 2>/dev/null)" || compat=""
  if [[ -z "$reality" && -z "$secure" && -z "$compat" ]]; then
    xiao_error "Reality 和 Hysteria2 节点输出均缺失，无法展示客户端信息。"
    return 1
  fi
}

xiao_output_show_shadowrocket() {
  local context="${1:-show}" reality secure fallback show_terminal_qr="true"
  reality="$(xiao_output_read_reality_uri)" || reality=""
  secure="$(xiao_output_read_hysteria_secure_uri)" || secure=""
  fallback="$(xiao_output_read_hysteria_fallback_uri 2>/dev/null)" || fallback=""
  [[ -n "$reality" || -n "$secure" ]] || return 1

  if [[ "$context" == "install" ]]; then
    show_terminal_qr="false"
  fi
  printf '\nShadowrocket 导入信息\n'
  xiao_output_secret_warning "$context"
  xiao_output_show_uri "Reality" "$reality" "$show_terminal_qr"
  xiao_output_show_uri "Hysteria2 安全推荐版" "$secure" "$show_terminal_qr"
  xiao_output_show_uri "Hysteria2 Salamander 备用节点" "$fallback" "$show_terminal_qr"
  if [[ "$context" == "install" ]]; then
    return 0
  fi
  printf '\nPNG 二维码：\n'
  [[ -z "$reality" ]] || xiao_output_show_path "Reality" "$XIAO_OUTPUT_DIR/reality-qr.png"
  [[ -z "$secure" ]] || xiao_output_show_path "Hysteria2 安全推荐版" "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png"
  if [[ -n "$fallback" ]]; then
    xiao_output_show_path "Hysteria2 Salamander 备用节点" "$XIAO_OUTPUT_DIR/hysteria2-fallback-qr.png"
  fi
}

xiao_output_show_v2rayn() {
  local reality secure
  reality="$(xiao_output_read_reality_uri)" || reality=""
  secure="$(xiao_output_read_hysteria_secure_uri)" || secure=""
  [[ -n "$reality" || -n "$secure" ]] || return 1

  printf '\nv2rayN 导入信息\n'
  printf 'Hysteria2 支持取决于当前 v2rayN 版本和所用内核，以下格式建议尝试。\n'
  xiao_output_secret_warning
  xiao_output_show_uri "Reality" "$reality"
  xiao_output_show_uri "Hysteria2 安全推荐版" "$secure"
  printf '\n订阅文件：\n'
  xiao_output_show_path "推荐 Base64 订阅" "$XIAO_OUTPUT_DIR/subscription-recommended-base64.txt"
  xiao_output_show_path "推荐原始订阅" "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt"
}

xiao_output_show_v2rayng() {
  local reality compat
  reality="$(xiao_output_read_reality_uri)" || reality=""
  compat="$(xiao_output_read_hysteria_compat_uri)" || compat=""
  [[ -n "$reality" || -n "$compat" ]] || return 1

  printf '\nv2rayNG 导入信息\n'
  printf 'Hysteria2 支持取决于当前 v2rayNG 版本和所用内核，不保证所有版本均原生支持。\n'
  xiao_output_secret_warning
  xiao_output_show_uri "Reality" "$reality"
  xiao_output_show_uri "Hysteria2 兼容版" "$compat"
  printf '\n订阅文件：\n'
  xiao_output_show_path "兼容 Base64 订阅" "$XIAO_OUTPUT_DIR/subscription-compat-base64.txt"
  xiao_output_show_path "兼容原始订阅" "$XIAO_OUTPUT_DIR/subscription-compat-raw.txt"
}

xiao_output_show_mihomo() {
  printf '\nMihomo / Clash Meta 配置\n\n'
  xiao_output_show_path "完整配置" "$XIAO_OUTPUT_DIR/mihomo-complete.yaml"
  xiao_output_show_path "Proxy Provider" "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"
  printf '\n请使用 Mihomo / Clash Meta 内核，不要使用已停止维护的旧 Clash Core。\n'
}

xiao_output_show_singbox() {
  printf '\nsing-box 配置\n\n'
  xiao_output_show_path "现代版本完整配置" "$XIAO_OUTPUT_DIR/sing-box-complete-modern.json"
  xiao_output_show_path "旧版兼容完整配置" "$XIAO_OUTPUT_DIR/sing-box-complete-legacy.json"
  xiao_output_show_path "现代版本 outbounds" "$XIAO_OUTPUT_DIR/sing-box-outbounds-modern.json"
  xiao_output_show_path "旧版兼容 outbounds" "$XIAO_OUTPUT_DIR/sing-box-outbounds-legacy.json"
  printf '\n不同 sing-box 版本的配置 schema 可能不同，请按实际内核版本选择 modern 或 legacy。\n'
}

xiao_output_show_all() {
  local reality secure compat ech fallback
  reality="$(xiao_output_read_reality_uri)" || reality=""
  secure="$(xiao_output_read_hysteria_secure_uri)" || secure=""
  compat="$(xiao_output_read_hysteria_compat_uri)" || compat=""
  ech="$(xiao_output_read_hysteria_ech_uri 2>/dev/null)" || ech=""
  fallback="$(xiao_output_read_hysteria_fallback_uri 2>/dev/null)" || fallback=""
  [[ -n "$reality" || -n "$secure" || -n "$compat" ]] || return 1

  printf '\n全部客户端输出\n'
  xiao_output_secret_warning
  xiao_output_show_uri "Reality" "$reality"
  xiao_output_show_uri "Hysteria2 安全推荐版" "$secure"
  xiao_output_show_uri "Hysteria2 兼容版" "$compat"
  xiao_output_show_uri "Hysteria2 ECH（支持 ECH 的原生客户端）" "$ech"
  xiao_output_show_uri "Hysteria2 Salamander 备用节点" "$fallback"

  printf '\nPNG 二维码：\n'
  [[ -z "$reality" ]] || xiao_output_show_path "Reality" "$XIAO_OUTPUT_DIR/reality-qr.png"
  [[ -z "$secure" ]] || xiao_output_show_path "Hysteria2 安全推荐版" "$XIAO_OUTPUT_DIR/hysteria2-secure-qr.png"
  [[ -z "$compat" ]] || xiao_output_show_path "Hysteria2 兼容版" "$XIAO_OUTPUT_DIR/hysteria2-compat-qr.png"
  if [[ -n "$ech" ]]; then
    xiao_output_show_path "Hysteria2 ECH" "$XIAO_OUTPUT_DIR/hysteria2-ech-qr.png"
  fi
  if [[ -n "$fallback" ]]; then
    xiao_output_show_path "Hysteria2 Salamander 备用节点" "$XIAO_OUTPUT_DIR/hysteria2-fallback-qr.png"
  fi

  printf '\n订阅文件：\n'
  xiao_output_show_path "推荐 Base64 订阅" "$XIAO_OUTPUT_DIR/subscription-recommended-base64.txt"
  xiao_output_show_path "推荐原始订阅" "$XIAO_OUTPUT_DIR/subscription-recommended-raw.txt"
  xiao_output_show_path "兼容 Base64 订阅" "$XIAO_OUTPUT_DIR/subscription-compat-base64.txt"
  xiao_output_show_path "兼容原始订阅" "$XIAO_OUTPUT_DIR/subscription-compat-raw.txt"
  xiao_output_show_path "旧 Base64 兼容别名" "$XIAO_OUTPUT_DIR/subscription-base64.txt"
  xiao_output_show_path "旧原始兼容别名" "$XIAO_OUTPUT_DIR/subscription-raw.txt"

  printf '\nMihomo / Clash Meta：\n'
  xiao_output_show_path "完整配置" "$XIAO_OUTPUT_DIR/mihomo-complete.yaml"
  xiao_output_show_path "Proxy Provider" "$XIAO_OUTPUT_DIR/mihomo-provider.yaml"

  printf '\nsing-box：\n'
  xiao_output_show_singbox
  printf '\n输出目录：\n%s\n' "$XIAO_OUTPUT_DIR"
}

xiao_output_show_skip() {
  local context="${1:-show}"

  cat <<EOF

节点和配置已保存到：
$XIAO_OUTPUT_DIR

EOF

  if [[ "$context" == "show" ]]; then
    cat <<'EOF'
稍后查看：
xiao show
EOF
  fi
}

xiao_output_show_for_client() {
  local client context="${2:-show}"

  case "$context" in
    install|show) ;;
    *)
      xiao_error "不支持的客户端输出上下文：$context"
      return 1
      ;;
  esac
  client="$(xiao_output_normalize_client "$1")" || return 1
  if [[ "$client" != "skip" ]]; then
    xiao_output_require_core_uri || return 1
  fi
  case "$client" in
    shadowrocket) xiao_output_show_shadowrocket "$context" ;;
    v2rayn) xiao_output_show_v2rayn ;;
    v2rayng) xiao_output_show_v2rayng ;;
    mihomo) xiao_output_show_mihomo ;;
    sing-box) xiao_output_show_singbox ;;
    all) xiao_output_show_all ;;
    skip) xiao_output_show_skip "$context" ;;
  esac
}

# --- upstream: lib/main.sh ---
xiao_usage() {
  cat <<'EOF'
Xiao Node Installer

Usage:
  bash install.sh install [--protocol reality|hysteria2|all] [options]
  xiao status
  xiao show [--client CLIENT]
  xiao repair
  xiao uninstall [--protocol reality|hysteria2|all]

Hysteria2 options:
  --hysteria-domain DOMAIN
  --hysteria-port PORT
  --hysteria-cert-mode self-signed|acme-http|custom
  --hysteria-acme-email EMAIL
  --hysteria-cert FILE --hysteria-key FILE
  --hysteria-masquerade-url HTTPS_URL
  --hysteria-ech-public-name DOMAIN
  --hysteria-no-ech
  --hysteria-fallback salamander
  --no-hysteria-fallback
  --hysteria-fallback-port PORT
  --hysteria-hop-ports START-END
  --no-hysteria-hop

Other options:
  --protocol reality|hysteria2|all
  --client CLIENT
  --force-replace
  --server-host IP_OR_DOMAIN
  --reality-target HOST:PORT
  --reality-sni HOST
  --manage-firewall | --no-firewall

Notes:
  不指定 --protocol 时默认部署或卸载 Reality 和 Hysteria2。TCP 与 UDP 分别检测，允许同时使用数字端口 443。
  install 非交互且未指定 --client 时自动显示 Shadowrocket 节点链接；show 非交互时默认使用 all。
  支持客户端：shadowrocket, v2rayn, v2rayng, mihomo, sing-box, all, skip。
EOF
}

xiao_normalize_protocol() {
  case "${1:-}" in
    reality) printf 'reality\n' ;;
    hysteria2|hy2) printf 'hysteria2\n' ;;
    all) printf 'all\n' ;;
    *) xiao_die "--protocol 仅支持 reality、hysteria2（或 hy2）和 all。" ;;
  esac
}

xiao_parse_install_args() {
  XIAO_PROTOCOL="all"
  XIAO_PROTOCOL_SET="false"
  XIAO_FORCE_REPLACE="false"
  XIAO_FIREWALL_MODE="auto"
  XIAO_FIREWALL_MODE_SET="false"
  XIAO_SERVER_HOST=""
  XIAO_REALITY_TARGET=""
  XIAO_REALITY_SNI=""
  XIAO_HYSTERIA_DOMAIN=""
  XIAO_HYSTERIA_PORT=""
  XIAO_HYSTERIA_CERT_MODE=""
  XIAO_HYSTERIA_ACME_EMAIL=""
  XIAO_HYSTERIA_CERT=""
  XIAO_HYSTERIA_KEY=""
  XIAO_HYSTERIA_MASQUERADE_URL=""
  XIAO_HYSTERIA_ECH_MODE="preserve"
  XIAO_HYSTERIA_ECH_PUBLIC_NAME=""
  XIAO_HYSTERIA_FALLBACK_MODE="preserve"
  XIAO_HYSTERIA_FALLBACK_PORT=""
  XIAO_HYSTERIA_HOP_PORTS=""
  XIAO_HYSTERIA_HOP_MODE="preserve"
  XIAO_CLIENT=""
  XIAO_CLIENT_SET="false"
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --protocol)
        [[ "$XIAO_PROTOCOL_SET" == "false" ]] || xiao_die "--protocol 不得重复指定。"
        shift
        [[ -n "${1:-}" ]] || xiao_die "--protocol 需要 reality、hysteria2 或 all。"
        XIAO_PROTOCOL="$(xiao_normalize_protocol "$1")" || return $?
        XIAO_PROTOCOL_SET="true"
        ;;
      --protocol=*)
        [[ "$XIAO_PROTOCOL_SET" == "false" ]] || xiao_die "--protocol 不得重复指定。"
        XIAO_PROTOCOL="$(xiao_normalize_protocol "${1#*=}")" || return $?
        XIAO_PROTOCOL_SET="true"
        ;;
      --force-replace) XIAO_FORCE_REPLACE="true" ;;
      --manage-firewall)
        [[ "$XIAO_FIREWALL_MODE_SET" != "true" || "$XIAO_FIREWALL_MODE" == "auto" ]] ||
          xiao_die "--manage-firewall 与 --no-firewall 不能同时使用。"
        XIAO_FIREWALL_MODE="auto"
        XIAO_FIREWALL_MODE_SET="true"
        ;;
      --no-firewall)
        [[ "$XIAO_FIREWALL_MODE_SET" != "true" || "$XIAO_FIREWALL_MODE" == "none" ]] ||
          xiao_die "--manage-firewall 与 --no-firewall 不能同时使用。"
        XIAO_FIREWALL_MODE="none"
        XIAO_FIREWALL_MODE_SET="true"
        ;;
      --server-host)
        shift
        XIAO_SERVER_HOST="${1:-}"
        [[ -n "$XIAO_SERVER_HOST" && "$XIAO_SERVER_HOST" != --* ]] || xiao_die "--server-host 需要 IPv4、IPv6 或域名参数。"
        ;;
      --reality-target)
        shift
        XIAO_REALITY_TARGET="${1:-}"
        [[ -n "$XIAO_REALITY_TARGET" && "$XIAO_REALITY_TARGET" != --* ]] || xiao_die "--reality-target 需要 HOST:PORT 参数。"
        ;;
      --reality-sni)
        shift
        XIAO_REALITY_SNI="${1:-}"
        [[ -n "$XIAO_REALITY_SNI" && "$XIAO_REALITY_SNI" != --* ]] || xiao_die "--reality-sni 需要域名参数。"
        ;;
      --hysteria-domain)
        shift
        XIAO_HYSTERIA_DOMAIN="${1:-}"
        [[ -n "$XIAO_HYSTERIA_DOMAIN" && "$XIAO_HYSTERIA_DOMAIN" != --* ]] || xiao_die "--hysteria-domain 需要域名参数。"
        ;;
      --hysteria-port)
        shift
        XIAO_HYSTERIA_PORT="${1:-}"
        [[ -n "$XIAO_HYSTERIA_PORT" && "$XIAO_HYSTERIA_PORT" != --* ]] || xiao_die "--hysteria-port 需要端口参数。"
        ;;
      --hysteria-cert-mode)
        shift
        XIAO_HYSTERIA_CERT_MODE="${1:-}"
        [[ -n "$XIAO_HYSTERIA_CERT_MODE" && "$XIAO_HYSTERIA_CERT_MODE" != --* ]] || xiao_die "--hysteria-cert-mode 需要模式参数。"
        ;;
      --hysteria-acme-email)
        shift
        XIAO_HYSTERIA_ACME_EMAIL="${1:-}"
        [[ -n "$XIAO_HYSTERIA_ACME_EMAIL" && "$XIAO_HYSTERIA_ACME_EMAIL" != --* ]] || xiao_die "--hysteria-acme-email 需要邮箱参数。"
        ;;
      --hysteria-cert)
        shift
        XIAO_HYSTERIA_CERT="${1:-}"
        [[ -n "$XIAO_HYSTERIA_CERT" && "$XIAO_HYSTERIA_CERT" != --* ]] || xiao_die "--hysteria-cert 需要证书文件路径。"
        ;;
      --hysteria-key)
        shift
        XIAO_HYSTERIA_KEY="${1:-}"
        [[ -n "$XIAO_HYSTERIA_KEY" && "$XIAO_HYSTERIA_KEY" != --* ]] || xiao_die "--hysteria-key 需要私钥文件路径。"
        ;;
      --hysteria-masquerade-url)
        shift
        XIAO_HYSTERIA_MASQUERADE_URL="${1:-}"
        [[ -n "$XIAO_HYSTERIA_MASQUERADE_URL" && "$XIAO_HYSTERIA_MASQUERADE_URL" != --* ]] || xiao_die "--hysteria-masquerade-url 需要 HTTPS URL。"
        ;;
      --hysteria-ech-public-name)
        [[ "$XIAO_HYSTERIA_ECH_MODE" != "disable" ]] ||
          xiao_die "--hysteria-ech-public-name 与 --hysteria-no-ech 不能同时使用。"
        shift
        XIAO_HYSTERIA_ECH_PUBLIC_NAME="${1:-}"
        [[ -n "$XIAO_HYSTERIA_ECH_PUBLIC_NAME" && "$XIAO_HYSTERIA_ECH_PUBLIC_NAME" != --* ]] || xiao_die "--hysteria-ech-public-name 需要域名参数。"
        XIAO_HYSTERIA_ECH_MODE="enable"
        ;;
      --hysteria-no-ech)
        [[ "$XIAO_HYSTERIA_ECH_MODE" != "enable" ]] ||
          xiao_die "--hysteria-no-ech 与 --hysteria-ech-public-name 不能同时使用。"
        XIAO_HYSTERIA_ECH_MODE="disable"
        ;;
      --hysteria-fallback)
        [[ "$XIAO_HYSTERIA_FALLBACK_MODE" != "disable" ]] ||
          xiao_die "--hysteria-fallback 与 --no-hysteria-fallback 不能同时使用。"
        shift
        [[ "${1:-}" == "salamander" ]] || xiao_die "--hysteria-fallback 当前仅支持 salamander。"
        XIAO_HYSTERIA_FALLBACK_MODE="enable"
        ;;
      --no-hysteria-fallback)
        [[ "$XIAO_HYSTERIA_FALLBACK_MODE" != "enable" ]] ||
          xiao_die "--no-hysteria-fallback 与备用服务参数不能同时使用。"
        XIAO_HYSTERIA_FALLBACK_MODE="disable"
        ;;
      --hysteria-fallback-port)
        [[ "$XIAO_HYSTERIA_FALLBACK_MODE" != "disable" ]] ||
          xiao_die "--hysteria-fallback-port 与 --no-hysteria-fallback 不能同时使用。"
        shift
        XIAO_HYSTERIA_FALLBACK_PORT="${1:-}"
        [[ -n "$XIAO_HYSTERIA_FALLBACK_PORT" && "$XIAO_HYSTERIA_FALLBACK_PORT" != --* ]] || xiao_die "--hysteria-fallback-port 需要端口参数。"
        XIAO_HYSTERIA_FALLBACK_MODE="enable"
        ;;
      --hysteria-hop-ports)
        [[ "$XIAO_HYSTERIA_FALLBACK_MODE" != "disable" ]] ||
          xiao_die "--hysteria-hop-ports 与 --no-hysteria-fallback 不能同时使用。"
        [[ "$XIAO_HYSTERIA_HOP_MODE" != "disable" ]] ||
          xiao_die "--hysteria-hop-ports 与 --no-hysteria-hop 不能同时使用。"
        shift
        XIAO_HYSTERIA_HOP_PORTS="${1:-}"
        [[ -n "$XIAO_HYSTERIA_HOP_PORTS" && "$XIAO_HYSTERIA_HOP_PORTS" != --* ]] || xiao_die "--hysteria-hop-ports 需要 START-END。"
        XIAO_HYSTERIA_FALLBACK_MODE="enable"
        XIAO_HYSTERIA_HOP_MODE="set"
        ;;
      --no-hysteria-hop)
        [[ "$XIAO_HYSTERIA_HOP_MODE" != "set" ]] ||
          xiao_die "--no-hysteria-hop 与 --hysteria-hop-ports 不能同时使用。"
        XIAO_HYSTERIA_HOP_MODE="disable"
        ;;
      --client)
        [[ "$XIAO_CLIENT_SET" == "false" ]] || xiao_die "--client 不得重复指定。"
        shift
        [[ -n "${1:-}" ]] || xiao_die "--client 需要客户端名称参数。"
        XIAO_CLIENT="$(xiao_output_normalize_client "$1")" || return $?
        XIAO_CLIENT_SET="true"
        ;;
      --client=*)
        [[ "$XIAO_CLIENT_SET" == "false" ]] || xiao_die "--client 不得重复指定。"
        [[ -n "${1#*=}" ]] || xiao_die "--client 需要客户端名称参数。"
        XIAO_CLIENT="$(xiao_output_normalize_client "${1#*=}")" || return $?
        XIAO_CLIENT_SET="true"
        ;;
      -h|--help) xiao_usage; exit 0 ;;
      *) xiao_die "未知参数：$1" ;;
    esac
    shift || true
  done
  if [[ "$XIAO_PROTOCOL" == "reality" ]] && {
    [[ -n "$XIAO_HYSTERIA_DOMAIN$XIAO_HYSTERIA_PORT$XIAO_HYSTERIA_CERT_MODE$XIAO_HYSTERIA_ACME_EMAIL$XIAO_HYSTERIA_CERT$XIAO_HYSTERIA_KEY$XIAO_HYSTERIA_MASQUERADE_URL$XIAO_HYSTERIA_ECH_PUBLIC_NAME$XIAO_HYSTERIA_FALLBACK_PORT$XIAO_HYSTERIA_HOP_PORTS" ]] ||
      [[ "$XIAO_HYSTERIA_ECH_MODE" != "preserve" || "$XIAO_HYSTERIA_FALLBACK_MODE" != "preserve" || "$XIAO_HYSTERIA_HOP_MODE" != "preserve" ]];
  }; then
    xiao_die "--protocol reality 不能搭配 Hysteria2 专用参数。"
  fi
  if [[ "$XIAO_PROTOCOL" == "hysteria2" && -n "$XIAO_REALITY_TARGET$XIAO_REALITY_SNI" ]]; then
    xiao_die "--protocol hysteria2 不能搭配 Reality 专用参数。"
  fi
}

xiao_parse_show_args() {
  XIAO_SHOW_CLIENT=""
  XIAO_SHOW_CLIENT_SET="false"
  XIAO_SHOW_HELP="false"
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --client)
        [[ "$XIAO_SHOW_CLIENT_SET" == "false" ]] || xiao_die "--client 不得重复指定。"
        shift
        [[ -n "${1:-}" ]] || xiao_die "--client 需要客户端名称参数。"
        XIAO_SHOW_CLIENT="$(xiao_output_normalize_client "$1")" || return $?
        XIAO_SHOW_CLIENT_SET="true"
        ;;
      --client=*)
        [[ "$XIAO_SHOW_CLIENT_SET" == "false" ]] || xiao_die "--client 不得重复指定。"
        [[ -n "${1#*=}" ]] || xiao_die "--client 需要客户端名称参数。"
        XIAO_SHOW_CLIENT="$(xiao_output_normalize_client "${1#*=}")" || return $?
        XIAO_SHOW_CLIENT_SET="true"
        ;;
      -h|--help)
        xiao_usage
        XIAO_SHOW_HELP="true"
        return 0
        ;;
      *) xiao_die "show 未知参数：$1" ;;
    esac
    shift || true
  done
}

xiao_require_standard_project_paths() {
  [[ "$XIAO_ROOT" == "/opt/xiao" ]] ||
    xiao_die "拒绝操作非标准项目目录：$XIAO_ROOT"
  [[ "$XIAO_COMMAND" == "/usr/local/bin/xiao" ]] ||
    xiao_die "拒绝操作非标准命令路径：$XIAO_COMMAND"
}

xiao_acquire_lock() {
  local lock_file="${XIAO_LOCK_FILE:-/run/xiao-node-installer.lock}"
  local lock_dir
  [[ "${XIAO_LOCK_HELD:-false}" == "true" ]] && return 0
  command -v flock >/dev/null 2>&1 || return 0
  lock_dir="$(dirname "$lock_file")"
  [[ -d "$lock_dir" && -w "$lock_dir" ]] || return 0
  [[ ! -L "$lock_file" ]] || xiao_die "锁文件路径不得是符号链接：$lock_file"
  exec 9>"$lock_file"
  flock -n 9 || xiao_die "已有另一个 Xiao Node Installer 任务正在运行（锁文件：$lock_file）。"
  XIAO_LOCK_HELD="true"
}

xiao_install() {
  local had_existing_state="false" install_status reconfigure_snapshot=""

  xiao_parse_install_args "$@" || return $?
  xiao_require_root
  xiao_require_standard_project_paths
  xiao_acquire_lock
  [[ ! -e "$XIAO_ROOT" || -s "$XIAO_STATE_FILE" ]] ||
    xiao_die "检测到已有 $XIAO_ROOT 但缺少 state.json；无法确认目录归属，--force-replace 也不会接管。请先人工核对并迁走该目录。"
  xiao_require_supported_os
  xiao_abort_on_conflicts_without_force "$XIAO_FORCE_REPLACE"
  xiao_install_dependencies

  if [[ -s "$XIAO_STATE_FILE" ]]; then
    had_existing_state="true"
    reconfigure_snapshot="$(xiao_create_reconfigure_snapshot)"
    xiao_info "已创建重新配置快照：$reconfigure_snapshot"
  fi
  set +e
  (
    set -euo pipefail
    xiao_state_init
    xiao_enable_bbr
    if [[ "$had_existing_state" == "true" && "${XIAO_FIREWALL_MODE_SET:-false}" == "false" ]]; then
      case "$(xiao_state_get '.firewall.mode')" in
        auto|none) XIAO_FIREWALL_MODE="$(xiao_state_get '.firewall.mode')" ;;
      esac
    fi
    if [[ -n "$XIAO_SERVER_HOST" ]]; then
      XIAO_SERVER_HOST="$(xiao_normalize_server_host "$XIAO_SERVER_HOST")"
      xiao_state_set_string '.server_host' "$XIAO_SERVER_HOST"
    fi
    xiao_server_host >/dev/null
    xiao_guard_existing_environment "$XIAO_FORCE_REPLACE"
    if xiao_protocol_selected reality; then
      xiao_ensure_service_user "$XIAO_XRAY_USER"
      xiao_install_xray_binary
    fi
    if xiao_protocol_selected hysteria2; then
      xiao_ensure_service_user "$XIAO_HYSTERIA_USER"
      xiao_install_hysteria_binary
    fi
    if [[ "$had_existing_state" == "true" ]]; then
      systemctl stop "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
      systemctl stop "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
      systemctl stop "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
      systemctl stop "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
      xiao_firewall_remove_recorded
      xiao_state_set_json '.firewall.created_rules' '[]'
    fi
    if xiao_protocol_selected reality; then
      xiao_configure_xray "$XIAO_REALITY_TARGET" "$XIAO_REALITY_SNI"
      xiao_state_set_bool '.reality.enabled' true
    fi
    if xiao_protocol_selected hysteria2; then
      xiao_configure_hysteria2
      xiao_configure_hysteria2_fallback
      xiao_state_set_bool '.hysteria2.enabled' true
    fi
    xiao_apply_runtime_permissions
    xiao_write_systemd_units
    xiao_apply_runtime_permissions
    if xiao_protocol_enabled reality; then
      xiao_firewall_apply_port "$(xiao_state_get '.reality.port')" tcp "Xiao Reality" "$XIAO_FIREWALL_MODE"
    fi
    if xiao_protocol_enabled hysteria2; then
      xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.port')" udp "Xiao Hysteria2" "$XIAO_FIREWALL_MODE"
    fi
    if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.cert_mode')" == "acme-http" ]]; then
      xiao_firewall_apply_port 80 tcp "Xiao Hysteria2 ACME" "$XIAO_FIREWALL_MODE"
    fi
    if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
      xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.fallback.port')" udp "Xiao Hysteria2 Fallback" "$XIAO_FIREWALL_MODE"
      xiao_firewall_apply_hop \
        "$(xiao_state_get '.hysteria2.fallback.hop_ports')" \
        "$(xiao_state_get '.hysteria2.fallback.port')"
    else
      xiao_firewall_remove_hop
    fi
    if xiao_protocol_enabled reality; then
      xiao_service_enable_start "$XIAO_XRAY_SERVICE" ||
        xiao_die "Reality 服务启动失败。日志：$XIAO_LOG_DIR/$XIAO_XRAY_SERVICE.log"
    fi
    if xiao_protocol_enabled hysteria2; then
      xiao_service_enable_start "$XIAO_HYSTERIA_SERVICE" ||
        xiao_die "Hysteria2 服务启动失败。日志：$XIAO_LOG_DIR/$XIAO_HYSTERIA_SERVICE.log"
    fi
    if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
      xiao_service_enable_start "$XIAO_HYSTERIA_FALLBACK_SERVICE" ||
        xiao_die "Hysteria2 备用服务启动失败。日志：$XIAO_LOG_DIR/$XIAO_HYSTERIA_FALLBACK_SERVICE.log"
    fi
    xiao_install_command
    xiao_generate_outputs
    xiao_validate_install || xiao_die "安装验证失败，未显示成功。"
  )
  install_status=$?
  set -e

  if (( install_status != 0 )); then
    if [[ "$had_existing_state" == "false" ]]; then
      xiao_cleanup_failed_install
    else
      if xiao_restore_reconfigure_snapshot "$reconfigure_snapshot"; then
        xiao_warn "已恢复安装前的 Xiao 配置与服务；失败变更未继续生效。"
      else
        xiao_warn "自动恢复未完整成功。请保留快照并检查：$reconfigure_snapshot"
      fi
    fi
    xiao_die "安装失败，未显示成功。"
  fi

  xiao_success_summary
}

xiao_success_summary() {
  local selected_client cert_mode domain ech_enabled fallback_enabled fallback_port hop_ports
  cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
  cert_mode="${cert_mode:-self-signed}"
  domain="$(xiao_state_get '.hysteria2.sni')"
  ech_enabled="$(xiao_state_get '.hysteria2.ech.enabled')"
  fallback_enabled="$(xiao_state_get '.hysteria2.fallback.enabled')"
  printf '\nXiao Node Installer 安装完成\n'
  printf '\n系统网络\n拥塞控制：bbr\n默认队列：fq\n'
  if xiao_protocol_enabled reality; then
    printf '\nReality\n状态：active\n端口：%s/TCP\n' "$(xiao_state_get '.reality.port')"
  fi
  if xiao_protocol_enabled hysteria2; then
    printf '\nHysteria2\n状态：active\n端口：%s/UDP\n证书模式：%s\nTLS 域名：%s\nHTTPS 伪装：%s\nECH：%s\n' \
      "$(xiao_state_get '.hysteria2.port')" "$cert_mode" "$domain" \
      "$(xiao_state_get '.hysteria2.masquerade_url')" "${ech_enabled:-false}"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$fallback_enabled" == "true" ]]; then
    fallback_port="$(xiao_state_get '.hysteria2.fallback.port')"
    hop_ports="$(xiao_state_get '.hysteria2.fallback.hop_ports')"
    cat <<EOF

Hysteria2 Salamander 备用服务
状态：active
端口：$fallback_port/UDP
端口跳跃：${hop_ports:-未启用}
EOF
  fi

  if [[ -n "${XIAO_CLIENT:-}" ]]; then
    selected_client="$XIAO_CLIENT"
  elif xiao_output_is_interactive; then
    selected_client="$(xiao_output_select_client)"
  else
    selected_client="shadowrocket"
  fi
  if ! xiao_output_show_for_client "$selected_client" install; then
    xiao_warn "客户端输出展示失败，但协议安装和服务状态不受影响。稍后可运行 xiao show。"
  fi

  cat <<EOF

再次查看：
xiao show

指定客户端：
xiao show --client shadowrocket

输出目录：
$XIAO_OUTPUT_DIR

请检查 VPS 服务商是否提供云防火墙、安全组或前置 ACL，并确认已放行显示的 TCP 和 UDP 端口。
EOF
}

xiao_status() {
  local cert_mode fallback_enabled hop_ports
  xiao_require_root
  xiao_require_existing_state
  printf 'Xiao Node Installer 状态\n\n'
  printf 'TCP congestion control: %s\n' "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || printf unknown)"
  printf 'Default qdisc: %s\n' "$(sysctl -n net.core.default_qdisc 2>/dev/null || printf unknown)"
  if xiao_protocol_enabled reality; then
    printf 'Reality service: '
    systemctl is-active "$XIAO_XRAY_SERVICE" 2>/dev/null || true
    printf 'Reality port: %s/TCP\n' "$(xiao_state_get '.reality.port')"
  else
    printf 'Reality service: not installed\n'
  fi
  if xiao_protocol_enabled hysteria2; then
    printf 'Hysteria2 service: '
    systemctl is-active "$XIAO_HYSTERIA_SERVICE" 2>/dev/null || true
    printf 'Hysteria2 port: %s/UDP\n' "$(xiao_state_get '.hysteria2.port')"
  else
    printf 'Hysteria2 service: not installed\n'
  fi
  fallback_enabled="$(xiao_state_get '.hysteria2.fallback.enabled')"
  if xiao_protocol_enabled hysteria2 && [[ "$fallback_enabled" == "true" ]]; then
    printf 'Hysteria2 fallback service: '
    systemctl is-active "$XIAO_HYSTERIA_FALLBACK_SERVICE" 2>/dev/null || true
    if [[ -n "$(xiao_state_get '.hysteria2.fallback.hop_ports')" ]]; then
      printf 'Hysteria2 hop service: '
      systemctl is-active "$XIAO_HYSTERIA_HOP_SERVICE" 2>/dev/null || true
    fi
  fi
  if xiao_protocol_enabled hysteria2; then
    cert_mode="$(xiao_state_get '.hysteria2.cert_mode')"
    printf 'Hysteria2 证书：%s, SNI: %s, ECH: %s\n' \
      "${cert_mode:-self-signed}" "$(xiao_state_get '.hysteria2.sni')" "$(xiao_state_get '.hysteria2.ech.enabled')"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$fallback_enabled" == "true" ]]; then
    hop_ports="$(xiao_state_get '.hysteria2.fallback.hop_ports')"
    printf 'Hysteria2 备用：%s/UDP, Salamander, 端口跳跃: %s\n' \
      "$(xiao_state_get '.hysteria2.fallback.port')" "${hop_ports:-未启用}"
  fi
  printf '输出目录：%s\n' "$XIAO_OUTPUT_DIR"
}

xiao_show() {
  local selected_client
  xiao_parse_show_args "$@" || return $?
  [[ "$XIAO_SHOW_HELP" == "false" ]] || return 0
  [[ -d "$XIAO_OUTPUT_DIR" ]] || xiao_die "尚未生成节点输出，请先运行 install 或 repair。"
  [[ -r "$XIAO_OUTPUT_DIR" ]] || xiao_die "无法读取 $XIAO_OUTPUT_DIR，请切换到 root 后运行，例如：sudo xiao show"
  if [[ -n "$XIAO_SHOW_CLIENT" ]]; then
    selected_client="$XIAO_SHOW_CLIENT"
  elif xiao_output_is_interactive; then
    selected_client="$(xiao_output_select_client)"
  else
    selected_client="all"
  fi
  xiao_output_show_for_client "$selected_client" show
}

xiao_repair() {
  local firewall_mode

  xiao_require_root
  xiao_acquire_lock
  xiao_require_repairable_state
  xiao_enable_bbr
  if xiao_protocol_enabled reality; then
    xiao_ensure_service_user "$XIAO_XRAY_USER"
    xiao_install_xray_binary
    xiao_configure_xray "" ""
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_ensure_service_user "$XIAO_HYSTERIA_USER"
    xiao_install_hysteria_binary
    xiao_configure_hysteria2
    xiao_configure_hysteria2_fallback
  fi
  xiao_apply_runtime_permissions
  xiao_write_systemd_units
  xiao_apply_runtime_permissions
  firewall_mode="$(xiao_state_get '.firewall.mode')"
  case "$firewall_mode" in
    auto|none) ;;
    *)
      xiao_warn "state.json 未记录有效防火墙模式；修复过程不会修改防火墙。"
      firewall_mode="none"
      ;;
  esac
  if xiao_protocol_enabled reality; then
    xiao_firewall_apply_port "$(xiao_state_get '.reality.port')" tcp "Xiao Reality" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.port')" udp "Xiao Hysteria2" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.cert_mode')" == "acme-http" ]]; then
    xiao_firewall_apply_port 80 tcp "Xiao Hysteria2 ACME" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.fallback.port')" udp "Xiao Hysteria2 Fallback" "$firewall_mode"
    xiao_firewall_apply_hop \
      "$(xiao_state_get '.hysteria2.fallback.hop_ports')" \
      "$(xiao_state_get '.hysteria2.fallback.port')"
  else
    xiao_firewall_remove_hop
  fi
  if xiao_protocol_enabled reality; then
    xiao_service_enable_start "$XIAO_XRAY_SERVICE" || xiao_die "Reality 修复启动失败。"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_service_enable_start "$XIAO_HYSTERIA_SERVICE" || xiao_die "Hysteria2 修复启动失败。"
  fi
  if xiao_protocol_enabled hysteria2 && [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
    xiao_service_enable_start "$XIAO_HYSTERIA_FALLBACK_SERVICE" ||
      xiao_die "Hysteria2 备用服务修复启动失败。"
  fi
  xiao_generate_outputs
  xiao_validate_install
  xiao_install_command
  xiao_info "修复完成。"
}

xiao_validate_uninstall_scope() {
  xiao_require_existing_state
}

xiao_parse_uninstall_args() {
  XIAO_PROTOCOL="all"
  local protocol_set=false
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      --protocol)
        [[ "$protocol_set" == "false" ]] || xiao_die "--protocol 不得重复指定。"
        shift
        [[ -n "${1:-}" ]] || xiao_die "--protocol 需要 reality、hysteria2 或 all。"
        XIAO_PROTOCOL="$(xiao_normalize_protocol "$1")" || return $?
        protocol_set=true
        ;;
      --protocol=*)
        [[ "$protocol_set" == "false" ]] || xiao_die "--protocol 不得重复指定。"
        XIAO_PROTOCOL="$(xiao_normalize_protocol "${1#*=}")" || return $?
        protocol_set=true
        ;;
      -h|--help) xiao_usage; return 2 ;;
      *) xiao_die "uninstall 未知参数：$1" ;;
    esac
    shift || true
  done
}

xiao_remove_protocol_user() {
  local protocol="$1" user created_users
  case "$protocol" in
    reality) user="$XIAO_XRAY_USER" ;;
    hysteria2) user="$XIAO_HYSTERIA_USER" ;;
    *) return 1 ;;
  esac
  if jq -e --arg user "$user" '.users.created | index($user) != null' "$XIAO_STATE_FILE" >/dev/null; then
    if id "$user" >/dev/null 2>&1 && ! userdel "$user" >/dev/null 2>&1; then
      xiao_warn "无法删除本项目创建的服务账户，已保留状态记录以便后续重试：$user"
      return 0
    fi
    created_users="$(jq -c --arg user "$user" '[.users.created[]? | select(. != $user)]' "$XIAO_STATE_FILE")"
    xiao_state_set_json '.users.created' "$created_users"
  fi
}

xiao_apply_enabled_firewall() {
  local firewall_mode="$1"
  if xiao_protocol_enabled reality; then
    xiao_firewall_apply_port "$(xiao_state_get '.reality.port')" tcp "Xiao Reality" "$firewall_mode"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.port')" udp "Xiao Hysteria2" "$firewall_mode"
    if [[ "$(xiao_state_get '.hysteria2.cert_mode')" == "acme-http" ]]; then
      xiao_firewall_apply_port 80 tcp "Xiao Hysteria2 ACME" "$firewall_mode"
    fi
    if [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
      xiao_firewall_apply_port "$(xiao_state_get '.hysteria2.fallback.port')" udp "Xiao Hysteria2 Fallback" "$firewall_mode"
      xiao_firewall_apply_hop \
        "$(xiao_state_get '.hysteria2.fallback.hop_ports')" \
        "$(xiao_state_get '.hysteria2.fallback.port')"
    fi
  fi
}

xiao_uninstall_all() {
  xiao_require_root
  xiao_validate_uninstall_scope
  xiao_restore_bbr
  xiao_firewall_remove_recorded
  systemctl disable --now "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
  systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/$XIAO_XRAY_SERVICE" "/etc/systemd/system/$XIAO_HYSTERIA_SERVICE" \
    "/etc/systemd/system/$XIAO_HYSTERIA_FALLBACK_SERVICE" "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE"
  systemctl daemon-reload >/dev/null 2>&1 || true
  xiao_remove_recorded_service_users
  rm -rf "$XIAO_ROOT"
  rm -f "$XIAO_COMMAND"
  xiao_info "已卸载 Xiao Node Installer，并恢复安装前的拥塞控制与默认队列规则。未修改 3X-UI、用户原有 Xray/Hysteria2、Web 服务、SSH、Fail2ban 或其他防火墙规则。"
}

xiao_uninstall_protocol() {
  local protocol="$1" firewall_mode
  xiao_protocol_enabled "$protocol" || xiao_die "所选协议尚未安装：$protocol"

  xiao_firewall_remove_recorded
  xiao_state_set_json '.firewall.created_rules' '[]'
  if [[ "$protocol" == "reality" ]]; then
    systemctl disable --now "$XIAO_XRAY_SERVICE" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/$XIAO_XRAY_SERVICE" "$XIAO_BIN_DIR/xray"
    rm -rf "$XIAO_XRAY_CONFIG_DIR" "$XIAO_XRAY_LOG_DIR"
    xiao_state_set_json '.reality' '{"enabled":false}'
    xiao_state_set_json '.binaries.xray' '{}'
  else
    systemctl disable --now "$XIAO_HYSTERIA_SERVICE" >/dev/null 2>&1 || true
    systemctl disable --now "$XIAO_HYSTERIA_FALLBACK_SERVICE" >/dev/null 2>&1 || true
    systemctl disable --now "$XIAO_HYSTERIA_HOP_SERVICE" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/$XIAO_HYSTERIA_SERVICE" \
      "/etc/systemd/system/$XIAO_HYSTERIA_FALLBACK_SERVICE" "/etc/systemd/system/$XIAO_HYSTERIA_HOP_SERVICE" \
      "$XIAO_BIN_DIR/hysteria"
    rm -rf "$XIAO_HYSTERIA_CONFIG_DIR" "$XIAO_HYSTERIA_LOG_DIR" "$XIAO_CERT_DIR" "$XIAO_ACME_DIR"
    xiao_state_set_json '.hysteria2' '{"enabled":false}'
    xiao_state_set_json '.binaries.hysteria2' '{}'
  fi
  xiao_remove_protocol_user "$protocol"
  xiao_write_systemd_units
  xiao_apply_runtime_permissions
  firewall_mode="$(xiao_state_get '.firewall.mode')"
  case "$firewall_mode" in auto|none) ;; *) firewall_mode="none" ;; esac
  xiao_apply_enabled_firewall "$firewall_mode"
  if xiao_protocol_enabled reality; then
    xiao_service_enable_start "$XIAO_XRAY_SERVICE" || xiao_die "Reality 服务恢复启动失败。"
  fi
  if xiao_protocol_enabled hysteria2; then
    xiao_service_enable_start "$XIAO_HYSTERIA_SERVICE" || xiao_die "Hysteria2 服务恢复启动失败。"
    if [[ "$(xiao_state_get '.hysteria2.fallback.enabled')" == "true" ]]; then
      xiao_service_enable_start "$XIAO_HYSTERIA_FALLBACK_SERVICE" || xiao_die "Hysteria2 备用服务恢复启动失败。"
    fi
  fi
  xiao_generate_outputs
  xiao_validate_install
  xiao_install_command
  xiao_info "已卸载 $protocol，另一个协议继续运行。"
}

xiao_uninstall() {
  xiao_parse_uninstall_args "$@" || {
    [[ "$?" == "2" ]] && return 0
    return 1
  }
  xiao_require_root
  xiao_acquire_lock
  xiao_validate_uninstall_scope
  xiao_state_migrate
  if [[ "$XIAO_PROTOCOL" == "all" ]]; then
    xiao_uninstall_all
    return
  fi
  xiao_protocol_enabled "$XIAO_PROTOCOL" || xiao_die "所选协议尚未安装：$XIAO_PROTOCOL"
  if { [[ "$XIAO_PROTOCOL" == "reality" ]] && ! xiao_protocol_enabled hysteria2; } ||
    { [[ "$XIAO_PROTOCOL" == "hysteria2" ]] && ! xiao_protocol_enabled reality; }; then
    xiao_info "所选协议是最后一个已安装协议，将完整卸载 Xiao Node Installer。"
    xiao_uninstall_all
  else
    xiao_uninstall_protocol "$XIAO_PROTOCOL"
  fi
}

xiao_main() {
  local command="${1:-install}"
  shift || true
  case "$command" in
    install) xiao_install "$@" ;;
    status) xiao_status ;;
    show) xiao_show "$@" ;;
    repair) xiao_repair ;;
    uninstall) xiao_uninstall "$@" ;;
    -h|--help|help) xiao_usage ;;
    *) xiao_die "未知命令：$command" ;;
  esac
}

# --- standalone entry point ---
if [[ "${BASH_SOURCE[0]:-}" == "$0" || -z "${BASH_SOURCE[0]:-}" ]]; then
  xiao_main "$@"
fi
