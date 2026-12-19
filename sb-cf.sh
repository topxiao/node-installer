#!/usr/bin/env bash
set -euo pipefail

# sb-cf.sh — 甬哥 sing-box-yg (sb.sh) + Cloudflare DNS/ACME/Argo + VPS 优化一键部署脚本
# 自动完成：
#   1. 前置校验 Cloudflare Token，检测 VPS 公网 IP 并自动创建/更新主域名解析（灰云直连）
#   2. 默认执行原生 VPS 优化（BBR+FQ+QUIC/TCP 缓冲区、小内存 1G Swap、日志上限 100M、上海时区、双栈 IPv4 优先；可用 --no-optimize 关闭）
#   3. 通过 acme.sh + Cloudflare DNS-01 申请 Let's Encrypt EC-384 证书并安装到 /root/ygkkkca/，确保 cron 自动续期生效
#   4. 无交互驱动官方 sb.sh 安装（或将已有 sb.sh 切换至域名证书），自动刷新五协议节点
#   5. 自动通过 Cloudflare Tunnel API 创建固定 Argo 隧道 + 独立小黄云子域名 CNAME，生成第 6 个 Vmess-ws-argo 节点（与 Vmess-ws-tls 完美共存，不影响其他节点）
#   6. 输出端口放行清单、监听/域名体检结果、六协议链接与聚合订阅

SBCF_VERSION="1.2.0"
SBCF_SB_URL="${SBCF_SB_URL:-https://raw.githubusercontent.com/yonggekkk/sing-box-yg/main/sb.sh}"
SBCF_ACME_INSTALL_URL="${SBCF_ACME_INSTALL_URL:-https://get.acme.sh}"
SBCF_CF_API_BASE="${SBCF_CF_API_BASE:-https://api.cloudflare.com/client/v4}"
SBCF_CLOUDFLARED_BASE_URL="${SBCF_CLOUDFLARED_BASE_URL:-https://github.com/cloudflare/cloudflared/releases/latest/download}"
SBCF_CERT_DIR="${SBCF_CERT_DIR:-/root/ygkkkca}"
SBCF_ACME_HOME="${SBCF_ACME_HOME:-/root/.acme.sh}"
SBCF_SB_DIR="${SBCF_SB_DIR:-/etc/s-box}"
SBCF_SB_BIN="${SBCF_SB_BIN:-/usr/bin/sb}"
SBCF_CLOUDFLARED_BIN="${SBCF_CLOUDFLARED_BIN:-$SBCF_SB_DIR/cloudflared}"
SBCF_ARGO_ENV_FILE="${SBCF_ARGO_ENV_FILE:-$SBCF_SB_DIR/argo.env}"
SBCF_SYSCTL_FILE="${SBCF_SYSCTL_FILE:-/etc/sysctl.d/99-sbcf-optimize.conf}"
SBCF_JOURNALD_CONF="${SBCF_JOURNALD_CONF:-/etc/systemd/journald.conf.d/99-sbcf.conf}"
SBCF_GAI_CONF="${SBCF_GAI_CONF:-/etc/gai.conf}"
SBCF_SWAP_FILE="${SBCF_SWAP_FILE:-/swapfile}"
SBCF_FSTAB_FILE="${SBCF_FSTAB_FILE:-/etc/fstab}"
SBCF_SSH_DIR="${SBCF_SSH_DIR:-/root/.ssh}"
SBCF_SSHD_CONFIG="${SBCF_SSHD_CONFIG:-/etc/ssh/sshd_config}"
SBCF_SSHD_CONFIG_DIR="${SBCF_SSHD_CONFIG_DIR:-/etc/ssh/sshd_config.d}"
SBCF_SSHD_HARDENING_CONF="${SBCF_SSHD_HARDENING_CONF:-$SBCF_SSHD_CONFIG_DIR/00-hardening.conf}"
SBCF_LOG_FILE="${SBCF_LOG_FILE:-/var/log/sb-cf.log}"

# Runtime configuration (CLI flags > env vars > interactive prompt)
CF_ACCOUNT_ID="${CF_ACCOUNT_ID:-${CF_Account_ID:-}}"
CF_API_TOKEN="${CF_API_TOKEN:-${CF_Token:-}}"
SBCF_DOMAIN="${SBCF_DOMAIN:-${DOMAIN:-}}"
SBCF_ARGO="${SBCF_ARGO:-auto}"
SBCF_ARGO_DOMAIN="${SBCF_ARGO_DOMAIN:-${ARGO_DOMAIN:-}}"
SBCF_ARGO_CDN_HOST="${SBCF_ARGO_CDN_HOST:-${ARGO_CDN_HOST:-cloudflare-ech.com}}"
SBCF_EMAIL="${SBCF_EMAIL:-${ACME_EMAIL:-}}"
SBCF_IP_VERSION="${SBCF_IP_VERSION:-auto}"
SBCF_REALITY_SNI="${SBCF_REALITY_SNI:-}"
SBCF_REALITY_PORT="${SBCF_REALITY_PORT:-}"
SBCF_HY2_PORT="${SBCF_HY2_PORT:-}"
SBCF_TIMEZONE="${SBCF_TIMEZONE:-Asia/Shanghai}"
SBCF_VMESS_TLS="true"
SBCF_OPTIMIZE="true"
SBCF_FAIL2BAN="false"
SBCF_SSH_PUBKEY="${SBCF_SSH_PUBKEY:-${SSH_PUBKEY:-}}"
SBCF_SSH_KEEP_PASSWORD="${SBCF_SSH_KEEP_PASSWORD:-false}"
SBCF_UFW="${SBCF_UFW:-false}"
SBCF_UFW_EXTRA_PORTS="${SBCF_UFW_EXTRA_PORTS:-}"
SBCF_KEEP_FIREWALL="false"
SBCF_SKIP_DNS="false"
SBCF_FORCE_CERT="false"

SBCF_TMP_DIR=""
SBCF_CF_CURL_CFG=""
SBCF_CF_ZONE_ID=""
SBCF_CF_ZONE_NAME=""
SBCF_VPS_IPV4=""
SBCF_VPS_IPV6=""
SBCF_TARGET_IP=""
SBCF_DNS_TYPE=""
SBCF_OPT_SUMMARY=""
SBCF_ARGO_ACTIVE_DOMAIN=""
SBCF_ARGO_LINK=""

# --- logging ---
sbcf_now() {
  date '+%Y-%m-%d %H:%M:%S'
}

sbcf_log_append() {
  if [[ -n "${SBCF_LOG_FILE:-}" && -w "$(dirname "$SBCF_LOG_FILE")" ]]; then
    printf '[%s] %s\n' "$(sbcf_now)" "$*" >> "$SBCF_LOG_FILE" 2>/dev/null || true
  fi
}

sbcf_info() {
  sbcf_log_append "[INFO] $*"
  printf '\033[36m[%s] [INFO]\033[0m %s\n' "$(sbcf_now)" "$*"
}

sbcf_ok() {
  sbcf_log_append "[OK] $*"
  printf '\033[32m[%s] [OK]\033[0m %s\n' "$(sbcf_now)" "$*"
}

sbcf_warn() {
  sbcf_log_append "[WARN] $*"
  printf '\033[33m[%s] [WARN]\033[0m %s\n' "$(sbcf_now)" "$*" >&2
}

sbcf_error() {
  sbcf_log_append "[ERROR] $*"
  printf '\033[31m[%s] [ERROR]\033[0m %s\n' "$(sbcf_now)" "$*" >&2
}

sbcf_die() {
  sbcf_error "$*"
  exit 1
}

sbcf_cleanup() {
  if [[ -n "${SBCF_TMP_DIR:-}" && -d "$SBCF_TMP_DIR" ]]; then
    rm -rf -- "$SBCF_TMP_DIR"
  fi
}

sbcf_init_tmp() {
  if [[ -z "$SBCF_TMP_DIR" ]]; then
    SBCF_TMP_DIR="$(mktemp -d)"
    chmod 0700 "$SBCF_TMP_DIR"
    trap sbcf_cleanup EXIT
  fi
}

# --- usage & argument parsing ---
sbcf_usage() {
  cat <<'EOF'
sb-cf.sh — 甬哥 sing-box-yg (sb.sh) + Cloudflare DNS/ACME + VPS 优化一键脚本

用法：
  bash sb-cf.sh [选项]

必填参数（命令行参数 / 环境变量 / 交互输入 三选一）：
  --cf-account-id ID       Cloudflare Account ID（环境变量：CF_ACCOUNT_ID / CF_Account_ID）
  --cf-token TOKEN         Cloudflare DNS API Token（环境变量：CF_API_TOKEN / CF_Token）
                           基础权限：Zone:Zone:Read + Zone:DNS:Edit
                           如需自动创建第 6 个固定 Argo 节点，另勾选 Account:Cloudflare Tunnel:Edit
  --domain DOMAIN          托管在 Cloudflare 的具体域名，例如 node1.example.com
                           （环境变量：DOMAIN / SBCF_DOMAIN；未解析会自动创建灰云 A/AAAA 记录）

可选参数：
  --argo                   强制启用固定 Argo 隧道生成第 6 个节点（默认 auto：Token 有权限则自动启用，无权限则跳过）
  --no-argo                禁用第 6 个 Argo 节点
  --argo-domain DOMAIN     自定义 Argo 专用域名（环境变量：ARGO_DOMAIN；默认自动取同级子域名如 argo-node1.example.com，
                           单独走小黄云 CNAME，绝不影响主域名的 Hy2/Tuic5/Anytls 灰云直连）
  --argo-cdn-host HOST     Argo 节点客户端连接的 CF 优选地址（默认 cloudflare-ech.com）
  --email EMAIL            acme.sh 注册邮箱（默认自动生成）
  --ip-version auto|4|6    解析与节点 IP 偏好（默认 auto：优先 IPv4，无 IPv4 则用 IPv6）
  --reality-port PORT      固定 Vless-reality TCP 端口（如 443；默认留空随机生成）
  --hy2-port PORT          固定 Hysteria2 UDP 端口（如 443；默认留空随机生成，可与 Reality TCP 443 共存）
  --reality-sni HOST       自定义 Vless-reality 伪装域名（默认沿用 sb.sh 的 apple.com）
  --vmess-no-tls           保持 Vmess-ws 关闭 TLS（保留 Argo 隧道兼容；默认开启 TLS 并用域名证书）
  --no-optimize            跳过默认 VPS 系统优化（默认开启：BBR+FQ+QUIC/TCP 缓冲区、小内存 1G Swap、
                           journald 日志上限 100M、上海时区、双栈 IPv4 优先）
  --timezone TZ            自定义系统时区（默认 Asia/Shanghai，仅开启优化时生效）
  --fail2ban               额外启用 fail2ban 防护 SSH 暴力破解（不修改现有 SSH 端口）
  --ssh-pubkey KEY         写入 /root/.ssh/authorized_keys 并启用仅 SSH 密钥登录（环境变量：SBCF_SSH_PUBKEY / SSH_PUBKEY）
  --ssh-keep-password      配合 --ssh-pubkey 使用，仅写入公钥但不禁用密码登录
  --ufw                    启用 UFW 防火墙并自动放行当前 SSH 端口与所有节点端口（仅 Debian/Ubuntu，不重置已有规则，自动联动 --keep-firewall）
  --ufw-allow SPEC         配合 --ufw 额外放行端口（如 8080/tcp 或 2096，逗号分隔或重复传入）
  --keep-firewall          安装时不让 sb.sh 关闭防火墙（自行放行端口）
  --skip-dns               跳过 Cloudflare DNS 解析创建/更新，仅申请证书并部署
  --force-cert             即使本地已有同域名证书也强制重新签发
  -h, --help               显示本帮助信息

示例 1（环境变量一键执行，推荐，Token 不落入命令参数）：
  CF_ACCOUNT_ID="你的AccountID" \
  CF_API_TOKEN="你的APIToken" \
  DOMAIN="node1.example.com" \
  bash sb-cf.sh

示例 2（命令行参数执行）：
  bash sb-cf.sh \
    --cf-account-id "你的AccountID" \
    --cf-token "你的APIToken" \
    --domain "node1.example.com"

示例 3（直接运行进入交互输入 3 项信息）：
  bash sb-cf.sh
EOF
}

sbcf_parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --cf-account-id)
        [[ $# -ge 2 ]] || sbcf_die "参数 --cf-account-id 缺少值"
        CF_ACCOUNT_ID="$2"
        shift 2
        ;;
      --cf-token)
        [[ $# -ge 2 ]] || sbcf_die "参数 --cf-token 缺少值"
        CF_API_TOKEN="$2"
        shift 2
        ;;
      --domain)
        [[ $# -ge 2 ]] || sbcf_die "参数 --domain 缺少值"
        SBCF_DOMAIN="$2"
        shift 2
        ;;
      --argo)
        SBCF_ARGO="true"
        shift
        ;;
      --no-argo)
        SBCF_ARGO="false"
        shift
        ;;
      --argo-domain)
        [[ $# -ge 2 ]] || sbcf_die "参数 --argo-domain 缺少值"
        SBCF_ARGO_DOMAIN="$2"
        shift 2
        ;;
      --argo-cdn-host)
        [[ $# -ge 2 ]] || sbcf_die "参数 --argo-cdn-host 缺少值"
        SBCF_ARGO_CDN_HOST="$2"
        shift 2
        ;;
      --email)
        [[ $# -ge 2 ]] || sbcf_die "参数 --email 缺少值"
        SBCF_EMAIL="$2"
        shift 2
        ;;
      --ip-version)
        [[ $# -ge 2 ]] || sbcf_die "参数 --ip-version 缺少值"
        SBCF_IP_VERSION="$2"
        shift 2
        ;;
      --reality-sni)
        [[ $# -ge 2 ]] || sbcf_die "参数 --reality-sni 缺少值"
        SBCF_REALITY_SNI="$2"
        shift 2
        ;;
      --reality-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --reality-port 缺少值"
        SBCF_REALITY_PORT="$2"
        shift 2
        ;;
      --hy2-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --hy2-port 缺少值"
        SBCF_HY2_PORT="$2"
        shift 2
        ;;
      --timezone)
        [[ $# -ge 2 ]] || sbcf_die "参数 --timezone 缺少值"
        SBCF_TIMEZONE="$2"
        shift 2
        ;;
      --vmess-no-tls)
        SBCF_VMESS_TLS="false"
        shift
        ;;
      --no-optimize)
        SBCF_OPTIMIZE="false"
        shift
        ;;
      --optimize)
        SBCF_OPTIMIZE="true"
        shift
        ;;
      --fail2ban)
        SBCF_FAIL2BAN="true"
        shift
        ;;
      --ssh-pubkey)
        [[ $# -ge 2 ]] || sbcf_die "参数 --ssh-pubkey 缺少值"
        SBCF_SSH_PUBKEY="$2"
        shift 2
        ;;
      --ssh-keep-password)
        SBCF_SSH_KEEP_PASSWORD="true"
        shift
        ;;
      --ufw)
        SBCF_UFW="true"
        SBCF_KEEP_FIREWALL="true"
        shift
        ;;
      --ufw-allow)
        [[ $# -ge 2 ]] || sbcf_die "参数 --ufw-allow 缺少值"
        SBCF_UFW_EXTRA_PORTS="${SBCF_UFW_EXTRA_PORTS:+${SBCF_UFW_EXTRA_PORTS},}$2"
        shift 2
        ;;
      --keep-firewall)
        SBCF_KEEP_FIREWALL="true"
        shift
        ;;
      --skip-dns)
        SBCF_SKIP_DNS="true"
        shift
        ;;
      --force-cert)
        SBCF_FORCE_CERT="true"
        shift
        ;;
      -h|--help)
        sbcf_usage
        exit 0
        ;;
      *)
        sbcf_die "未知参数：$1（使用 --help 查看帮助）"
        ;;
    esac
  done
}

# --- validation & normalization ---
sbcf_trim() {
  local s="${1:-}"
  s="${s//$'\r'/}"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

sbcf_normalize_domain() {
  local d
  d="$(sbcf_trim "${1:-}")"
  d="${d#http://}"
  d="${d#https://}"
  d="${d%%/*}"
  d="${d%.}"
  printf '%s' "$d" | tr '[:upper:]' '[:lower:]'
}

sbcf_validate_domain() {
  local d="$1"
  [[ -n "$d" ]] || sbcf_die "域名不能为空。"
  if [[ "$d" == \** ]]; then
    sbcf_die "不支持泛域名（$d）：Hysteria2 / Tuic5 / Anytls 节点链接需要具体域名（例如 node1.example.com）。"
  fi
  if [[ ! "$d" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$ ]]; then
    sbcf_die "域名格式无效：$d（请填写类似 node1.example.com 的有效域名）"
  fi
}

sbcf_is_port() {
  [[ "${1:-}" =~ ^[1-9][0-9]*$ ]] || return 1
  local p="$1"
  (( p >= 1 && p <= 65535 ))
}

sbcf_validate_ssh_pubkey() {
  local key="${1:-}"
  if [[ "$key" == *$'\n'* ]]; then
    sbcf_die "--ssh-pubkey 不能包含换行符，请只传入单条 OpenSSH 公钥。"
  fi
  if [[ ! "$key" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+[A-Za-z0-9+/=]{20,}([[:space:]]+.*)?$ ]]; then
    sbcf_die "--ssh-pubkey 格式无效：请提供完整的 OpenSSH 公钥（例如 ssh-ed25519 AAAA...）。"
  fi
}

sbcf_validate_inputs() {
  CF_ACCOUNT_ID="$(sbcf_trim "$CF_ACCOUNT_ID")"
  CF_API_TOKEN="$(sbcf_trim "$CF_API_TOKEN")"
  SBCF_DOMAIN="$(sbcf_normalize_domain "$SBCF_DOMAIN")"
  SBCF_ARGO_DOMAIN="$(sbcf_normalize_domain "$SBCF_ARGO_DOMAIN")"
  SBCF_ARGO_CDN_HOST="$(sbcf_trim "$SBCF_ARGO_CDN_HOST")"
  SBCF_EMAIL="$(sbcf_trim "$SBCF_EMAIL")"
  SBCF_REALITY_SNI="$(sbcf_normalize_domain "$SBCF_REALITY_SNI")"
  SBCF_REALITY_PORT="$(sbcf_trim "$SBCF_REALITY_PORT")"
  SBCF_HY2_PORT="$(sbcf_trim "$SBCF_HY2_PORT")"
  SBCF_TIMEZONE="$(sbcf_trim "$SBCF_TIMEZONE")"
  SBCF_SSH_PUBKEY="$(sbcf_trim "$SBCF_SSH_PUBKEY")"
  SBCF_UFW_EXTRA_PORTS="$(sbcf_trim "$SBCF_UFW_EXTRA_PORTS")"

  [[ -n "$CF_ACCOUNT_ID" ]] || sbcf_die "缺少 Cloudflare Account ID（可通过 --cf-account-id 或 CF_ACCOUNT_ID 提供）。"
  if [[ ! "$CF_ACCOUNT_ID" =~ ^[A-Za-z0-9_-]{16,64}$ ]]; then
    sbcf_die "Cloudflare Account ID 格式异常（应为 32 位十六进制字符串，不含空格）。"
  fi

  [[ -n "$CF_API_TOKEN" ]] || sbcf_die "缺少 Cloudflare DNS API Token（可通过 --cf-token 或 CF_API_TOKEN 提供）。"
  if [[ "$CF_API_TOKEN" =~ [[:space:]] ]]; then
    sbcf_die "Cloudflare DNS API Token 不应包含空格或换行。"
  fi

  sbcf_validate_domain "$SBCF_DOMAIN"

  case "$SBCF_IP_VERSION" in
    auto|4|6) ;;
    *) sbcf_die "--ip-version 仅支持 auto、4 或 6，当前为：$SBCF_IP_VERSION" ;;
  esac

  if [[ -n "$SBCF_REALITY_SNI" ]]; then
    sbcf_validate_domain "$SBCF_REALITY_SNI"
  fi

  if [[ -n "$SBCF_REALITY_PORT" ]] && ! sbcf_is_port "$SBCF_REALITY_PORT"; then
    sbcf_die "--reality-port 必须是 1–65535 之间的有效端口号：$SBCF_REALITY_PORT"
  fi

  if [[ -n "$SBCF_HY2_PORT" ]] && ! sbcf_is_port "$SBCF_HY2_PORT"; then
    sbcf_die "--hy2-port 必须是 1–65535 之间的有效端口号：$SBCF_HY2_PORT"
  fi

  if [[ -n "$SBCF_ARGO_DOMAIN" ]]; then
    sbcf_validate_domain "$SBCF_ARGO_DOMAIN"
    if [[ "$SBCF_ARGO_DOMAIN" == "$SBCF_DOMAIN" ]]; then
      sbcf_die "--argo-domain 不能与主域名 --domain ($SBCF_DOMAIN) 相同：主域名必须保持灰云直连给 Hy2/Tuic5/Anytls，Argo 必须使用独立子域名开小黄云。"
    fi
  fi

  case "$SBCF_ARGO" in
    auto|true|false) ;;
    *) sbcf_die "SBCF_ARGO 仅支持 auto、true 或 false，当前为：$SBCF_ARGO" ;;
  esac

  if [[ -n "$SBCF_SSH_PUBKEY" ]]; then
    sbcf_validate_ssh_pubkey "$SBCF_SSH_PUBKEY"
  fi

  if [[ "$SBCF_UFW" == "true" ]]; then
    SBCF_KEEP_FIREWALL="true"
  fi

  if [[ -n "$SBCF_UFW_EXTRA_PORTS" ]]; then
    local _ufw_specs _ufw_spec _ufw_port _ufw_proto
    IFS=',' read -r -a _ufw_specs <<< "$SBCF_UFW_EXTRA_PORTS"
    for _ufw_spec in "${_ufw_specs[@]}"; do
      _ufw_spec="$(sbcf_trim "$_ufw_spec")"
      [[ -n "$_ufw_spec" ]] || continue
      _ufw_port="${_ufw_spec%%/*}"
      _ufw_proto="${_ufw_spec#*/}"
      if [[ "$_ufw_spec" == */* ]]; then
        if ! sbcf_is_port "$_ufw_port" || [[ "$_ufw_proto" != "tcp" && "$_ufw_proto" != "udp" ]]; then
          sbcf_die "--ufw-allow 端口规格无效：$_ufw_spec（示例：8080/tcp、53/udp 或 2096）"
        fi
      elif ! sbcf_is_port "$_ufw_port"; then
        sbcf_die "--ufw-allow 端口规格无效：$_ufw_spec（示例：8080/tcp、53/udp 或 2096）"
      fi
    done
  fi

  if [[ -z "$SBCF_ARGO_CDN_HOST" || "$SBCF_ARGO_CDN_HOST" =~ [[:space:]] ]]; then
    sbcf_die "--argo-cdn-host 无效：$SBCF_ARGO_CDN_HOST"
  fi

  if [[ -n "$SBCF_TIMEZONE" && ! "$SBCF_TIMEZONE" =~ ^[A-Za-z0-9_+./-]+$ ]]; then
    sbcf_die "--timezone 格式无效：$SBCF_TIMEZONE"
  fi
}

sbcf_prompt_missing_inputs() {
  if [[ -n "$CF_ACCOUNT_ID" && -n "$CF_API_TOKEN" && -n "$SBCF_DOMAIN" ]]; then
    return 0
  fi

  if [[ ! -r /dev/tty ]]; then
    sbcf_die "当前为非交互环境且缺少必要参数，请通过 --cf-account-id / --cf-token / --domain 或环境变量提供。"
  fi

  printf '\n=== 请输入 Cloudflare 与域名信息 ===\n' > /dev/tty
  if [[ -z "$CF_ACCOUNT_ID" ]]; then
    printf 'Cloudflare Account ID (账户ID): ' > /dev/tty
    IFS= read -r CF_ACCOUNT_ID < /dev/tty
  fi
  if [[ -z "$CF_API_TOKEN" ]]; then
    printf 'Cloudflare DNS API Token (API令牌，输入不回显): ' > /dev/tty
    IFS= read -rs CF_API_TOKEN < /dev/tty
    printf '\n' > /dev/tty
  fi
  if [[ -z "$SBCF_DOMAIN" ]]; then
    printf 'Cloudflare 域名 (如 node1.example.com，未解析将自动创建解析): ' > /dev/tty
    IFS= read -r SBCF_DOMAIN < /dev/tty
  fi
  printf '\n' > /dev/tty
}

# --- system & dependencies ---
sbcf_require_root() {
  [[ "$(id -u)" -eq 0 ]] || sbcf_die "请使用 root 权限运行本脚本（例如 sudo bash sb-cf.sh）。"
}

sbcf_install_dependencies() {
  export DEBIAN_FRONTEND=noninteractive
  local missing=() cmd
  for cmd in curl jq openssl socat tar expect; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ! command -v crontab >/dev/null 2>&1; then
    missing+=("cron")
  fi

  if [[ "${#missing[@]}" -eq 0 ]]; then
    return 0
  fi

  sbcf_info "安装前置依赖：${missing[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get -o DPkg::Lock::Timeout=120 update -y </dev/null
    apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends ca-certificates curl jq openssl socat tar expect cron </dev/null
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y ca-certificates curl jq openssl socat tar expect cronie </dev/null
  elif command -v yum >/dev/null 2>&1; then
    yum install -y ca-certificates curl jq openssl socat tar expect cronie </dev/null
  elif command -v apk >/dev/null 2>&1; then
    apk update </dev/null
    apk add --no-cache bash ca-certificates curl jq openssl socat tar expect dcron </dev/null
  else
    sbcf_die "未找到受支持的包管理器（apt/dnf/yum/apk），请手动安装：${missing[*]}"
  fi
}

sbcf_ensure_cron_running() {
  if command -v apk >/dev/null 2>&1; then
    rc-update add dcron default >/dev/null 2>&1 || true
    rc-service dcron start >/dev/null 2>&1 || true
    return 0
  fi
  if command -v systemctl >/dev/null 2>&1; then
    local svc
    for svc in cron crond; do
      if systemctl list-unit-files --no-legend "${svc}.service" 2>/dev/null | grep -q "${svc}.service"; then
        systemctl enable --now "${svc}.service" >/dev/null 2>&1 || true
        return 0
      fi
    done
  fi
}

# --- IP detection ---
sbcf_is_ipv4() {
  [[ "${1:-}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  local IFS='.' o1 o2 o3 o4
  read -r o1 o2 o3 o4 <<<"$1"
  [[ "$o1" -le 255 && "$o2" -le 255 && "$o3" -le 255 && "$o4" -le 255 ]]
}

sbcf_is_ipv6() {
  [[ "${1:-}" =~ ^[0-9A-Fa-f:]+$ && "${1:-}" == *:* ]]
}

sbcf_detect_public_ips() {
  local endpoint ip
  SBCF_VPS_IPV4=""
  SBCF_VPS_IPV6=""

  for endpoint in https://api.ipify.org https://icanhazip.com https://ifconfig.me/ip; do
    ip="$(curl -fsS -4 --proto '=https' --tlsv1.2 --max-time 6 "$endpoint" 2>/dev/null | tr -d '[:space:]' || true)"
    if sbcf_is_ipv4 "$ip"; then
      SBCF_VPS_IPV4="$ip"
      break
    fi
  done

  for endpoint in https://api6.ipify.org https://icanhazip.com https://ifconfig.me/ip; do
    ip="$(curl -fsS -6 --proto '=https' --tlsv1.2 --max-time 6 "$endpoint" 2>/dev/null | tr -d '[:space:]' || true)"
    if sbcf_is_ipv6 "$ip"; then
      SBCF_VPS_IPV6="$ip"
      break
    fi
  done

  case "$SBCF_IP_VERSION" in
    4)
      [[ -n "$SBCF_VPS_IPV4" ]] || sbcf_die "已指定 --ip-version 4，但未能检测到本机公网 IPv4。"
      SBCF_TARGET_IP="$SBCF_VPS_IPV4"
      SBCF_DNS_TYPE="A"
      ;;
    6)
      [[ -n "$SBCF_VPS_IPV6" ]] || sbcf_die "已指定 --ip-version 6，但未能检测到本机公网 IPv6。"
      SBCF_TARGET_IP="$SBCF_VPS_IPV6"
      SBCF_DNS_TYPE="AAAA"
      ;;
    auto)
      if [[ -n "$SBCF_VPS_IPV4" ]]; then
        SBCF_TARGET_IP="$SBCF_VPS_IPV4"
        SBCF_DNS_TYPE="A"
      elif [[ -n "$SBCF_VPS_IPV6" ]]; then
        SBCF_TARGET_IP="$SBCF_VPS_IPV6"
        SBCF_DNS_TYPE="AAAA"
      else
        sbcf_die "未能检测到本机公网 IPv4 或 IPv6 地址，请检查 VPS 网络连接。"
      fi
      ;;
  esac

  if [[ "$SBCF_TARGET_IP" == 104.28.* || "$SBCF_TARGET_IP" == 2a09:* ]]; then
    sbcf_warn "检测到当前公网 IP（$SBCF_TARGET_IP）疑似 WARP 出口 IP，可能导致解析或直连异常。"
  fi

  sbcf_ok "检测到公网 IP：IPv4=${SBCF_VPS_IPV4:-无}，IPv6=${SBCF_VPS_IPV6:-无}（将使用 $SBCF_DNS_TYPE -> $SBCF_TARGET_IP）"
}

# --- Cloudflare API & DNS automation ---
sbcf_prepare_cf_curl_cfg() {
  sbcf_init_tmp
  SBCF_CF_CURL_CFG="$SBCF_TMP_DIR/cf-curl.cfg"
  (
    umask 077
    printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN" > "$SBCF_CF_CURL_CFG"
  )
}

sbcf_uri_encode() {
  jq -rn --arg v "$1" '$v | @uri'
}

sbcf_cf_api() {
  local method="$1" path="$2" body="${3:-}"
  [[ -n "$SBCF_CF_CURL_CFG" && -f "$SBCF_CF_CURL_CFG" ]] || sbcf_prepare_cf_curl_cfg

  local args=(-sS --proto '=https' --tlsv1.2 --max-time 20 -X "$method" -K "$SBCF_CF_CURL_CFG" -H "Content-Type: application/json")
  if [[ -n "$body" ]]; then
    args+=(--data "$body")
  fi
  curl "${args[@]}" "${SBCF_CF_API_BASE}${path}"
}

sbcf_cf_error_summary() {
  local resp="$1"
  jq -r '(.errors // []) | map("\(.code // "?"):\(.message // "unknown")") | join("; ")' <<<"$resp" 2>/dev/null || printf 'invalid JSON response'
}

sbcf_cf_verify_token() {
  sbcf_info "正在预检 Cloudflare API Token 有效性..."
  local resp ok status
  resp="$(sbcf_cf_api GET "/user/tokens/verify")" ||
    sbcf_die "无法连接 Cloudflare API，请检查 VPS 网络连接。"

  ok="$(jq -r '.success // false' <<<"$resp" 2>/dev/null || printf 'false')"
  status="$(jq -r '.result.status // empty' <<<"$resp" 2>/dev/null || true)"
  if [[ "$ok" != "true" || "$status" != "active" ]]; then
    sbcf_die "Cloudflare API Token 无效或未激活（status=${status:-unknown}）：$(sbcf_cf_error_summary "$resp")"
  fi
  sbcf_ok "Cloudflare API Token 校验通过（status=active）"
}

sbcf_domain_zone_candidates() {
  local cur="$1"
  while [[ "$cur" == *.* ]]; do
    printf '%s\n' "$cur"
    cur="${cur#*.}"
  done
}

sbcf_cf_find_zone() {
  local domain="$1" candidate resp ok zone_id zone_name acct_id encoded_name encoded_acct
  encoded_acct="$(sbcf_uri_encode "$CF_ACCOUNT_ID")"
  SBCF_CF_ZONE_ID=""
  SBCF_CF_ZONE_NAME=""

  while IFS= read -r candidate; do
    encoded_name="$(sbcf_uri_encode "$candidate")"
    resp="$(sbcf_cf_api GET "/zones?name=${encoded_name}&account.id=${encoded_acct}&status=active")" ||
      sbcf_die "请求 Cloudflare Zones API 失败，请检查 VPS 网络连接。"

    ok="$(jq -r '.success // false' <<<"$resp" 2>/dev/null || printf 'false')"
    if [[ "$ok" != "true" ]]; then
      sbcf_die "Cloudflare API 认证或权限失败（Zone:Read）：$(sbcf_cf_error_summary "$resp")"
    fi

    zone_id="$(jq -r '.result[0].id // empty' <<<"$resp")"
    if [[ -n "$zone_id" ]]; then
      zone_name="$(jq -r '.result[0].name // empty' <<<"$resp")"
      SBCF_CF_ZONE_ID="$zone_id"
      SBCF_CF_ZONE_NAME="${zone_name:-$candidate}"
      return 0
    fi
  done < <(sbcf_domain_zone_candidates "$domain")

  # Fallback diagnostic check without account.id to clarify Account ID mismatch vs missing zone
  while IFS= read -r candidate; do
    encoded_name="$(sbcf_uri_encode "$candidate")"
    resp="$(sbcf_cf_api GET "/zones?name=${encoded_name}&status=active")" || break
    if [[ "$(jq -r '.success // false' <<<"$resp" 2>/dev/null || printf 'false')" == "true" ]]; then
      zone_id="$(jq -r '.result[0].id // empty' <<<"$resp")"
      if [[ -n "$zone_id" ]]; then
        acct_id="$(jq -r '.result[0].account.id // empty' <<<"$resp")"
        sbcf_die "在 Cloudflare 中找到了域名区域 $candidate，但其所属 Account ID（${acct_id:-unknown}）与你提供的 Account ID（$CF_ACCOUNT_ID）不一致。"
      fi
    fi
  done < <(sbcf_domain_zone_candidates "$domain")

  sbcf_die "未在 Cloudflare 账户 $CF_ACCOUNT_ID 下找到 $domain 对应的已激活托管域名（请确认域名已接入 Cloudflare 且 API Token 具备 Zone:Zone:Read 权限）。"
}

sbcf_cf_find_zone_id() {
  sbcf_cf_find_zone "$1"
  printf '%s\n' "$SBCF_CF_ZONE_ID"
}

sbcf_cf_ensure_dns() {
  if [[ "$SBCF_SKIP_DNS" == "true" ]]; then
    sbcf_info "已指定 --skip-dns，跳过 Cloudflare DNS 记录自动配置。"
    return 0
  fi

  sbcf_info "正在通过 Cloudflare API 检查并配置域名解析：$SBCF_DOMAIN ($SBCF_DNS_TYPE -> $SBCF_TARGET_IP)"
  local zone_id encoded_domain cname_resp cname_count rec_resp rec_count rec_id rec_ip rec_proxied rec_ttl payload mut_resp
  sbcf_cf_find_zone "$SBCF_DOMAIN"
  zone_id="$SBCF_CF_ZONE_ID"
  encoded_domain="$(sbcf_uri_encode "$SBCF_DOMAIN")"

  cname_resp="$(sbcf_cf_api GET "/zones/${zone_id}/dns_records?type=CNAME&name=${encoded_domain}")" ||
    sbcf_die "查询 Cloudflare CNAME 记录失败。"
  if [[ "$(jq -r '.success // false' <<<"$cname_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "查询 Cloudflare DNS 记录失败（请确认 API Token 具备 Zone:DNS:Edit 权限）：$(sbcf_cf_error_summary "$cname_resp")"
  fi
  cname_count="$(jq -r '.result | length' <<<"$cname_resp")"
  if [[ "$cname_count" -gt 0 ]]; then
    sbcf_die "域名 $SBCF_DOMAIN 已存在 CNAME 记录，无法同时创建 $SBCF_DNS_TYPE 记录；请先在 Cloudflare 删除该 CNAME 或更换子域名。"
  fi

  rec_resp="$(sbcf_cf_api GET "/zones/${zone_id}/dns_records?type=${SBCF_DNS_TYPE}&name=${encoded_domain}")" ||
    sbcf_die "查询 Cloudflare $SBCF_DNS_TYPE 记录失败。"
  if [[ "$(jq -r '.success // false' <<<"$rec_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "查询 Cloudflare $SBCF_DNS_TYPE 记录失败：$(sbcf_cf_error_summary "$rec_resp")"
  fi

  rec_count="$(jq -r '.result | length' <<<"$rec_resp")"
  if [[ "$rec_count" -eq 0 ]]; then
    payload="$(jq -nc \
      --arg type "$SBCF_DNS_TYPE" \
      --arg name "$SBCF_DOMAIN" \
      --arg content "$SBCF_TARGET_IP" \
      '{type:$type, name:$name, content:$content, ttl:1, proxied:false}')"
    mut_resp="$(sbcf_cf_api POST "/zones/${zone_id}/dns_records" "$payload")" ||
      sbcf_die "创建 Cloudflare DNS 记录请求失败。"
    if [[ "$(jq -r '.success // false' <<<"$mut_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
      sbcf_die "创建 Cloudflare DNS 记录失败：$(sbcf_cf_error_summary "$mut_resp")"
    fi
    sbcf_ok "已自动创建 Cloudflare DNS 解析：$SBCF_DOMAIN ($SBCF_DNS_TYPE -> $SBCF_TARGET_IP，仅 DNS/灰云)"
    return 0
  fi

  if [[ "$rec_count" -gt 1 ]]; then
    sbcf_warn "检测到 $SBCF_DOMAIN 存在 $rec_count 条 $SBCF_DNS_TYPE 记录，将仅校验/更新第 1 条记录。"
  fi

  rec_id="$(jq -r '.result[0].id' <<<"$rec_resp")"
  rec_ip="$(jq -r '.result[0].content' <<<"$rec_resp")"
  rec_proxied="$(jq -r '.result[0].proxied' <<<"$rec_resp")"
  rec_ttl="$(jq -r '.result[0].ttl // 1' <<<"$rec_resp")"

  if [[ "$rec_ip" == "$SBCF_TARGET_IP" && "$rec_proxied" == "false" ]]; then
    sbcf_ok "Cloudflare DNS 解析已就绪：$SBCF_DOMAIN ($SBCF_DNS_TYPE -> $SBCF_TARGET_IP，仅 DNS/灰云)"
    return 0
  fi

  payload="$(jq -nc \
    --arg type "$SBCF_DNS_TYPE" \
    --arg name "$SBCF_DOMAIN" \
    --arg content "$SBCF_TARGET_IP" \
    --argjson ttl "$rec_ttl" \
    '{type:$type, name:$name, content:$content, ttl:$ttl, proxied:false}')"
  mut_resp="$(sbcf_cf_api PUT "/zones/${zone_id}/dns_records/${rec_id}" "$payload")" ||
    sbcf_die "更新 Cloudflare DNS 记录请求失败。"
  if [[ "$(jq -r '.success // false' <<<"$mut_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "更新 Cloudflare DNS 记录失败：$(sbcf_cf_error_summary "$mut_resp")"
  fi
  sbcf_ok "已自动更新 Cloudflare DNS 解析：$SBCF_DOMAIN ($rec_ip [proxied=$rec_proxied] -> $SBCF_TARGET_IP [proxied=false])"
}

# --- native VPS optimization (enabled by default; disable with --no-optimize) ---
sbcf_total_memory_mb() {
  awk '/^MemTotal:/ { printf "%d\n", $2 / 1024; exit }' /proc/meminfo 2>/dev/null || printf '0\n'
}

sbcf_total_swap_mb() {
  awk '/^SwapTotal:/ { printf "%d\n", $2 / 1024; exit }' /proc/meminfo 2>/dev/null || printf '0\n'
}

sbcf_root_avail_mb() {
  df -Pm / 2>/dev/null | awk 'NR==2 { print $4 }' || printf '0\n'
}

sbcf_bbr_available() {
  grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null
}

sbcf_optimize_sysctl() {
  local mem_mb rmem_max wmem_max tcp_rmem tcp_wmem bbr_lines="" line key val applied=0 skipped=0
  mem_mb="$(sbcf_total_memory_mb)"
  if [[ "$mem_mb" -ge 1024 ]]; then
    rmem_max=16777216
    wmem_max=16777216
    tcp_rmem="4096 87380 16777216"
    tcp_wmem="4096 65536 16777216"
  else
    rmem_max=4194304
    wmem_max=4194304
    tcp_rmem="4096 87380 4194304"
    tcp_wmem="4096 65536 4194304"
  fi

  command -v modprobe >/dev/null 2>&1 && modprobe tcp_bbr >/dev/null 2>&1 || true
  command -v modprobe >/dev/null 2>&1 && modprobe sch_fq >/dev/null 2>&1 || true
  if sbcf_bbr_available; then
    bbr_lines=$'net.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr'
  else
    sbcf_warn "当前内核不支持 BBR（可能是旧内核或受限容器），跳过拥塞控制算法切换。"
  fi

  mkdir -p "$(dirname "$SBCF_SYSCTL_FILE")"
  cat > "$SBCF_SYSCTL_FILE" <<EOF
# Managed by sb-cf.sh (delete this file and run 'sysctl --system' to revert)
# Proxy-oriented TCP/QUIC(UDP) tuning; avoids rp_filter to stay WARP/dual-stack safe.
${bbr_lines}
net.core.rmem_max = ${rmem_max}
net.core.wmem_max = ${wmem_max}
net.ipv4.tcp_rmem = ${tcp_rmem}
net.ipv4.tcp_wmem = ${tcp_wmem}
net.core.somaxconn = 4096
net.core.netdev_max_backlog = 8192
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_tw_reuse = 1
vm.swappiness = 10
fs.file-max = 1048576
EOF

  while IFS= read -r line; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    key="$(sbcf_trim "${line%%=*}")"
    val="$(sbcf_trim "${line#*=}")"
    if sysctl -q "${key}=${val}" >/dev/null 2>&1; then
      applied=$((applied + 1))
    else
      skipped=$((skipped + 1))
    fi
  done < "$SBCF_SYSCTL_FILE"

  local cc_now="unknown"
  cc_now="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || printf 'unknown')"
  sbcf_ok "内核网络优化已应用（拥塞控制=${cc_now}，UDP/TCP 缓冲上限=$((rmem_max / 1048576))MB，生效 ${applied} 项，跳过 ${skipped} 项）"
  SBCF_OPT_SUMMARY+="sysctl(${cc_now}, $((rmem_max / 1048576))MB缓冲) "
}

sbcf_optimize_swap() {
  local mem_mb swap_mb avail_mb
  mem_mb="$(sbcf_total_memory_mb)"
  swap_mb="$(sbcf_total_swap_mb)"

  if [[ "$swap_mb" -gt 0 ]]; then
    sbcf_info "系统已存在 ${swap_mb}MB Swap，跳过自动创建。"
    return 0
  fi
  if [[ "$mem_mb" -gt 1536 ]]; then
    sbcf_info "物理内存为 ${mem_mb}MB（> 1.5GB），无需自动补建 Swap。"
    return 0
  fi
  if [[ -e "$SBCF_SWAP_FILE" ]]; then
    sbcf_info "检测到已存在 $SBCF_SWAP_FILE，跳过自动创建。"
    return 0
  fi

  avail_mb="$(sbcf_root_avail_mb)"
  if [[ "$avail_mb" -lt 2048 ]]; then
    sbcf_warn "根分区可用空间仅 ${avail_mb}MB（< 2GB），跳过创建 1GB Swap。"
    return 0
  fi

  sbcf_info "检测到小内存 VPS（${mem_mb}MB，无 Swap），正在创建 1GB Swap（$SBCF_SWAP_FILE）..."
  if ! fallocate -l 1024M "$SBCF_SWAP_FILE" 2>/dev/null; then
    dd if=/dev/zero of="$SBCF_SWAP_FILE" bs=1M count=1024 status=none || {
      rm -f -- "$SBCF_SWAP_FILE"
      sbcf_warn "创建 $SBCF_SWAP_FILE 失败，已跳过。"
      return 0
    }
  fi
  chmod 0600 "$SBCF_SWAP_FILE"
  if ! mkswap "$SBCF_SWAP_FILE" >/dev/null 2>&1 || ! swapon "$SBCF_SWAP_FILE" >/dev/null 2>&1; then
    rm -f -- "$SBCF_SWAP_FILE"
    sbcf_warn "当前虚拟化环境不支持启用 Swap，已清理并跳过。"
    return 0
  fi

  if [[ -f "$SBCF_FSTAB_FILE" ]] && ! grep -Fq "$SBCF_SWAP_FILE" "$SBCF_FSTAB_FILE"; then
    printf '%s none swap sw 0 0\n' "$SBCF_SWAP_FILE" >> "$SBCF_FSTAB_FILE"
  fi
  sbcf_ok "已自动启用 1GB Swap（$SBCF_SWAP_FILE）"
  SBCF_OPT_SUMMARY+="swap(1G) "
}

sbcf_optimize_timezone() {
  [[ -n "$SBCF_TIMEZONE" ]] || return 0
  if command -v timedatectl >/dev/null 2>&1; then
    if timedatectl set-timezone "$SBCF_TIMEZONE" >/dev/null 2>&1; then
      sbcf_ok "系统时区已设置为 $SBCF_TIMEZONE"
      SBCF_OPT_SUMMARY+="tz($SBCF_TIMEZONE) "
      return 0
    fi
  fi
  if [[ -f "/usr/share/zoneinfo/$SBCF_TIMEZONE" ]]; then
    ln -snf "/usr/share/zoneinfo/$SBCF_TIMEZONE" /etc/localtime
    printf '%s\n' "$SBCF_TIMEZONE" > /etc/timezone 2>/dev/null || true
    sbcf_ok "系统时区已设置为 $SBCF_TIMEZONE"
    SBCF_OPT_SUMMARY+="tz($SBCF_TIMEZONE) "
  else
    sbcf_warn "未能设置时区 $SBCF_TIMEZONE（缺少 zoneinfo 或容器权限受限），已跳过。"
  fi
}

sbcf_optimize_journald() {
  command -v systemctl >/dev/null 2>&1 || return 0
  mkdir -p "$(dirname "$SBCF_JOURNALD_CONF")"
  cat > "$SBCF_JOURNALD_CONF" <<'EOF'
# Managed by sb-cf.sh
[Journal]
SystemMaxUse=100M
SystemKeepFree=200M
EOF
  command -v journalctl >/dev/null 2>&1 && journalctl --vacuum-size=100M >/dev/null 2>&1 || true
  systemctl restart systemd-journald >/dev/null 2>&1 || true
  sbcf_ok "已限制 systemd journald 日志上限为 100MB"
  SBCF_OPT_SUMMARY+="journald(100M) "
}

sbcf_optimize_ipv4_prefer() {
  if [[ -z "$SBCF_VPS_IPV4" || -z "$SBCF_VPS_IPV6" || "$SBCF_IP_VERSION" == "6" ]]; then
    return 0
  fi
  local line="precedence ::ffff:0:0/96  100"
  touch "$SBCF_GAI_CONF" 2>/dev/null || return 0
  if ! grep -Eq '^[[:space:]]*precedence[[:space:]]+::ffff:0:0/96[[:space:]]+100' "$SBCF_GAI_CONF"; then
    printf '\n# Managed by sb-cf.sh: prefer IPv4 on dual-stack VPS\n%s\n' "$line" >> "$SBCF_GAI_CONF"
  fi
  sbcf_ok "双栈 VPS 已配置出站 IPv4 优先（$SBCF_GAI_CONF）"
  SBCF_OPT_SUMMARY+="ipv4-prefer "
}

sbcf_setup_fail2ban() {
  [[ "$SBCF_FAIL2BAN" == "true" ]] || return 0
  sbcf_info "正在配置 fail2ban（仅防护 SSH，不修改现有 SSH 端口）..."
  export DEBIAN_FRONTEND=noninteractive
  if ! command -v fail2ban-client >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends fail2ban </dev/null
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y fail2ban </dev/null
    elif command -v yum >/dev/null 2>&1; then
      yum install -y fail2ban </dev/null
    elif command -v apk >/dev/null 2>&1; then
      apk add --no-cache fail2ban </dev/null
    else
      sbcf_warn "无法自动安装 fail2ban，已跳过。"
      return 0
    fi
  fi

  mkdir -p /etc/fail2ban/jail.d
  cat > /etc/fail2ban/jail.d/99-sbcf-sshd.local <<'EOF'
# Managed by sb-cf.sh
[sshd]
enabled = true
maxretry = 5
findtime = 10m
bantime = 1h
EOF

  if command -v apk >/dev/null 2>&1; then
    rc-update add fail2ban default >/dev/null 2>&1 || true
    rc-service fail2ban restart >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl enable --now fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true
  fi
  sbcf_ok "fail2ban SSH 防护已启用（保留原 SSH 端口不变）"
  SBCF_OPT_SUMMARY+="fail2ban "
}

sbcf_write_sshd_hardening_conf() {
  local target_file="$1" kbd_directive="$2" tmp_file
  install -d -m 755 "$(dirname "$target_file")"
  tmp_file="$(mktemp "$(dirname "$target_file")/.00-hardening.conf.XXXXXX")"
  chmod 600 "$tmp_file"
  cat > "$tmp_file" <<EOF
PubkeyAuthentication yes
AuthenticationMethods publickey
PasswordAuthentication no
${kbd_directive} no
PermitRootLogin prohibit-password
PermitEmptyPasswords no
EOF
  chmod 644 "$tmp_file"
  mv -f "$tmp_file" "$target_file"
}

sbcf_reload_sshd() {
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet ssh; then
      systemctl reload ssh
      return 0
    elif systemctl is-active --quiet sshd; then
      systemctl reload sshd
      return 0
    fi
  fi
  if command -v rc-service >/dev/null 2>&1; then
    if rc-service sshd status >/dev/null 2>&1; then
      rc-service sshd reload
      return 0
    fi
  fi
  return 1
}

sbcf_setup_ssh_key_auth() {
  [[ -n "$SBCF_SSH_PUBKEY" ]] || return 0

  local authorized_keys="$SBCF_SSH_DIR/authorized_keys"
  sbcf_info "正在配置 SSH 公钥登录（$authorized_keys）..."

  install -d -m 700 "$SBCF_SSH_DIR"
  touch "$authorized_keys"
  chmod 600 "$authorized_keys"
  grep -Fqx -- "$SBCF_SSH_PUBKEY" "$authorized_keys" || printf '%s\n' "$SBCF_SSH_PUBKEY" >> "$authorized_keys"
  if [[ ! -s "$authorized_keys" ]] || ! grep -Fqx -- "$SBCF_SSH_PUBKEY" "$authorized_keys"; then
    sbcf_die "SSH 公钥写入校验失败：$authorized_keys"
  fi

  if [[ "$SBCF_SSH_KEEP_PASSWORD" == "true" ]]; then
    sbcf_ok "SSH 公钥已写入 $authorized_keys（已指定 --ssh-keep-password，保留密码登录）"
    SBCF_OPT_SUMMARY+="ssh-key "
    return 0
  fi

  command -v sshd >/dev/null 2>&1 ||
    sbcf_die "未找到 sshd 命令，公钥已写入 $authorized_keys，但未修改 SSH 认证策略。"

  sbcf_init_tmp
  local had_existing="false" backup_file="$SBCF_TMP_DIR/00-hardening.conf.bak"
  if [[ -f "$SBCF_SSHD_HARDENING_CONF" ]]; then
    cp -p "$SBCF_SSHD_HARDENING_CONF" "$backup_file"
    had_existing="true"
  fi

  sbcf_write_sshd_hardening_conf "$SBCF_SSHD_HARDENING_CONF" "KbdInteractiveAuthentication"
  if ! sshd -t >/dev/null 2>&1; then
    sbcf_write_sshd_hardening_conf "$SBCF_SSHD_HARDENING_CONF" "ChallengeResponseAuthentication"
    if ! sshd -t >/dev/null 2>&1; then
      if [[ "$had_existing" == "true" ]]; then
        mv -f "$backup_file" "$SBCF_SSHD_HARDENING_CONF"
      else
        rm -f "$SBCF_SSHD_HARDENING_CONF"
      fi
      sbcf_die "sshd -t 校验失败，已自动回滚 $SBCF_SSHD_HARDENING_CONF（公钥已保留在 $authorized_keys）。"
    fi
  fi

  if ! sbcf_reload_sshd; then
    sbcf_warn "未找到运行中的 ssh/sshd 服务；$SBCF_SSHD_HARDENING_CONF 已写入并通过校验，请手动重载 sshd。"
  fi

  local effective=""
  effective="$(sshd -T 2>/dev/null || true)"
  if [[ -n "$effective" ]] && ! grep -Fxq "passwordauthentication no" <<<"$effective"; then
    sbcf_warn "sshd -T 显示 PasswordAuthentication 尚未生效为 no（可能主配置 $SBCF_SSHD_CONFIG 未在前面 Include $SBCF_SSHD_CONFIG_DIR/*.conf），请检查。"
  fi

  sbcf_ok "SSH 仅密钥登录已启用（公钥：$authorized_keys，配置：$SBCF_SSHD_HARDENING_CONF）"
  SBCF_OPT_SUMMARY+="ssh-key-only "
}

sbcf_run_vps_optimizations() {
  if [[ "$SBCF_OPTIMIZE" != "true" ]]; then
    sbcf_info "已指定 --no-optimize，跳过 VPS 系统优化。"
    sbcf_setup_fail2ban
    sbcf_setup_ssh_key_auth
    return 0
  fi

  sbcf_info "正在执行默认 VPS 优化（可用 --no-optimize 关闭）..."
  sbcf_optimize_sysctl
  sbcf_optimize_swap
  sbcf_optimize_timezone
  sbcf_optimize_journald
  sbcf_optimize_ipv4_prefer
  sbcf_setup_fail2ban
  sbcf_setup_ssh_key_auth
}

# --- acme.sh certificate issuance ---
sbcf_acme_has_domain() {
  local domain="$1"
  [[ -x "$SBCF_ACME_HOME/acme.sh" ]] || return 1
  "$SBCF_ACME_HOME/acme.sh" --list 2>/dev/null | awk -v d="$domain" 'NR>1 && $1==d { found=1; exit } END { exit !found }'
}

sbcf_acme_last_domain() {
  [[ -x "$SBCF_ACME_HOME/acme.sh" ]] || return 0
  "$SBCF_ACME_HOME/acme.sh" --list 2>/dev/null | awk 'NR>1 && NF>0 { last=$1 } END { print last }'
}

sbcf_issue_cert() {
  local email="$SBCF_EMAIL" rand rc=0 last_domain
  if [[ -z "$email" ]]; then
    rand="$(openssl rand -hex 4)"
    email="acme-${rand}@${SBCF_DOMAIN}"
  fi

  if [[ ! -x "$SBCF_ACME_HOME/acme.sh" ]]; then
    sbcf_init_tmp
    local acme_installer="$SBCF_TMP_DIR/get.acme.sh"
    sbcf_info "正在安装 acme.sh（注册邮箱：$email）..."
    curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$SBCF_ACME_INSTALL_URL" -o "$acme_installer"
    sh "$acme_installer" email="$email" </dev/null
    [[ -x "$SBCF_ACME_HOME/acme.sh" ]] || sbcf_die "acme.sh 安装失败：$SBCF_ACME_HOME/acme.sh 不存在。"
  else
    sbcf_info "检测到已安装 acme.sh：$SBCF_ACME_HOME/acme.sh"
  fi

  "$SBCF_ACME_HOME/acme.sh" --set-default-ca --server letsencrypt >/dev/null 2>&1 || true

  export CF_Account_ID="$CF_ACCOUNT_ID"
  export CF_Token="$CF_API_TOKEN"

  if [[ "$SBCF_FORCE_CERT" == "true" ]] || ! sbcf_acme_has_domain "$SBCF_DOMAIN"; then
    sbcf_info "正在通过 Cloudflare DNS-01 申请 Let's Encrypt EC-384 证书：$SBCF_DOMAIN"
    local issue_args=(--issue --dns dns_cf -d "$SBCF_DOMAIN" -k ec-384 --server letsencrypt)
    if [[ "$SBCF_FORCE_CERT" == "true" ]]; then
      issue_args+=(--force)
    fi
    "$SBCF_ACME_HOME/acme.sh" "${issue_args[@]}" || rc=$?
    if [[ "$rc" -ne 0 && "$rc" -ne 2 ]]; then
      sbcf_die "acme.sh 证书申请失败（退出码：$rc）。请检查 CF_Account_ID、CF_API_TOKEN 权限及网络连接。"
    fi
  else
    sbcf_info "acme.sh 中已存在 $SBCF_DOMAIN 的证书记录，跳过重新签发（如需强制重签可加 --force-cert）。"
  fi

  mkdir -p "$SBCF_CERT_DIR"
  sbcf_info "正在将证书安装到 $SBCF_CERT_DIR（兼容 sb.sh 路径并配置续期自动重载 sing-box）..."
  "$SBCF_ACME_HOME/acme.sh" --install-cert -d "$SBCF_DOMAIN" --ecc \
    --key-file "$SBCF_CERT_DIR/private.key" \
    --fullchain-file "$SBCF_CERT_DIR/cert.crt" \
    --reloadcmd "systemctl restart sing-box 2>/dev/null || rc-service sing-box restart 2>/dev/null || true"

  [[ -s "$SBCF_CERT_DIR/cert.crt" && -s "$SBCF_CERT_DIR/private.key" ]] ||
    sbcf_die "证书安装校验失败：$SBCF_CERT_DIR/cert.crt 或 private.key 为空。"

  printf '%s\n' "$SBCF_DOMAIN" > "$SBCF_CERT_DIR/ca.log"
  sbcf_ensure_cron_running

  last_domain="$(sbcf_acme_last_domain)"
  if [[ -n "$last_domain" && "$last_domain" != "$SBCF_DOMAIN" ]]; then
    sbcf_warn "检测到 acme.sh --list 最后一行域名为 '$last_domain' 而非 '$SBCF_DOMAIN'。"
    sbcf_warn "官方 sb.sh 刷新节点时会取 acme.sh --list 最后一行覆盖 $SBCF_CERT_DIR/ca.log；如节点域名不对，请用 '~/.acme.sh/acme.sh --remove -d $last_domain --ecc' 清理旧记录后重跑。"
  fi

  sbcf_ok "域名证书已就绪：$SBCF_CERT_DIR/cert.crt（域名：$SBCF_DOMAIN，已确认 cron 续期服务）"
}

# --- sb.sh JSON helpers & expect drivers ---
sbcf_sb_json_query() {
  local filter="$1"
  [[ -f "$SBCF_SB_DIR/sb.json" ]] || return 1
  sed 's#^[[:space:]]*//.*##' "$SBCF_SB_DIR/sb.json" | jq -r "$filter // empty"
}

sbcf_pick_vmess_cf_port() {
  local candidates port
  if [[ "$SBCF_VMESS_TLS" == "true" ]]; then
    candidates=(8443 2083 2053 2087 2096)
  else
    candidates=(8080 8880 2052 2082 2086 2095)
  fi
  for port in "${candidates[@]}"; do
    [[ "$port" != "$SBCF_REALITY_PORT" && "$port" != "$SBCF_HY2_PORT" ]] || continue
    if ! sbcf_port_is_listening "$port" TCP && ! sbcf_port_is_listening "$port" UDP; then
      printf '%s\n' "$port"
      return 0
    fi
  done
  printf '\n'
}

sbcf_preflight_custom_ports() {
  local port_rc
  if [[ -n "$SBCF_REALITY_PORT" ]]; then
    port_rc=0
    sbcf_port_is_listening "$SBCF_REALITY_PORT" TCP || port_rc=$?
    if [[ "$port_rc" -eq 0 ]]; then
      sbcf_die "指定的 Reality 端口 ${SBCF_REALITY_PORT}/TCP 已被其他进程占用，请先释放或取消固定端口。"
    fi
    port_rc=0
    sbcf_port_is_listening "$SBCF_REALITY_PORT" UDP || port_rc=$?
    if [[ "$port_rc" -eq 0 ]]; then
      sbcf_die "检测到 ${SBCF_REALITY_PORT}/UDP 已被占用；官方 sb.sh 安装时要求自定义端口 TCP/UDP 均空闲，请先释放或取消固定端口。"
    fi
  fi
  if [[ -n "$SBCF_HY2_PORT" ]]; then
    port_rc=0
    sbcf_port_is_listening "$SBCF_HY2_PORT" UDP || port_rc=$?
    if [[ "$port_rc" -eq 0 ]]; then
      sbcf_die "指定的 Hysteria2 端口 ${SBCF_HY2_PORT}/UDP 已被其他进程占用，请先释放或取消固定端口。"
    fi
    port_rc=0
    sbcf_port_is_listening "$SBCF_HY2_PORT" TCP || port_rc=$?
    if [[ "$port_rc" -eq 0 ]]; then
      sbcf_die "检测到 ${SBCF_HY2_PORT}/TCP 已被占用；官方 sb.sh 安装时要求自定义端口 TCP/UDP 均空闲，请先释放或取消固定端口。"
    fi
  fi
}

sbcf_patch_sb_inbound_port() {
  local tag="$1" new_port="$2" file tmp
  for file in "$SBCF_SB_DIR/sb10.json" "$SBCF_SB_DIR/sb11.json" "$SBCF_SB_DIR/sb.json"; do
    [[ -f "$file" ]] || continue
    tmp="$(mktemp "${file}.XXXXXX")"
    awk -v tag="\"$tag\"" -v port="$new_port" '
      index($0, "\"tag\"") && index($0, tag) { in_block = 1 }
      in_block && /"listen_port"[[:space:]]*:/ {
        sub(/"listen_port"[[:space:]]*:[[:space:]]*[0-9]+/, "\"listen_port\": " port)
        in_block = 0
      }
      { print }
    ' "$file" > "$tmp"
    mv -f -- "$tmp" "$file"
  done
}

sbcf_run_sb_fresh() {
  sbcf_init_tmp
  local sb_script="$SBCF_TMP_DIR/sb.sh"
  local port_mode="1" vm_cf_port=""
  if [[ -n "$SBCF_REALITY_PORT" || -n "$SBCF_HY2_PORT" ]]; then
    sbcf_preflight_custom_ports
    port_mode="2"
    vm_cf_port="$(sbcf_pick_vmess_cf_port)"
    sbcf_info "启用自定义固定端口：Reality=${SBCF_REALITY_PORT:-随机}/TCP，Hysteria2=${SBCF_HY2_PORT:-随机}/UDP，Vmess=${vm_cf_port:-随机}/TCP"
  fi

  sbcf_info "正在下载官方 sing-box-yg 脚本：$SBCF_SB_URL"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$SBCF_SB_URL" -o "$sb_script"
  chmod +x "$sb_script"

  local fw_choice="1" ip_choice="1"
  [[ "$SBCF_KEEP_FIREWALL" == "true" ]] && fw_choice="2"
  [[ "$SBCF_DNS_TYPE" == "AAAA" ]] && ip_choice="2"

  sbcf_info "开始无交互安装 sing-box-yg（自动选择已签发的 $SBCF_DOMAIN 域名证书）..."
  export DEBIAN_FRONTEND=noninteractive
  export SBCF_SB_SCRIPT="$sb_script"
  export SBCF_FW_CHOICE="$fw_choice"
  export SBCF_IP_CHOICE="$ip_choice"
  export SBCF_PORT_MODE="$port_mode"
  export SBCF_EXPECT_VL_PORT="$SBCF_REALITY_PORT"
  export SBCF_EXPECT_VM_PORT="$vm_cf_port"
  export SBCF_EXPECT_HY2_PORT="$SBCF_HY2_PORT"

  expect <<'EOF'
set timeout 300
match_max 16384
set fw_choice $env(SBCF_FW_CHOICE)
set ip_choice $env(SBCF_IP_CHOICE)
set port_mode $env(SBCF_PORT_MODE)
set vl_port $env(SBCF_EXPECT_VL_PORT)
set vm_port $env(SBCF_EXPECT_VM_PORT)
set hy2_port $env(SBCF_EXPECT_HY2_PORT)
set stage "menu"

spawn bash $env(SBCF_SB_SCRIPT)

expect {
  -re {请输入数字【0-16】} {
    send "1\r"
    set stage "wait"
    exp_continue
  }
  -re {是否开放端口，关闭防火墙} {
    set stage "firewall"
    exp_continue
  }
  -re {使用哪个内核版本} {
    set stage "kernel"
    exp_continue
  }
  -re {是否使用 .* 域名IP证书} {
    set stage "cert_existing"
    exp_continue
  }
  -re {是否申请一个Acme域名IP证书} {
    send_user "\n[sb-cf] 错误：sb.sh 未检测到 /root/ygkkkca/ 域名证书。\n"
    exit 21
  }
  -re {三、设置各个协议端口} {
    set stage "ports"
    exp_continue
  }
  -re {设置Vless-reality端口.*：} {
    send "${vl_port}\r"
    exp_continue
  }
  -re {设置Vmess-ws端口.*：} {
    send "${vm_port}\r"
    exp_continue
  }
  -re {设置Hysteria2主端口.*：} {
    send "${hy2_port}\r"
    exp_continue
  }
  -re {设置Tuic5主端口.*：} {
    send "\r"
    exp_continue
  }
  -re {设置Anytls主端口.*：} {
    send "\r"
    exp_continue
  }
  -re {端口被占用，请重新输入端口} {
    send_user "\n[sb-cf] 错误：自定义端口被占用，安装中止。\n"
    exit 26
  }
  -re {调整IPv4/IPV6配置输出} {
    set stage "ipstack"
    exp_continue
  }
  -re {请选择【1-2】：} {
    if {$stage eq "firewall"} {
      send "$fw_choice\r"
    } elseif {$stage eq "kernel"} {
      send "1\r"
    } elseif {$stage eq "cert_existing"} {
      send "2\r"
    } elseif {$stage eq "ipstack"} {
      send "$ip_choice\r"
    } else {
      send "1\r"
    }
    set stage "wait"
    exp_continue
  }
  -re {请输入【1-2】：} {
    send "${port_mode}\r"
    set stage "wait"
    exp_continue
  }
  timeout {
    send_user "\n[sb-cf] 错误：等待 sb.sh 提示超时（当前阶段：$stage）。\n"
    exit 22
  }
  eof {
    catch wait result
    set code [lindex $result 3]
    exit $code
  }
}
EOF
}

sbcf_sb_toggle_cert() {
  local proto_choice="$1"
  export SBCF_SB_BIN_PATH="$SBCF_SB_BIN"
  export SBCF_PROTO_CHOICE="$proto_choice"

  expect <<'EOF'
set timeout 120
match_max 16384
set proto_choice $env(SBCF_PROTO_CHOICE)

spawn bash $env(SBCF_SB_BIN_PATH)

expect {
  -re {请输入数字【0-16】} {
    send "3\r"
    exp_continue
  }
  -re {请选择【0-9】：} {
    send "1\r"
    exp_continue
  }
  -re {请选择：} {
    send "$proto_choice\r"
    exp_continue
  }
  timeout {
    send_user "\n[sb-cf] 错误：切换证书菜单超时（协议选项：$proto_choice）。\n"
    exit 23
  }
  eof {
    catch wait result
    exit [lindex $result 3]
  }
}
EOF
}

sbcf_sb_set_reality_sni() {
  local sni="$1"
  export SBCF_SB_BIN_PATH="$SBCF_SB_BIN"
  export SBCF_REALITY_TARGET_SNI="$sni"

  expect <<'EOF'
set timeout 120
match_max 16384
set target_sni $env(SBCF_REALITY_TARGET_SNI)

spawn bash $env(SBCF_SB_BIN_PATH)

expect {
  -re {请输入数字【0-16】} {
    send "3\r"
    exp_continue
  }
  -re {请选择【0-9】：} {
    send "1\r"
    exp_continue
  }
  -re {请选择：} {
    send "1\r"
    exp_continue
  }
  -re {请输入vless-reality域名} {
    send "$target_sni\r"
    exp_continue
  }
  timeout {
    send_user "\n[sb-cf] 错误：设置 Reality 域名超时。\n"
    exit 24
  }
  eof {
    catch wait result
    exit [lindex $result 3]
  }
}
EOF
}

sbcf_sb_refresh_nodes() {
  export SBCF_SB_BIN_PATH="$SBCF_SB_BIN"

  expect <<'EOF'
set timeout 120
match_max 16384

spawn bash $env(SBCF_SB_BIN_PATH)

expect {
  -re {请输入数字【0-16】} {
    send "9\r"
    exp_continue
  }
  -re {请选择【0-3】：} {
    send "1\r"
    exp_continue
  }
  timeout {
    send_user "\n[sb-cf] 错误：刷新节点超时。\n"
    exit 25
  }
  eof {
    catch wait result
    exit [lindex $result 3]
  }
}
EOF
}

sbcf_restart_sing_box() {
  if command -v apk >/dev/null 2>&1; then
    rc-service sing-box restart >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl restart sing-box >/dev/null 2>&1 || true
  fi
}

sbcf_configure_existing_sb() {
  if [[ ! -x "$SBCF_SB_BIN" ]]; then
    sbcf_info "未找到 $SBCF_SB_BIN，正在重新下载官方 sb.sh..."
    curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$SBCF_SB_URL" -o "$SBCF_SB_BIN"
    chmod +x "$SBCF_SB_BIN"
  fi

  sbcf_info "检测到已安装 sing-box-yg，正在按需切换各协议至域名证书..."

  local vm_tls vm_key vm_sni hy2_key tu5_key an_key an_type changed=0
  vm_tls="$(sbcf_sb_json_query '.inbounds[1].tls.enabled')"
  vm_key="$(sbcf_sb_json_query '.inbounds[1].tls.key_path')"
  vm_sni="$(sbcf_sb_json_query '.inbounds[1].tls.server_name')"
  hy2_key="$(sbcf_sb_json_query '.inbounds[2].tls.key_path')"
  tu5_key="$(sbcf_sb_json_query '.inbounds[3].tls.key_path')"
  an_type="$(sbcf_sb_json_query '.inbounds[4].type')"
  an_key="$(sbcf_sb_json_query '.inbounds[4].tls.key_path')"

  if [[ "$SBCF_VMESS_TLS" == "true" ]]; then
    if [[ "$vm_tls" != "true" || "$vm_key" == "$SBCF_SB_DIR/private.key" ]]; then
      sbcf_info "切换 Vmess-ws 至域名证书并开启 TLS..."
      sbcf_sb_toggle_cert 2
      changed=1
    elif [[ "$vm_sni" != "$SBCF_DOMAIN" ]]; then
      sbcf_info "更新 Vmess-ws-tls 域名：$vm_sni -> $SBCF_DOMAIN..."
      sbcf_sb_toggle_cert 2
      sbcf_sb_toggle_cert 2
      changed=1
    fi
  else
    if [[ "$vm_tls" == "true" ]]; then
      sbcf_info "按 --vmess-no-tls 要求关闭 Vmess-ws TLS..."
      sbcf_sb_toggle_cert 2
      changed=1
    fi
  fi

  if [[ "$hy2_key" == "$SBCF_SB_DIR/private.key" ]]; then
    sbcf_info "切换 Hysteria2 至域名证书..."
    sbcf_sb_toggle_cert 3
    changed=1
  fi

  if [[ "$tu5_key" == "$SBCF_SB_DIR/private.key" ]]; then
    sbcf_info "切换 Tuic5 至域名证书..."
    sbcf_sb_toggle_cert 4
    changed=1
  fi

  if [[ "$an_type" == "anytls" && "$an_key" == "$SBCF_SB_DIR/private.key" ]]; then
    sbcf_info "切换 Anytls 至域名证书..."
    sbcf_sb_toggle_cert 5
    changed=1
  fi

  if [[ -n "$SBCF_REALITY_SNI" ]]; then
    local cur_vl_sni
    cur_vl_sni="$(sbcf_sb_json_query '.inbounds[0].tls.server_name')"
    if [[ "$cur_vl_sni" != "$SBCF_REALITY_SNI" ]]; then
      sbcf_info "更新 Vless-reality 伪装域名：$cur_vl_sni -> $SBCF_REALITY_SNI..."
      sbcf_sb_set_reality_sni "$SBCF_REALITY_SNI"
      changed=1
    fi
  fi

  local port_changed=0 cur_vl_port cur_hy2_port port_rc
  if [[ -n "$SBCF_REALITY_PORT" ]]; then
    cur_vl_port="$(sbcf_sb_json_query '.inbounds[0].listen_port')"
    if [[ "$cur_vl_port" != "$SBCF_REALITY_PORT" ]]; then
      port_rc=0
      sbcf_port_is_listening "$SBCF_REALITY_PORT" TCP || port_rc=$?
      [[ "$port_rc" -ne 0 ]] || sbcf_die "指定的 Reality 端口 ${SBCF_REALITY_PORT}/TCP 已被占用。"
      sbcf_info "更新 Vless-reality 端口：$cur_vl_port -> $SBCF_REALITY_PORT/TCP..."
      sbcf_patch_sb_inbound_port "vless-sb" "$SBCF_REALITY_PORT"
      port_changed=1
    fi
  fi
  if [[ -n "$SBCF_HY2_PORT" ]]; then
    cur_hy2_port="$(sbcf_sb_json_query '.inbounds[2].listen_port')"
    if [[ "$cur_hy2_port" != "$SBCF_HY2_PORT" ]]; then
      port_rc=0
      sbcf_port_is_listening "$SBCF_HY2_PORT" UDP || port_rc=$?
      [[ "$port_rc" -ne 0 ]] || sbcf_die "指定的 Hysteria2 端口 ${SBCF_HY2_PORT}/UDP 已被占用。"
      sbcf_info "更新 Hysteria2 端口：$cur_hy2_port -> $SBCF_HY2_PORT/UDP..."
      sbcf_patch_sb_inbound_port "hy2-sb" "$SBCF_HY2_PORT"
      port_changed=1
    fi
  fi

  if [[ "$changed" -eq 0 || "$port_changed" -eq 1 ]]; then
    sbcf_info "重启 sing-box 加载最新证书与端口配置..."
    sbcf_restart_sing_box
  fi

  sbcf_info "正在执行 sb -> 9 -> 1 刷新全部节点链接与客户端配置..."
  sbcf_sb_refresh_nodes
}

sbcf_deploy_or_update_sb() {
  if [[ ! -f "$SBCF_SB_DIR/sb.json" ]]; then
    sbcf_run_sb_fresh
    [[ -f "$SBCF_SB_DIR/sb.json" ]] || sbcf_die "sb.sh 安装后未生成 $SBCF_SB_DIR/sb.json，请检查上方日志。"

    local need_refresh=0
    if [[ "$SBCF_VMESS_TLS" == "false" ]]; then
      sbcf_info "按 --vmess-no-tls 要求关闭 Vmess-ws TLS..."
      sbcf_sb_toggle_cert 2
      need_refresh=1
    fi
    if [[ -n "$SBCF_REALITY_SNI" ]]; then
      sbcf_info "按 --reality-sni 要求更新 Vless-reality 伪装域名为 $SBCF_REALITY_SNI..."
      sbcf_sb_set_reality_sni "$SBCF_REALITY_SNI"
      need_refresh=1
    fi
    if [[ "$need_refresh" -eq 1 ]]; then
      sbcf_sb_refresh_nodes
    fi
  else
    sbcf_configure_existing_sb
  fi
}

# --- Cloudflare Fixed Argo Tunnel (6th node, separate proxied subdomain) ---
sbcf_derive_argo_domain() {
  local domain="$1" zone_name="$2" prefix label
  if [[ "$domain" == "$zone_name" ]]; then
    printf 'argo.%s\n' "$zone_name"
    return 0
  fi
  if [[ "$domain" == *".${zone_name}" ]]; then
    prefix="${domain%."${zone_name}"}"
  else
    prefix="${domain%%.*}"
  fi
  # Flatten dots to dashes so Argo always stays a 1st-level subdomain covered by CF Free Universal SSL (*.zone)
  label="argo-${prefix//./-}"
  label="${label:0:63}"
  label="${label%-}"
  printf '%s.%s\n' "$label" "$zone_name"
}

sbcf_argo_tunnel_name() {
  local argo_domain="$1" name
  name="sbcf-${argo_domain//./-}"
  name="${name:0:63}"
  name="${name%-}"
  printf '%s\n' "$name"
}

sbcf_cf_ensure_argo_cname() {
  local zone_id="$1" argo_domain="$2" target="$3"
  local encoded_domain conflict_resp conflict_count cname_resp cname_count rec_id rec_content rec_proxied rec_ttl payload mut_resp
  encoded_domain="$(sbcf_uri_encode "$argo_domain")"

  for rec_type in A AAAA; do
    conflict_resp="$(sbcf_cf_api GET "/zones/${zone_id}/dns_records?type=${rec_type}&name=${encoded_domain}")" ||
      sbcf_die "查询 Argo 域名 $rec_type 记录失败。"
    if [[ "$(jq -r '.success // false' <<<"$conflict_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
      sbcf_die "查询 Argo 域名 DNS 失败：$(sbcf_cf_error_summary "$conflict_resp")"
    fi
    conflict_count="$(jq -r '.result | length' <<<"$conflict_resp")"
    if [[ "$conflict_count" -gt 0 ]]; then
      sbcf_die "Argo 域名 $argo_domain 已存在 $rec_type 记录，无法创建 CNAME；请通过 --argo-domain 指定其他未占用子域名。"
    fi
  done

  cname_resp="$(sbcf_cf_api GET "/zones/${zone_id}/dns_records?type=CNAME&name=${encoded_domain}")" ||
    sbcf_die "查询 Argo 域名 CNAME 记录失败。"
  if [[ "$(jq -r '.success // false' <<<"$cname_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "查询 Argo 域名 CNAME 记录失败：$(sbcf_cf_error_summary "$cname_resp")"
  fi

  cname_count="$(jq -r '.result | length' <<<"$cname_resp")"
  if [[ "$cname_count" -eq 0 ]]; then
    payload="$(jq -nc \
      --arg name "$argo_domain" \
      --arg content "$target" \
      '{type:"CNAME", name:$name, content:$content, ttl:1, proxied:true}')"
    mut_resp="$(sbcf_cf_api POST "/zones/${zone_id}/dns_records" "$payload")" ||
      sbcf_die "创建 Argo CNAME 记录请求失败。"
    if [[ "$(jq -r '.success // false' <<<"$mut_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
      sbcf_die "创建 Argo CNAME 记录失败：$(sbcf_cf_error_summary "$mut_resp")"
    fi
    sbcf_ok "已自动创建 Argo 专用 CNAME 解析：$argo_domain -> $target（独立小黄云，不影响主域名 $SBCF_DOMAIN）"
    return 0
  fi

  rec_id="$(jq -r '.result[0].id' <<<"$cname_resp")"
  rec_content="$(jq -r '.result[0].content' <<<"$cname_resp")"
  rec_proxied="$(jq -r '.result[0].proxied' <<<"$cname_resp")"
  rec_ttl="$(jq -r '.result[0].ttl // 1' <<<"$cname_resp")"

  if [[ "$rec_content" == "$target" && "$rec_proxied" == "true" ]]; then
    sbcf_ok "Argo 专用 CNAME 解析已就绪：$argo_domain -> $target（独立小黄云）"
    return 0
  fi

  payload="$(jq -nc \
    --arg name "$argo_domain" \
    --arg content "$target" \
    --argjson ttl "$rec_ttl" \
    '{type:"CNAME", name:$name, content:$content, ttl:$ttl, proxied:true}')"
  mut_resp="$(sbcf_cf_api PUT "/zones/${zone_id}/dns_records/${rec_id}" "$payload")" ||
    sbcf_die "更新 Argo CNAME 记录请求失败。"
  if [[ "$(jq -r '.success // false' <<<"$mut_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "更新 Argo CNAME 记录失败：$(sbcf_cf_error_summary "$mut_resp")"
  fi
  sbcf_ok "已更新 Argo 专用 CNAME 解析：$argo_domain -> $target（独立小黄云）"
}

sbcf_cloudflared_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64\n' ;;
    aarch64|arm64) printf 'arm64\n' ;;
    armv7l|armv7) printf 'arm\n' ;;
    *) sbcf_die "cloudflared 不支持当前 CPU 架构：$(uname -m)" ;;
  esac
}

sbcf_install_cloudflared() {
  if [[ -x "$SBCF_CLOUDFLARED_BIN" ]]; then
    return 0
  fi
  local arch url
  arch="$(sbcf_cloudflared_arch)"
  url="${SBCF_CLOUDFLARED_BASE_URL}/cloudflared-linux-${arch}"
  sbcf_info "正在下载官方 cloudflared ($arch)：$url"
  mkdir -p "$(dirname "$SBCF_CLOUDFLARED_BIN")"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$url" -o "$SBCF_CLOUDFLARED_BIN"
  chmod +x "$SBCF_CLOUDFLARED_BIN"
}

sbcf_install_argo_service() {
  local tunnel_token="$1"
  mkdir -p "$(dirname "$SBCF_ARGO_ENV_FILE")"
  (
    umask 077
    printf 'TUNNEL_TOKEN=%s\n' "$tunnel_token" > "$SBCF_ARGO_ENV_FILE"
  )

  if command -v apk >/dev/null 2>&1; then
    cat > /etc/init.d/argo <<EOF
#!/sbin/openrc-run
description="Cloudflare Argo Tunnel (managed by sb-cf.sh)"
command="${SBCF_CLOUDFLARED_BIN}"
command_args="tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run"
pidfile="/run/argo.pid"
command_background="yes"

depend() {
  need net
}

start_pre() {
  if [ -f "${SBCF_ARGO_ENV_FILE}" ]; then
    set -a
    . "${SBCF_ARGO_ENV_FILE}"
    set +a
  fi
}
EOF
    chmod +x /etc/init.d/argo
    rc-update add argo default >/dev/null 2>&1 || true
    rc-service argo restart >/dev/null 2>&1 || rc-service argo start >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    cat > /etc/systemd/system/argo.service <<EOF
[Unit]
Description=Cloudflare Argo Tunnel (managed by sb-cf.sh)
After=network-online.target sing-box.service
Wants=network-online.target

[Service]
Type=simple
NoNewPrivileges=yes
EnvironmentFile=${SBCF_ARGO_ENV_FILE}
ExecStart=${SBCF_CLOUDFLARED_BIN} tunnel --no-autoupdate --edge-ip-version auto --protocol http2 run
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now argo.service >/dev/null 2>&1 || true
    systemctl restart argo.service >/dev/null 2>&1 || true
  else
    sbcf_warn "未检测到 systemd 或 OpenRC，无法注册 argo 开机自启服务。"
  fi
}

sbcf_argo_service_is_active() {
  if command -v apk >/dev/null 2>&1; then
    rc-service argo status 2>/dev/null | grep -qw started
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet argo.service 2>/dev/null
  else
    return 1
  fi
}

sbcf_build_argo_vmess_link() {
  local argo_domain="$1" uuid="$2" ws_path="$3" cdn_host="$4" host_label="$5" json b64
  json="$(jq -nc \
    --arg add "$cdn_host" \
    --arg host "$argo_domain" \
    --arg id "$uuid" \
    --arg path "$ws_path" \
    --arg ps "vm-argo-${host_label}" \
    '{add:$add, aid:"0", host:$host, id:$id, net:"ws", path:$path, port:"443", ps:$ps, tls:"tls", sni:$host, fp:"chrome", type:"none", v:"2"}')"
  b64="$(printf '%s' "$json" | base64 | tr -d '\r\n')"
  printf 'vmess://%s\n' "$b64"
}

sbcf_setup_argo() {
  if [[ "$SBCF_ARGO" == "false" ]]; then
    sbcf_info "已指定 --no-argo，跳过第 6 个 Argo 节点配置。"
    return 0
  fi

  [[ -f "$SBCF_SB_DIR/sb.json" ]] || sbcf_die "缺少 $SBCF_SB_DIR/sb.json，无法配置 Argo 隧道。"

  if [[ -z "$SBCF_CF_ZONE_ID" || -z "$SBCF_CF_ZONE_NAME" ]]; then
    sbcf_cf_find_zone "$SBCF_DOMAIN"
  fi

  local argo_domain="$SBCF_ARGO_DOMAIN" argo_zone_id="$SBCF_CF_ZONE_ID" argo_zone_name="$SBCF_CF_ZONE_NAME"
  if [[ -z "$argo_domain" ]]; then
    argo_domain="$(sbcf_derive_argo_domain "$SBCF_DOMAIN" "$SBCF_CF_ZONE_NAME")"
  else
    if [[ "$argo_domain" != "$SBCF_CF_ZONE_NAME" && "$argo_domain" != *".${SBCF_CF_ZONE_NAME}" ]]; then
      sbcf_cf_find_zone "$argo_domain"
      argo_zone_id="$SBCF_CF_ZONE_ID"
      argo_zone_name="$SBCF_CF_ZONE_NAME"
    fi
    local sub_prefix="${argo_domain%."${argo_zone_name}"}"
    if [[ "$argo_domain" != "$argo_zone_name" && "$sub_prefix" == *.* ]]; then
      sbcf_warn "自定义 Argo 域名 $argo_domain 为多级子域名；Cloudflare 免费版 Universal SSL 仅覆盖 *.${argo_zone_name}（一级子域名），建议改用 argo-xxx.${argo_zone_name}。"
    fi
  fi

  if [[ "$argo_domain" == "$SBCF_DOMAIN" ]]; then
    sbcf_die "Argo 域名不能与主域名 $SBCF_DOMAIN 相同。"
  fi

  local tunnel_name encoded_tname list_resp ok tunnel_id create_payload create_resp token_resp tunnel_token
  tunnel_name="$(sbcf_argo_tunnel_name "$argo_domain")"
  encoded_tname="$(sbcf_uri_encode "$tunnel_name")"

  sbcf_info "正在通过 Cloudflare API 配置固定 Argo 隧道（隧道名：$tunnel_name，域名：$argo_domain）..."
  list_resp="$(sbcf_cf_api GET "/accounts/${CF_ACCOUNT_ID}/cfd_tunnel?name=${encoded_tname}&is_deleted=false")" || {
    if [[ "$SBCF_ARGO" == "auto" ]]; then
      sbcf_warn "请求 Cloudflare Tunnel API 失败，已跳过第 6 个 Argo 节点。"
      return 0
    fi
    sbcf_die "请求 Cloudflare Tunnel API 失败。"
  }

  ok="$(jq -r '.success // false' <<<"$list_resp" 2>/dev/null || printf 'false')"
  if [[ "$ok" != "true" ]]; then
    if [[ "$SBCF_ARGO" == "auto" ]]; then
      sbcf_warn "当前 API Token 未开启 Account -> Cloudflare Tunnel -> Edit 权限（$(sbcf_cf_error_summary "$list_resp")），已跳过第 6 个 Argo 节点；其余 5 协议不受影响。"
      return 0
    fi
    sbcf_die "无法访问 Cloudflare Tunnel API（请给 API Token 添加 Account -> Cloudflare Tunnel -> Edit 权限）：$(sbcf_cf_error_summary "$list_resp")"
  fi

  tunnel_id="$(jq -r '.result[0].id // empty' <<<"$list_resp")"
  if [[ -z "$tunnel_id" ]]; then
    local secret
    secret="$(openssl rand -base64 32 | tr -d '\r\n')"
    create_payload="$(jq -nc --arg name "$tunnel_name" --arg secret "$secret" '{name:$name, config_src:"cloudflare", tunnel_secret:$secret}')"
    create_resp="$(sbcf_cf_api POST "/accounts/${CF_ACCOUNT_ID}/cfd_tunnel" "$create_payload")" ||
      sbcf_die "创建 Cloudflare Argo 隧道请求失败。"
    if [[ "$(jq -r '.success // false' <<<"$create_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
      sbcf_die "创建 Cloudflare Argo 隧道失败（请确认 Token 具备 Cloudflare Tunnel:Edit 权限）：$(sbcf_cf_error_summary "$create_resp")"
    fi
    tunnel_id="$(jq -r '.result.id // empty' <<<"$create_resp")"
    [[ -n "$tunnel_id" ]] || sbcf_die "创建 Cloudflare Argo 隧道未返回有效 tunnel_id。"
    sbcf_ok "已创建新的固定 Argo 隧道：$tunnel_name ($tunnel_id)"
  else
    sbcf_info "复用已有固定 Argo 隧道：$tunnel_name ($tunnel_id)"
  fi

  token_resp="$(sbcf_cf_api GET "/accounts/${CF_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/token")" ||
    sbcf_die "获取 Argo 隧道运行 Token 失败。"
  if [[ "$(jq -r '.success // false' <<<"$token_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "获取 Argo 隧道运行 Token 失败：$(sbcf_cf_error_summary "$token_resp")"
  fi
  tunnel_token="$(jq -r '.result // empty' <<<"$token_resp")"
  [[ -n "$tunnel_token" ]] || sbcf_die "Cloudflare 未返回有效的 Argo 隧道 Token。"

  local uuid vm_port vm_tls ws_path cfg_payload cfg_resp
  uuid="$(sbcf_sb_json_query '.inbounds[0].users[0].uuid')"
  vm_port="$(sbcf_sb_json_query '.inbounds[1].listen_port')"
  vm_tls="$(sbcf_sb_json_query '.inbounds[1].tls.enabled')"
  ws_path="$(sbcf_sb_json_query '.inbounds[1].transport.path')"
  [[ -n "$uuid" && -n "$vm_port" && -n "$ws_path" ]] ||
    sbcf_die "无法从 $SBCF_SB_DIR/sb.json 读取 Vmess 参数（uuid/port/path），无法绑定 Argo 隧道。"

  if [[ "$vm_tls" == "true" ]]; then
    cfg_payload="$(jq -nc \
      --arg host "$argo_domain" \
      --arg svc "https://127.0.0.1:${vm_port}" \
      --arg sni "$SBCF_DOMAIN" \
      '{config:{ingress:[{hostname:$host, service:$svc, originRequest:{originServerName:$sni, noTLSVerify:true}}, {service:"http_status:404"}]}}')"
  else
    cfg_payload="$(jq -nc \
      --arg host "$argo_domain" \
      --arg svc "http://127.0.0.1:${vm_port}" \
      '{config:{ingress:[{hostname:$host, service:$svc}, {service:"http_status:404"}]}}')"
  fi

  cfg_resp="$(sbcf_cf_api PUT "/accounts/${CF_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/configurations" "$cfg_payload")" ||
    sbcf_die "写入 Argo 隧道回源路由配置失败。"
  if [[ "$(jq -r '.success // false' <<<"$cfg_resp" 2>/dev/null || printf 'false')" != "true" ]]; then
    sbcf_die "写入 Argo 隧道回源路由配置失败：$(sbcf_cf_error_summary "$cfg_resp")"
  fi

  sbcf_cf_ensure_argo_cname "$argo_zone_id" "$argo_domain" "${tunnel_id}.cfargotunnel.com"
  sbcf_install_cloudflared
  sbcf_install_argo_service "$tunnel_token"

  local host_label
  host_label="$(hostname 2>/dev/null || printf 'vps')"
  SBCF_ARGO_ACTIVE_DOMAIN="$argo_domain"
  SBCF_ARGO_LINK="$(sbcf_build_argo_vmess_link "$argo_domain" "$uuid" "$ws_path" "$SBCF_ARGO_CDN_HOST" "$host_label")"

  printf '%s\n' "$argo_domain" > "$SBCF_SB_DIR/sbargoym.log"
  printf '%s\n' "$SBCF_ARGO_LINK" > "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt"
  if [[ -f "$SBCF_SB_DIR/jhdy.txt" ]] && ! grep -Fxq "$SBCF_ARGO_LINK" "$SBCF_SB_DIR/jhdy.txt"; then
    printf '%s\n' "$SBCF_ARGO_LINK" >> "$SBCF_SB_DIR/jhdy.txt"
  fi
  sbcf_ok "第 6 个 Argo 固定隧道节点已就绪：$argo_domain -> 本地 Vmess(${vm_tls:+TLS=}$vm_tls, 127.0.0.1:$vm_port)"
}

# --- verification & final output ---
sbcf_service_is_active() {
  if command -v apk >/dev/null 2>&1; then
    rc-service sing-box status 2>/dev/null | grep -qw started
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet sing-box 2>/dev/null
  else
    return 1
  fi
}

sbcf_detect_ssh_ports() {
  local -a ports=()
  local p found existing

  if command -v sshd >/dev/null 2>&1; then
    while IFS= read -r p; do
      if sbcf_is_port "$p"; then
        found="false"
        for existing in "${ports[@]+"${ports[@]}"}"; do
          [[ "$existing" == "$p" ]] && { found="true"; break; }
        done
        [[ "$found" == "false" ]] && ports+=("$p")
      fi
    done < <(sshd -T 2>/dev/null | awk '$1 == "port" { print $2 }' || true)
  fi

  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    p="$(awk '{ print $4 }' <<<"$SSH_CONNECTION" 2>/dev/null || true)"
    if sbcf_is_port "$p"; then
      found="false"
      for existing in "${ports[@]+"${ports[@]}"}"; do
        [[ "$existing" == "$p" ]] && { found="true"; break; }
      done
      [[ "$found" == "false" ]] && ports+=("$p")
    fi
  fi

  if [[ "${#ports[@]}" -eq 0 ]]; then
    ports+=("22")
  fi

  printf '%s\n' "${ports[@]}"
}

sbcf_setup_ufw() {
  [[ "$SBCF_UFW" == "true" ]] || return 0

  if ! command -v ufw >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      sbcf_info "正在安装 ufw..."
      export DEBIAN_FRONTEND=noninteractive
      apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends ufw </dev/null
    else
      sbcf_warn "当前系统非 Debian/Ubuntu 且未安装 ufw，已跳过 UFW 防火墙配置。"
      return 0
    fi
  fi

  local -a rules=()
  local rule p spec

  _sbcf_add_ufw_rule() {
    local r="$1" e
    for e in "${rules[@]+"${rules[@]}"}"; do
      [[ "$e" == "$r" ]] && return 0
    done
    rules+=("$r")
  }

  while IFS= read -r p; do
    sbcf_is_port "$p" && _sbcf_add_ufw_rule "${p}/tcp"
  done < <(sbcf_detect_ssh_ports)

  if [[ -f "$SBCF_SB_DIR/sb.json" ]]; then
    local vl_port vm_port hy2_port tu5_port an_port
    vl_port="$(sbcf_sb_json_query '.inbounds[0].listen_port' || true)"
    vm_port="$(sbcf_sb_json_query '.inbounds[1].listen_port' || true)"
    hy2_port="$(sbcf_sb_json_query '.inbounds[2].listen_port' || true)"
    tu5_port="$(sbcf_sb_json_query '.inbounds[3].listen_port' || true)"
    an_port="$(sbcf_sb_json_query '.inbounds[4].listen_port' || true)"
    sbcf_is_port "$vl_port" && _sbcf_add_ufw_rule "${vl_port}/tcp"
    sbcf_is_port "$vm_port" && _sbcf_add_ufw_rule "${vm_port}/tcp"
    sbcf_is_port "$hy2_port" && _sbcf_add_ufw_rule "${hy2_port}/udp"
    sbcf_is_port "$tu5_port" && _sbcf_add_ufw_rule "${tu5_port}/udp"
    sbcf_is_port "$an_port" && _sbcf_add_ufw_rule "${an_port}/tcp"
  fi

  if [[ -n "$SBCF_UFW_EXTRA_PORTS" ]]; then
    local -a extra_specs=()
    IFS=',' read -r -a extra_specs <<< "$SBCF_UFW_EXTRA_PORTS"
    for spec in "${extra_specs[@]}"; do
      spec="$(sbcf_trim "$spec")"
      [[ -n "$spec" ]] || continue
      if [[ "$spec" == */* ]]; then
        _sbcf_add_ufw_rule "$spec"
      else
        _sbcf_add_ufw_rule "${spec}/tcp"
      fi
    done
  fi

  sbcf_info "正在配置 UFW 防火墙（不重置已有规则，放行：${rules[*]}）..."
  for rule in "${rules[@]}"; do
    if ! ufw allow "$rule" >/dev/null 2>&1; then
      sbcf_warn "ufw allow $rule 执行失败（可能受限容器内核不支持 netfilter），已跳过 UFW 启用。"
      return 0
    fi
  done

  ufw default deny incoming >/dev/null 2>&1 || true
  ufw default allow outgoing >/dev/null 2>&1 || true
  if ! ufw --force enable >/dev/null 2>&1; then
    sbcf_warn "ufw --force enable 失败（常见于 OpenVZ/受限 LXC 容器内核不支持 netfilter），已跳过 UFW 启用。"
    return 0
  fi

  sbcf_ok "UFW 防火墙已启用（已放行：${rules[*]}；云厂商安全组仍需放行对应端口）"
  SBCF_OPT_SUMMARY+="ufw "
}

sbcf_port_is_listening() {
  local port="$1" proto="$2" flag
  [[ -n "$port" ]] || return 1
  command -v ss >/dev/null 2>&1 || return 2
  [[ "$proto" == "UDP" ]] && flag="-Hlun" || flag="-Hltn"
  ss "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p "$" { found=1; exit } END { exit !found }'
}

sbcf_clean_hy2_link() {
  # Remove empty '&pinSHA256=' left by upstream sb.sh when using a public domain cert
  printf '%s' "$1" | sed 's/&pinSHA256=#/#/; s/&pinSHA256=&/\&/'
}

sbcf_cert_expiry_info() {
  if [[ -s "$SBCF_CERT_DIR/cert.crt" ]] && command -v openssl >/dev/null 2>&1; then
    openssl x509 -enddate -noout -in "$SBCF_CERT_DIR/cert.crt" 2>/dev/null | sed 's/^notAfter=//' || true
  fi
}

sbcf_format_port_status() {
  local port="$1" proto="$2" rc=0
  [[ -n "$port" ]] || { printf '未配置'; return 0; }
  sbcf_port_is_listening "$port" "$proto" || rc=$?
  case "$rc" in
    0) printf '%s/%s (监听中)' "$port" "$proto" ;;
    2) printf '%s/%s (未检测)' "$port" "$proto" ;;
    *) printf '%s/%s (未监听!)' "$port" "$proto" ;;
  esac
}

sbcf_verify_and_print_summary() {
  [[ -f "$SBCF_SB_DIR/sb.json" ]] || sbcf_die "未找到 $SBCF_SB_DIR/sb.json，部署未完成。"

  local status_text="未知" cert_expiry=""
  if sbcf_service_is_active; then
    status_text="运行中 (active)"
  else
    status_text="未运行（请执行 sb -> 10 查看日志）"
    sbcf_warn "sing-box 服务当前未处于运行状态，请执行 sb -> 10 检查日志。"
  fi
  cert_expiry="$(sbcf_cert_expiry_info)"

  local vl_port vm_port hy2_port tu5_port an_port
  vl_port="$(sbcf_sb_json_query '.inbounds[0].listen_port')"
  vm_port="$(sbcf_sb_json_query '.inbounds[1].listen_port')"
  hy2_port="$(sbcf_sb_json_query '.inbounds[2].listen_port')"
  tu5_port="$(sbcf_sb_json_query '.inbounds[3].listen_port')"
  an_port="$(sbcf_sb_json_query '.inbounds[4].listen_port')"

  local vl_link="" vm_link="" hy2_link="" tu5_link="" an_link="" argo_link="" argo_status="未启用"
  [[ -s "$SBCF_SB_DIR/vl_reality.txt" ]] && vl_link="$(cat "$SBCF_SB_DIR/vl_reality.txt")"
  if [[ -s "$SBCF_SB_DIR/vm_ws_tls.txt" ]]; then
    vm_link="$(cat "$SBCF_SB_DIR/vm_ws_tls.txt")"
  elif [[ -s "$SBCF_SB_DIR/vm_ws.txt" ]]; then
    vm_link="$(cat "$SBCF_SB_DIR/vm_ws.txt")"
  fi
  [[ -s "$SBCF_SB_DIR/hy2.txt" ]] && hy2_link="$(sbcf_clean_hy2_link "$(cat "$SBCF_SB_DIR/hy2.txt")")"
  [[ -s "$SBCF_SB_DIR/tuic5.txt" ]] && tu5_link="$(cat "$SBCF_SB_DIR/tuic5.txt")"
  [[ -s "$SBCF_SB_DIR/an.txt" ]] && an_link="$(cat "$SBCF_SB_DIR/an.txt")"
  if [[ -n "$SBCF_ARGO_LINK" ]]; then
    argo_link="$SBCF_ARGO_LINK"
  elif [[ -s "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt" ]]; then
    argo_link="$(cat "$SBCF_SB_DIR/vm_ws_argo_sbcf.txt")"
  fi
  if [[ -n "$argo_link" ]]; then
    if sbcf_argo_service_is_active; then
      argo_status="运行中 (active)"
    else
      argo_status="已配置（请检查 systemctl status argo）"
    fi
  fi

  # Domain sanity check on generated domain-based links
  local domain_warnings=()
  if [[ -n "$hy2_link" && "$hy2_link" != *"@${SBCF_DOMAIN}:"* ]]; then
    domain_warnings+=("Hysteria2 链接未使用预期域名 $SBCF_DOMAIN")
  fi
  if [[ -n "$tu5_link" && "$tu5_link" != *"@${SBCF_DOMAIN}:"* ]]; then
    domain_warnings+=("Tuic5 链接未使用预期域名 $SBCF_DOMAIN")
  fi
  if [[ -n "$an_link" && "$an_link" != *"@${SBCF_DOMAIN}:"* ]]; then
    domain_warnings+=("Anytls 链接未使用预期域名 $SBCF_DOMAIN")
  fi

  local combined_links="" item node_count="五"
  [[ -n "$argo_link" ]] && node_count="六"
  for item in "$vl_link" "$vm_link" "$hy2_link" "$tu5_link" "$an_link" "$argo_link"; do
    [[ -n "$item" ]] || continue
    combined_links+="${item}"$'\n'
  done

  printf '\n'
  printf '======================================================================\n'
  printf '  部署完成！%s协议节点汇总 (sb-cf.sh v%s)\n' "$node_count" "$SBCF_VERSION"
  printf '======================================================================\n'
  printf '  主域名     : %s (%s -> %s，灰云直连)\n' "$SBCF_DOMAIN" "$SBCF_DNS_TYPE" "$SBCF_TARGET_IP"
  if [[ -n "$SBCF_ARGO_ACTIVE_DOMAIN" ]]; then
    printf '  Argo 域名  : %s (独立 CNAME 小黄云 -> %s)\n' "$SBCF_ARGO_ACTIVE_DOMAIN" "$argo_status"
  fi
  printf '  证书路径   : %s/cert.crt%s\n' "$SBCF_CERT_DIR" "${cert_expiry:+ (到期: $cert_expiry)}"
  printf '  服务状态   : %s\n' "$status_text"
  printf '  系统优化   : %s\n' "${SBCF_OPT_SUMMARY:-未启用 (--no-optimize)}"
  printf '  管理命令   : sb（后续可继续使用甬哥原版菜单管理）\n'
  printf '  执行日志   : %s\n' "$SBCF_LOG_FILE"
  printf '======================================================================\n'
  printf '  云防火墙/安全组需放行端口（Argo 隧道为出站连接，无需额外放行端口）：\n'
  printf '    - Vless-reality : %s\n' "$(sbcf_format_port_status "$vl_port" TCP)"
  printf '    - Vmess-ws%s   : %s\n' "$([[ "$SBCF_VMESS_TLS" == "true" ]] && printf -- '-tls' || printf '    ')" "$(sbcf_format_port_status "$vm_port" TCP)"
  printf '    - Hysteria2     : %s\n' "$(sbcf_format_port_status "$hy2_port" UDP)"
  printf '    - Tuic5         : %s\n' "$(sbcf_format_port_status "$tu5_port" UDP)"
  printf '    - Anytls        : %s\n' "$(sbcf_format_port_status "$an_port" TCP)"
  printf '======================================================================\n\n'

  if [[ "${#domain_warnings[@]}" -gt 0 ]]; then
    for item in "${domain_warnings[@]}"; do
      sbcf_warn "体检异常：$item"
    done
    printf '\n'
  fi

  printf '[1] Vless-reality (IP):\n%s\n\n' "${vl_link:-（未生成）}"
  if [[ "$SBCF_VMESS_TLS" == "true" ]]; then
    printf '[2] Vmess-ws-tls (主域名直连):\n%s\n\n' "${vm_link:-（未生成）}"
  else
    printf '[2] Vmess-ws (未开 TLS):\n%s\n\n' "${vm_link:-（未生成）}"
  fi
  printf '[3] Hysteria2 (主域名直连):\n%s\n\n' "${hy2_link:-（未生成）}"
  printf '[4] Tuic5 (主域名直连):\n%s\n\n' "${tu5_link:-（未生成）}"
  printf '[5] Anytls (主域名直连):\n%s\n\n' "${an_link:-（未生成）}"
  if [[ -n "$argo_link" ]]; then
    printf '[6] Vmess-ws-argo (Cloudflare Argo 固定隧道, 443/TLS, 独立小黄云域名):\n%s\n\n' "$argo_link"
  fi

  if [[ -n "$combined_links" ]]; then
    printf -- '---------------------- 全部聚合链接（可直接整段复制）----------------------\n'
    printf '%s' "$combined_links"
    printf -- '----------------------------------------------------------------------\n'
  fi

  printf '客户端配置文件路径：\n'
  printf '  - 聚合链接  : %s/jhdy.txt\n' "$SBCF_SB_DIR"
  printf '  - Mihomo    : %s/clmi.yaml\n' "$SBCF_SB_DIR"
  printf '  - Sing-box  : %s/sbox.json\n' "$SBCF_SB_DIR"
}

sbcf_main() {
  sbcf_parse_args "$@"
  sbcf_require_root
  sbcf_prompt_missing_inputs
  sbcf_validate_inputs
  sbcf_install_dependencies
  sbcf_cf_verify_token
  sbcf_detect_public_ips
  sbcf_run_vps_optimizations
  sbcf_cf_ensure_dns
  sbcf_issue_cert
  sbcf_deploy_or_update_sb
  sbcf_setup_argo
  sbcf_setup_ufw
  sbcf_verify_and_print_summary
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" || -z "${BASH_SOURCE[0]:-}" ]]; then
  sbcf_main "$@"
fi
