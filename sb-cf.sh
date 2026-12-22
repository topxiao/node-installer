#!/usr/bin/env bash
set -euo pipefail

# sb-cf.sh — 原生 Sing-box 五/六协议 + Cloudflare DNS/ACME/Argo + VPS 优化一键部署脚本
# 零第三方个人脚本依赖，仅对接官方权威源（Cloudflare API / acme.sh / SagerNet/sing-box / cloudflare/cloudflared）：
#   1. 前置校验 Cloudflare Token，检测 VPS 公网 IP 并自动创建/更新主域名解析（灰云直连）
#   2. 默认执行原生 VPS 优化（BBR+FQ+QUIC/TCP 缓冲区、小内存 1G Swap、日志上限 100M、上海时区、双栈 IPv4 优先；可用 --no-optimize 关闭）
#   3. 通过 acme.sh + Cloudflare DNS-01 申请 Let's Encrypt EC-384 证书并配置 cron 自动续期重载 sing-box
#   4. 原生下载官方 SagerNet/sing-box 二进制（支持 SHA-256 摘要校验），使用 jq 生成并校验五协议配置（VLESS-Reality / VMess-WS / Hysteria2 / TUIC-v5 / AnyTLS）
#   5. 自动通过 Cloudflare Tunnel API 创建固定 Argo 隧道 + 独立小黄云子域名 CNAME，生成第 6 个 Vmess-ws-argo 节点（与 Vmess-ws-tls 完美共存）
#   6. 原生生成全部协议分享链接、聚合订阅（links.txt）、Mihomo 配置（mihomo.yaml）与 Sing-box 客户端配置（sing-box-client.json），支持 --status / --refresh / --rotate-uuid / --uninstall

SBCF_VERSION="2.0.0"
SBCF_SINGBOX_API_URL="${SBCF_SINGBOX_API_URL:-https://api.github.com/repos/SagerNet/sing-box/releases/latest}"
SBCF_SINGBOX_RELEASE_BASE="${SBCF_SINGBOX_RELEASE_BASE:-https://github.com/SagerNet/sing-box/releases}"
SBCF_SINGBOX_FALLBACK_VERSION="${SBCF_SINGBOX_FALLBACK_VERSION:-1.14.10}"
SBCF_ACME_INSTALL_URL="${SBCF_ACME_INSTALL_URL:-https://get.acme.sh}"
SBCF_CF_API_BASE="${SBCF_CF_API_BASE:-https://api.cloudflare.com/client/v4}"
SBCF_CLOUDFLARED_BASE_URL="${SBCF_CLOUDFLARED_BASE_URL:-https://github.com/cloudflare/cloudflared/releases/latest/download}"

SBCF_SB_DIR="${SBCF_SB_DIR:-/etc/sb-cf}"
SBCF_CERT_DIR="${SBCF_CERT_DIR:-$SBCF_SB_DIR/cert}"
SBCF_ACME_HOME="${SBCF_ACME_HOME:-/root/.acme.sh}"
SBCF_SINGBOX_BIN="${SBCF_SINGBOX_BIN:-$SBCF_SB_DIR/sing-box}"
SBCF_CLOUDFLARED_BIN="${SBCF_CLOUDFLARED_BIN:-$SBCF_SB_DIR/cloudflared}"
SBCF_MANAGER_BIN="${SBCF_MANAGER_BIN:-/usr/local/bin/sb-cf}"
SBCF_ARGO_ENV_FILE="${SBCF_ARGO_ENV_FILE:-$SBCF_SB_DIR/argo.env}"
SBCF_STATE_FILE="${SBCF_STATE_FILE:-$SBCF_SB_DIR/state.json}"
SBCF_SINGBOX_SERVICE_FILE="${SBCF_SINGBOX_SERVICE_FILE:-/etc/systemd/system/sing-box.service}"
SBCF_SINGBOX_OPENRC_FILE="${SBCF_SINGBOX_OPENRC_FILE:-/etc/init.d/sing-box}"
SBCF_ARGO_SERVICE_FILE="${SBCF_ARGO_SERVICE_FILE:-/etc/systemd/system/argo.service}"
SBCF_ARGO_OPENRC_FILE="${SBCF_ARGO_OPENRC_FILE:-/etc/init.d/argo}"
SBCF_SYSCTL_FILE="${SBCF_SYSCTL_FILE:-/etc/sysctl.d/99-sbcf-optimize.conf}"
SBCF_JOURNALD_CONF="${SBCF_JOURNALD_CONF:-/etc/systemd/journald.conf.d/99-sbcf.conf}"
SBCF_GAI_CONF="${SBCF_GAI_CONF:-/etc/gai.conf}"
SBCF_SWAP_FILE="${SBCF_SWAP_FILE:-/swapfile}"
SBCF_FSTAB_FILE="${SBCF_FSTAB_FILE:-/etc/fstab}"
SBCF_SSH_DIR="${SBCF_SSH_DIR:-/root/.ssh}"
SBCF_SSHD_CONFIG="${SBCF_SSHD_CONFIG:-/etc/ssh/sshd_config}"
SBCF_SSHD_CONFIG_DIR="${SBCF_SSHD_CONFIG_DIR:-/etc/ssh/sshd_config.d}"
SBCF_SSHD_HARDENING_CONF="${SBCF_SSHD_HARDENING_CONF:-$SBCF_SSHD_CONFIG_DIR/00-hardening.conf}"
SBCF_FAIL2BAN_JAIL_FILE="${SBCF_FAIL2BAN_JAIL_FILE:-/etc/fail2ban/jail.d/99-sbcf-sshd.local}"
SBCF_LOG_FILE="${SBCF_LOG_FILE:-/var/log/sb-cf.log}"

# Runtime configuration (CLI flags > env vars > interactive prompt)
SBCF_ACTION="deploy"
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
SBCF_VMESS_PORT="${SBCF_VMESS_PORT:-}"
SBCF_HY2_PORT="${SBCF_HY2_PORT:-}"
SBCF_TUIC_PORT="${SBCF_TUIC_PORT:-}"
SBCF_ANYTLS_PORT="${SBCF_ANYTLS_PORT:-}"
SBCF_SINGBOX_VERSION="${SBCF_SINGBOX_VERSION:-}"
SBCF_UPDATE_SINGBOX="${SBCF_UPDATE_SINGBOX:-false}"
SBCF_ROTATE_UUID="${SBCF_ROTATE_UUID:-false}"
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
sb-cf.sh — 原生 Sing-box 五/六协议 + Cloudflare DNS/ACME/Argo + VPS 优化一键脚本

用法：
  bash sb-cf.sh [选项]
  bash sb-cf.sh --status | --refresh | --rotate-uuid | --uninstall

必填部署参数（命令行参数 / 环境变量 / 交互输入 三选一）：
  --cf-account-id ID       Cloudflare Account ID（环境变量：CF_ACCOUNT_ID / CF_Account_ID）
  --cf-token TOKEN         Cloudflare DNS API Token（环境变量：CF_API_TOKEN / CF_Token）
                           基础权限：Zone:Zone:Read + Zone:DNS:Edit
                           如需自动创建第 6 个固定 Argo 节点，另勾选 Account:Cloudflare Tunnel:Edit
  --domain DOMAIN          托管在 Cloudflare 的具体域名，例如 node1.example.com
                           （环境变量：DOMAIN / SBCF_DOMAIN；未解析会自动创建灰云 A/AAAA 记录）

协议与端口选项：
  --argo                   强制启用固定 Argo 隧道生成第 6 个节点（默认 auto：Token 有权限则自动启用，无权限则跳过）
  --no-argo                禁用第 6 个 Argo 节点（如先前已启用将自动停用本地 argo 服务并清理链接）
  --argo-domain DOMAIN     自定义 Argo 专用域名（环境变量：ARGO_DOMAIN；默认自动取同级子域名如 argo-node1.example.com，
                           单独走小黄云 CNAME，绝不影响主域名的 Hy2/Tuic5/Anytls 灰云直连）
  --argo-cdn-host HOST     Argo 节点客户端连接的 CF 优选地址（默认 cloudflare-ech.com）
  --email EMAIL            acme.sh 注册邮箱（默认自动生成）
  --ip-version auto|4|6    解析与节点 IP 偏好（默认 auto：优先 IPv4，无 IPv4 则用 IPv6）
  --reality-port PORT      固定 Vless-reality TCP 端口（如 443；默认保留现有或随机生成）
  --vmess-port PORT        固定 Vmess-ws TCP 端口（默认优选 8443/2053 等 CF 端口）
  --hy2-port PORT          固定 Hysteria2 UDP 端口（如 443；可与 Reality TCP 443 共存）
  --tuic-port PORT         固定 Tuic5 UDP 端口（默认保留现有或随机生成）
  --anytls-port PORT       固定 Anytls TCP 端口（默认保留现有或随机生成）
  --reality-sni HOST       自定义 Vless-reality 伪装域名（默认 apple.com）
  --vmess-no-tls           保持 Vmess-ws 关闭 TLS（默认开启 TLS 并使用域名证书）
  --singbox-version VER    指定官方 Sing-box 内核版本（如 1.14.10；默认自动获取最新正式版）
  --update-singbox         若已安装 Sing-box 内核，强制检查并升级至最新正式版

系统优化与安全加固选项：
  --no-optimize            跳过默认 VPS 系统优化（默认开启：BBR+FQ+QUIC/TCP 缓冲区、小内存 1G Swap、
                           journald 日志上限 100M、上海时区、双栈 IPv4 优先）
  --timezone TZ            自定义系统时区（默认 Asia/Shanghai，仅开启优化时生效）
  --fail2ban               额外启用 fail2ban 防护当前 SSH 端口暴力破解
  --ssh-pubkey KEY         写入 /root/.ssh/authorized_keys 并启用仅 SSH 密钥登录（环境变量：SBCF_SSH_PUBKEY / SSH_PUBKEY）
  --ssh-keep-password      配合 --ssh-pubkey 使用，仅写入公钥但不禁用密码登录
  --ufw                    启用 UFW 防火墙并自动放行当前 SSH 端口与所有节点端口（仅 Debian/Ubuntu，不重置已有规则，自动联动 --keep-firewall）
  --ufw-allow SPEC         配合 --ufw 额外放行端口（如 8080/tcp 或 2096，逗号分隔或重复传入）
  --keep-firewall          不自动在活跃防火墙（ufw/firewalld）中放行节点端口
  --skip-dns               跳过 Cloudflare DNS 解析创建/更新，仅申请证书并部署
  --force-cert             即使本地已有同域名证书也强制重新签发

本地运维管理选项（无需再次输入 Cloudflare Token）：
  --status, status         只读查看服务运行状态、端口监听体检及全部节点链接
  --refresh, refresh       重新检测本机公网 IP、重生成全部分享链接与客户端配置
  --rotate-uuid            重置全协议 UUID / Reality 密钥对 / WS 路径并刷新全部链接
  --uninstall, uninstall   停止并卸载 sing-box 与 argo 服务及 /etc/sb-cf 配置目录
  -h, --help               显示本帮助信息

示例 1（环境变量一键执行，推荐，Token 不落入命令参数）：
  CF_ACCOUNT_ID="你的AccountID" \
  CF_API_TOKEN="你的APIToken" \
  DOMAIN="node1.example.com" \
  bash sb-cf.sh

示例 2（日常查看状态与节点链接）：
  sb-cf --status
EOF
}

sbcf_parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      status|--status)
        SBCF_ACTION="status"
        shift
        ;;
      refresh|--refresh)
        SBCF_ACTION="refresh"
        shift
        ;;
      uninstall|--uninstall)
        SBCF_ACTION="uninstall"
        shift
        ;;
      --rotate-uuid)
        SBCF_ROTATE_UUID="true"
        shift
        ;;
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
      --vmess-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --vmess-port 缺少值"
        SBCF_VMESS_PORT="$2"
        shift 2
        ;;
      --hy2-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --hy2-port 缺少值"
        SBCF_HY2_PORT="$2"
        shift 2
        ;;
      --tuic-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --tuic-port 缺少值"
        SBCF_TUIC_PORT="$2"
        shift 2
        ;;
      --anytls-port)
        [[ $# -ge 2 ]] || sbcf_die "参数 --anytls-port 缺少值"
        SBCF_ANYTLS_PORT="$2"
        shift 2
        ;;
      --singbox-version)
        [[ $# -ge 2 ]] || sbcf_die "参数 --singbox-version 缺少值"
        SBCF_SINGBOX_VERSION="$2"
        shift 2
        ;;
      --update-singbox)
        SBCF_UPDATE_SINGBOX="true"
        shift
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
  d="$(sbcf_trim "${1:-}" | tr '[:upper:]' '[:lower:]')"
  d="${d#http://}"
  d="${d#https://}"
  d="${d%%/*}"
  d="${d%.}"
  printf '%s' "$d"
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

sbcf_validate_port_options() {
  local flag val
  for pair in \
    "--reality-port:$SBCF_REALITY_PORT" \
    "--vmess-port:$SBCF_VMESS_PORT" \
    "--hy2-port:$SBCF_HY2_PORT" \
    "--tuic-port:$SBCF_TUIC_PORT" \
    "--anytls-port:$SBCF_ANYTLS_PORT"; do
    flag="${pair%%:*}"
    val="${pair#*:}"
    if [[ -n "$val" ]] && ! sbcf_is_port "$val"; then
      sbcf_die "${flag} 必须是 1–65535 之间的有效端口号：$val"
    fi
  done

  # Same-transport fixed port collision checks (Reality/VMess/AnyTLS share TCP; Hy2/TUIC share UDP)
  if [[ -n "$SBCF_REALITY_PORT" && -n "$SBCF_VMESS_PORT" && "$SBCF_REALITY_PORT" == "$SBCF_VMESS_PORT" ]]; then
    sbcf_die "--reality-port 与 --vmess-port 同为 TCP 协议，不能共用同一端口：$SBCF_REALITY_PORT"
  fi
  if [[ -n "$SBCF_REALITY_PORT" && -n "$SBCF_ANYTLS_PORT" && "$SBCF_REALITY_PORT" == "$SBCF_ANYTLS_PORT" ]]; then
    sbcf_die "--reality-port 与 --anytls-port 同为 TCP 协议，不能共用同一端口：$SBCF_REALITY_PORT"
  fi
  if [[ -n "$SBCF_VMESS_PORT" && -n "$SBCF_ANYTLS_PORT" && "$SBCF_VMESS_PORT" == "$SBCF_ANYTLS_PORT" ]]; then
    sbcf_die "--vmess-port 与 --anytls-port 同为 TCP 协议，不能共用同一端口：$SBCF_VMESS_PORT"
  fi
  if [[ -n "$SBCF_HY2_PORT" && -n "$SBCF_TUIC_PORT" && "$SBCF_HY2_PORT" == "$SBCF_TUIC_PORT" ]]; then
    sbcf_die "--hy2-port 与 --tuic-port 同为 UDP 协议，不能共用同一端口：$SBCF_HY2_PORT"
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
  SBCF_VMESS_PORT="$(sbcf_trim "$SBCF_VMESS_PORT")"
  SBCF_HY2_PORT="$(sbcf_trim "$SBCF_HY2_PORT")"
  SBCF_TUIC_PORT="$(sbcf_trim "$SBCF_TUIC_PORT")"
  SBCF_ANYTLS_PORT="$(sbcf_trim "$SBCF_ANYTLS_PORT")"
  SBCF_SINGBOX_VERSION="$(sbcf_trim "${SBCF_SINGBOX_VERSION#v}")"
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

  sbcf_validate_port_options

  if [[ -n "$SBCF_SINGBOX_VERSION" && ! "$SBCF_SINGBOX_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$ ]]; then
    sbcf_die "--singbox-version 版本号格式无效：$SBCF_SINGBOX_VERSION（示例：1.14.10）"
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

sbcf_has_tty() {
  { true < /dev/tty; } 2>/dev/null
}

sbcf_prompt_missing_inputs() {
  if [[ -n "$CF_ACCOUNT_ID" && -n "$CF_API_TOKEN" && -n "$SBCF_DOMAIN" ]]; then
    return 0
  fi

  if ! sbcf_has_tty; then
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

sbcf_preflight_ufw() {
  [[ "$SBCF_UFW" == "true" ]] || return 0
  if ! command -v ufw >/dev/null 2>&1 && ! command -v apt-get >/dev/null 2>&1; then
    sbcf_die "当前系统未安装 ufw 且非 Debian/Ubuntu（无 apt-get），不支持 --ufw；请移除 --ufw 或自行配置防火墙后改用 --keep-firewall。"
  fi
}

sbcf_install_dependencies() {
  export DEBIAN_FRONTEND=noninteractive
  local missing=() cmd
  for cmd in curl jq openssl socat tar; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ! command -v ss >/dev/null 2>&1; then
    missing+=("iproute2")
  fi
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
    apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends ca-certificates curl jq openssl socat tar cron iproute2 </dev/null
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y ca-certificates curl jq openssl socat tar cronie iproute </dev/null
  elif command -v yum >/dev/null 2>&1; then
    yum install -y ca-certificates curl jq openssl socat tar cronie iproute </dev/null
  elif command -v apk >/dev/null 2>&1; then
    apk update </dev/null
    apk add --no-cache bash ca-certificates curl jq openssl socat tar dcron iproute2 </dev/null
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

sbcf_format_host_for_uri() {
  local host="$1"
  if [[ "$host" == *:* && "$host" != \[*\] ]]; then
    printf '[%s]' "$host"
  else
    printf '%s' "$host"
  fi
}

sbcf_strip_uri_brackets() {
  local host="$1"
  host="${host#\[}"
  host="${host%\]}"
  printf '%s' "$host"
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

  local other_type="AAAA" other_resp other_proxied_ips other_ips
  [[ "$SBCF_DNS_TYPE" == "AAAA" ]] && other_type="A"
  if other_resp="$(sbcf_cf_api GET "/zones/${zone_id}/dns_records?type=${other_type}&name=${encoded_domain}" 2>/dev/null)" &&
     [[ "$(jq -r '.success // false' <<<"$other_resp" 2>/dev/null || printf 'false')" == "true" ]]; then
    other_proxied_ips="$(jq -r '[.result[]? | select(.proxied == true) | .content] | join(", ")' <<<"$other_resp")"
    other_ips="$(jq -r '[.result[]? | select(.proxied != true) | .content] | join(", ")' <<<"$other_resp")"
    if [[ -n "$other_proxied_ips" ]]; then
      sbcf_warn "检测到主域名 $SBCF_DOMAIN 同时存在已开启小黄云的 $other_type 记录（$other_proxied_ips）；Cloudflare 会对同名域名启用代理并导致 Hy2/Tuic5/Anytls 直连异常，建议将其改为灰云或删除。"
    elif [[ -n "$other_ips" ]]; then
      sbcf_info "提示：主域名 $SBCF_DOMAIN 还存在灰云 $other_type 记录（$other_ips），请确认其仍指向当前 VPS。"
    fi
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

sbcf_fail2ban_needs_systemd_backend() {
  [[ ! -f "${SBCF_AUTH_LOG_FILE:-/var/log/auth.log}" && ! -f "${SBCF_SECURE_LOG_FILE:-/var/log/secure}" ]] &&
    command -v systemctl >/dev/null 2>&1
}

sbcf_setup_fail2ban() {
  [[ "$SBCF_FAIL2BAN" == "true" ]] || return 0
  sbcf_info "正在配置 fail2ban（仅防护 SSH，不修改现有 SSH 端口）..."
  export DEBIAN_FRONTEND=noninteractive
  if ! command -v fail2ban-client >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
      if ! apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends fail2ban python3-systemd </dev/null 2>/dev/null; then
        apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends fail2ban </dev/null
      fi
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
  elif command -v apt-get >/dev/null 2>&1 && sbcf_fail2ban_needs_systemd_backend; then
    dpkg -s python3-systemd >/dev/null 2>&1 ||
      apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends python3-systemd </dev/null 2>/dev/null || true
  fi

  local ssh_ports="" p backend_line=""
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    ssh_ports="${ssh_ports:+${ssh_ports},}${p}"
  done < <(sbcf_detect_ssh_ports)
  [[ -n "$ssh_ports" ]] || ssh_ports="ssh"

  if sbcf_fail2ban_needs_systemd_backend; then
    backend_line="backend = systemd"
  fi

  mkdir -p "$(dirname "$SBCF_FAIL2BAN_JAIL_FILE")"
  cat > "$SBCF_FAIL2BAN_JAIL_FILE" <<EOF
# Managed by sb-cf.sh
[sshd]
enabled = true
port = ${ssh_ports}
${backend_line:+${backend_line}
}maxretry = 5
findtime = 10m
bantime = 1h
EOF

  local f2b_active="false"
  if command -v apk >/dev/null 2>&1; then
    rc-update add fail2ban default >/dev/null 2>&1 || true
    rc-service fail2ban restart >/dev/null 2>&1 || true
    rc-service fail2ban status 2>/dev/null | grep -qw started && f2b_active="true"
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl enable --now fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true
    systemctl is-active --quiet fail2ban 2>/dev/null && f2b_active="true"
  fi

  if [[ "$f2b_active" == "true" ]]; then
    sbcf_ok "fail2ban SSH 防护已启用（防护端口：${ssh_ports}${backend_line:+，backend=systemd}）"
    SBCF_OPT_SUMMARY+="fail2ban "
  else
    sbcf_warn "fail2ban 配置已写入 $SBCF_FAIL2BAN_JAIL_FILE，但服务未能正常启动，请执行 systemctl status fail2ban 检查。"
  fi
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

  _sbcf_rollback_sshd_hardening() {
    if [[ "$had_existing" == "true" ]]; then
      mv -f "$backup_file" "$SBCF_SSHD_HARDENING_CONF"
    else
      rm -f "$SBCF_SSHD_HARDENING_CONF"
    fi
  }

  sbcf_write_sshd_hardening_conf "$SBCF_SSHD_HARDENING_CONF" "KbdInteractiveAuthentication"
  if ! sshd -t >/dev/null 2>&1; then
    sbcf_write_sshd_hardening_conf "$SBCF_SSHD_HARDENING_CONF" "ChallengeResponseAuthentication"
    if ! sshd -t >/dev/null 2>&1; then
      _sbcf_rollback_sshd_hardening
      sbcf_die "sshd -t 校验失败，已自动回滚 $SBCF_SSHD_HARDENING_CONF（公钥已保留在 $authorized_keys）。"
    fi
  fi

  local effective="" pubkey_eff="" prl_eff="" pwd_eff=""
  effective="$(sshd -T 2>/dev/null || true)"
  if [[ -n "$effective" ]]; then
    pubkey_eff="$(awk '$1 == "pubkeyauthentication" { print tolower($2); exit }' <<<"$effective")"
    if [[ -n "$pubkey_eff" && "$pubkey_eff" != "yes" ]]; then
      _sbcf_rollback_sshd_hardening
      sbcf_die "sshd -T 显示 PubkeyAuthentication=${pubkey_eff}（被主配置前置指令覆盖），为防 SSH 锁死已自动回滚 $SBCF_SSHD_HARDENING_CONF。"
    fi

    prl_eff="$(awk '$1 == "permitrootlogin" { print tolower($2); exit }' <<<"$effective")"
    if [[ -n "$prl_eff" && "$prl_eff" != "yes" && "$prl_eff" != "prohibit-password" && "$prl_eff" != "without-password" ]]; then
      _sbcf_rollback_sshd_hardening
      sbcf_die "sshd -T 显示 PermitRootLogin=${prl_eff}（root 公钥登录被主配置禁止），为防 SSH 锁死已自动回滚 $SBCF_SSHD_HARDENING_CONF。"
    fi

    if grep -Eq '^allowusers[[:space:]]' <<<"$effective" &&
       ! awk '$1 == "allowusers" { for (i=2; i<=NF; i++) if ($i == "root" || $i ~ /^root@/ || $i == "*") found=1 } END { exit !found }' <<<"$effective"; then
      _sbcf_rollback_sshd_hardening
      sbcf_die "sshd -T 显示 AllowUsers 未包含 root，而公钥仅写入 $authorized_keys；为防 SSH 锁死已自动回滚 $SBCF_SSHD_HARDENING_CONF。"
    fi

    if awk '$1 == "denyusers" { for (i=2; i<=NF; i++) if ($i == "root" || $i ~ /^root@/ || $i == "*") found=1 } END { exit !found }' <<<"$effective"; then
      _sbcf_rollback_sshd_hardening
      sbcf_die "sshd -T 显示 DenyUsers 禁止了 root 登录；为防 SSH 锁死已自动回滚 $SBCF_SSHD_HARDENING_CONF。"
    fi

    pwd_eff="$(awk '$1 == "passwordauthentication" { print tolower($2); exit }' <<<"$effective")"
  fi

  if ! sbcf_reload_sshd; then
    sbcf_warn "未找到运行中的 ssh/sshd 服务；$SBCF_SSHD_HARDENING_CONF 已写入并通过校验，请手动重载 sshd。"
  fi

  if [[ -n "$pwd_eff" && "$pwd_eff" != "no" ]]; then
    sbcf_warn "SSH 公钥已写入 $authorized_keys，但 sshd -T 显示 PasswordAuthentication=${pwd_eff} 尚未关闭（可能主配置 $SBCF_SSHD_CONFIG 未在顶部 Include $SBCF_SSHD_CONFIG_DIR/*.conf），请检查。"
    SBCF_OPT_SUMMARY+="ssh-key "
  else
    sbcf_ok "SSH 仅密钥登录已启用（公钥：$authorized_keys，配置：$SBCF_SSHD_HARDENING_CONF）"
    SBCF_OPT_SUMMARY+="ssh-key-only "
  fi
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

sbcf_issue_cert() {
  local email="$SBCF_EMAIL" rand rc=0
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

  install -d -m 0700 "$SBCF_CERT_DIR"
  sbcf_info "正在将证书安装到 $SBCF_CERT_DIR 并配置续期自动重载 sing-box..."
  "$SBCF_ACME_HOME/acme.sh" --install-cert -d "$SBCF_DOMAIN" --ecc \
    --key-file "$SBCF_CERT_DIR/private.key" \
    --fullchain-file "$SBCF_CERT_DIR/cert.crt" \
    --reloadcmd "systemctl restart sing-box 2>/dev/null || rc-service sing-box restart 2>/dev/null || true"

  [[ -s "$SBCF_CERT_DIR/cert.crt" && -s "$SBCF_CERT_DIR/private.key" ]] ||
    sbcf_die "证书安装校验失败：$SBCF_CERT_DIR/cert.crt 或 private.key 为空。"
  chmod 0600 "$SBCF_CERT_DIR/private.key"
  chmod 0644 "$SBCF_CERT_DIR/cert.crt"

  printf '%s\n' "$SBCF_DOMAIN" > "$SBCF_CERT_DIR/domain.txt"
  sbcf_ensure_cron_running

  sbcf_ok "域名证书已就绪：$SBCF_CERT_DIR/cert.crt（域名：$SBCF_DOMAIN，已确认 cron 续期服务）"
}

# --- native Sing-box binary, config, service & client output engine ---
sbcf_singbox_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64\n' ;;
    aarch64|arm64) printf 'arm64\n' ;;
    armv7l|armv7) printf 'armv7\n' ;;
    *) sbcf_die "Sing-box 不支持当前 CPU 架构：$(uname -m)" ;;
  esac
}

sbcf_sha256_file() {
  local file="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$file" | awk '{ print tolower($1) }'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$file" | awk '{ print tolower($1) }'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$file" | awk '{ print tolower($NF) }'
  fi
}

sbcf_installed_singbox_version() {
  [[ -x "$SBCF_SINGBOX_BIN" ]] || return 1
  "$SBCF_SINGBOX_BIN" version 2>/dev/null | awk '/sing-box version/ { print $3; exit } /version/ { print $NF; exit }'
}

sbcf_resolve_singbox_release() {
  # Outputs: "<version>|<sha256_or_empty>"
  local arch="$1" ver="" digest="" api_json eff_url asset_name
  if [[ -n "$SBCF_SINGBOX_VERSION" ]]; then
    printf '%s|\n' "${SBCF_SINGBOX_VERSION#v}"
    return 0
  fi

  api_json="$(curl -fsSL --proto '=https' --tlsv1.2 --max-time 12 "$SBCF_SINGBOX_API_URL" 2>/dev/null || true)"
  if [[ -n "$api_json" ]]; then
    ver="$(jq -r '.tag_name // empty' <<<"$api_json" 2>/dev/null | sed 's/^v//' || true)"
    if [[ -n "$ver" ]]; then
      asset_name="sing-box-${ver}-linux-${arch}.tar.gz"
      digest="$(jq -r --arg n "$asset_name" '(.assets // [])[] | select(.name == $n) | (.digest // empty)' <<<"$api_json" 2>/dev/null | sed 's/^sha256://' | tr '[:upper:]' '[:lower:]' || true)"
      printf '%s|%s\n' "$ver" "$digest"
      return 0
    fi
  fi

  eff_url="$(curl -fsSLI --proto '=https' --tlsv1.2 --max-time 10 -o /dev/null -w '%{url_effective}' "${SBCF_SINGBOX_RELEASE_BASE}/latest" 2>/dev/null || true)"
  if [[ "$eff_url" =~ /tag/v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    printf '%s|\n' "${BASH_REMATCH[1]}"
    return 0
  fi

  sbcf_warn "无法从 GitHub API 获取最新 Sing-box 版本（可能触发匿名限流），回退使用稳定版本 v${SBCF_SINGBOX_FALLBACK_VERSION}。"
  printf '%s|\n' "$SBCF_SINGBOX_FALLBACK_VERSION"
}

sbcf_install_sing_box() {
  local cur_ver=""
  cur_ver="$(sbcf_installed_singbox_version || true)"
  if [[ -n "$cur_ver" && "$SBCF_UPDATE_SINGBOX" != "true" && -z "$SBCF_SINGBOX_VERSION" ]]; then
    sbcf_info "复用已安装的 Sing-box 内核：v${cur_ver}（$SBCF_SINGBOX_BIN；如需升级可加 --update-singbox）"
    return 0
  fi

  local arch rel_info ver expected_sha256 pkg_name url tarball extract_dir extracted_bin actual_sha256 tmp_dest
  arch="$(sbcf_singbox_arch)"
  rel_info="$(sbcf_resolve_singbox_release "$arch")"
  ver="${rel_info%%|*}"
  expected_sha256="${rel_info#*|}"

  [[ -n "$ver" ]] || sbcf_die "未能解析有效的 Sing-box 版本号。"
  if [[ -n "$cur_ver" && "$cur_ver" == "$ver" ]]; then
    sbcf_ok "Sing-box 内核已是目标版本：v${ver}"
    return 0
  fi

  sbcf_init_tmp
  pkg_name="sing-box-${ver}-linux-${arch}"
  url="${SBCF_SINGBOX_RELEASE_BASE}/download/v${ver}/${pkg_name}.tar.gz"
  tarball="$SBCF_TMP_DIR/${pkg_name}.tar.gz"
  extract_dir="$SBCF_TMP_DIR/singbox-extract"

  sbcf_info "正在下载官方 Sing-box 内核 v${ver} (${arch})：$url"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$url" -o "$tarball"

  if [[ -n "$expected_sha256" && "$expected_sha256" =~ ^[0-9a-f]{64}$ ]]; then
    actual_sha256="$(sbcf_sha256_file "$tarball")"
    if [[ -n "$actual_sha256" && "$actual_sha256" != "$expected_sha256" ]]; then
      sbcf_die "Sing-box 归档 SHA-256 校验失败（预期：$expected_sha256，实际：$actual_sha256）。"
    fi
    sbcf_ok "Sing-box 归档 SHA-256 校验通过"
  fi

  rm -rf -- "$extract_dir"
  mkdir -p "$extract_dir"
  tar -xzf "$tarball" -C "$extract_dir"
  extracted_bin="$extract_dir/$pkg_name/sing-box"
  [[ -f "$extracted_bin" ]] || sbcf_die "解压 Sing-box 失败：未找到 $pkg_name/sing-box。"
  chmod 0755 "$extracted_bin"

  install -d -m 0755 "$(dirname "$SBCF_SINGBOX_BIN")"
  tmp_dest="$(mktemp "$(dirname "$SBCF_SINGBOX_BIN")/.sing-box.XXXXXX")"
  install -m 0755 "$extracted_bin" "$tmp_dest"
  mv -f -- "$tmp_dest" "$SBCF_SINGBOX_BIN"
  sbcf_ok "Sing-box 内核已安装：v$(sbcf_installed_singbox_version || printf '%s' "$ver") -> $SBCF_SINGBOX_BIN"
}

sbcf_sb_json_clean() {
  [[ -f "$SBCF_SB_DIR/config.json" ]] || return 1
  sed 's#^[[:space:]]*//.*##' "$SBCF_SB_DIR/config.json"
}

sbcf_sb_json_query() {
  local filter="$1"
  sbcf_sb_json_clean | jq -r "(${filter}) | if . == null then empty else . end"
}

sbcf_sb_inbound_field() {
  local proto_type="$1" expr="$2"
  [[ -f "$SBCF_SB_DIR/config.json" ]] || return 0
  sbcf_sb_json_clean | jq -r --arg t "$proto_type" "([.inbounds[]? | select(.type == \$t) | ${expr}] | first) | if . == null then empty else . end" 2>/dev/null || true
}

sbcf_generate_uuid() {
  local u=""
  if [[ -x "$SBCF_SINGBOX_BIN" ]]; then
    u="$(sbcf_trim "$("$SBCF_SINGBOX_BIN" generate uuid 2>/dev/null || true)")"
  fi
  if [[ -z "$u" && -r /proc/sys/kernel/random/uuid ]]; then
    u="$(sbcf_trim "$(cat /proc/sys/kernel/random/uuid 2>/dev/null || true)")"
  fi
  if [[ -z "$u" ]]; then
    local hex
    hex="$(openssl rand -hex 16)"
    u="${hex:0:8}-${hex:8:4}-4${hex:13:3}-a${hex:17:3}-${hex:20:12}"
  fi
  printf '%s\n' "$u"
}

sbcf_generate_short_id() {
  local sid=""
  if [[ -x "$SBCF_SINGBOX_BIN" ]]; then
    sid="$(sbcf_trim "$("$SBCF_SINGBOX_BIN" generate rand --hex 4 2>/dev/null || true)")"
  fi
  if [[ ! "$sid" =~ ^[0-9a-fA-F]{8}$ ]]; then
    sid="$(openssl rand -hex 4)"
  fi
  printf '%s\n' "$sid" | tr '[:upper:]' '[:lower:]'
}

sbcf_generate_reality_keypair() {
  # Outputs: "<private_key>|<public_key>"
  [[ -x "$SBCF_SINGBOX_BIN" ]] || sbcf_die "未找到可执行文件 $SBCF_SINGBOX_BIN，无法生成 Reality 密钥对。"
  local out pvk pbk
  out="$("$SBCF_SINGBOX_BIN" generate reality-keypair 2>/dev/null)" ||
    sbcf_die "执行 sing-box generate reality-keypair 失败。"
  pvk="$(awk '/PrivateKey/ { gsub(/"/, "", $2); print $2; exit }' <<<"$out")"
  pbk="$(awk '/PublicKey/ { gsub(/"/, "", $2); print $2; exit }' <<<"$out")"
  [[ -n "$pvk" && -n "$pbk" ]] || sbcf_die "解析 Reality 密钥对失败。"
  printf '%s|%s\n' "$pvk" "$pbk"
}

sbcf_random_port() {
  local num=""
  if [[ -r /dev/urandom ]] && command -v od >/dev/null 2>&1; then
    num="$(od -An -tu2 -N2 /dev/urandom 2>/dev/null | tr -d '[:space:]' || true)"
  fi
  if [[ ! "$num" =~ ^[0-9]+$ ]]; then
    num="$RANDOM"
  fi
  printf '%d\n' $(( 20000 + (num % 35001) ))
}

sbcf_list_contains_word() {
  local list=" ${1:-} " word="$2"
  [[ "$list" == *" ${word} "* ]]
}

sbcf_port_is_listening() {
  local port="$1" proto="$2" flag
  [[ -n "$port" ]] || return 1
  command -v ss >/dev/null 2>&1 || return 2
  [[ "$proto" == "UDP" ]] && flag="-Hlun" || flag="-Hltn"
  ss "$flag" 2>/dev/null | awk -v p=":$port" '$4 ~ p "$" { found=1; exit } END { exit !found }'
}

sbcf_allocate_port() {
  local fixed_port="$1" cur_port="$2" proto="$3" used_ports="$4" owned_ports="$5" prefer_ports="${6:-}"
  local candidate attempt rc

  _sbcf_candidate_usable() {
    local p="$1"
    sbcf_is_port "$p" || return 1
    sbcf_list_contains_word "$used_ports" "$p" && return 1
    if sbcf_list_contains_word "$owned_ports" "$p"; then
      return 0
    fi
    rc=0
    sbcf_port_is_listening "$p" "$proto" || rc=$?
    [[ "$rc" -ne 0 ]]
  }

  if [[ -n "$fixed_port" ]]; then
    if ! _sbcf_candidate_usable "$fixed_port"; then
      sbcf_die "指定的固定端口 ${fixed_port}/${proto} 已被其他进程占用或与同协议端口冲突，请先释放或更换端口。"
    fi
    printf '%s\n' "$fixed_port"
    return 0
  fi

  if [[ -n "$cur_port" ]] && _sbcf_candidate_usable "$cur_port"; then
    printf '%s\n' "$cur_port"
    return 0
  fi

  if [[ -n "$prefer_ports" ]]; then
    for candidate in $prefer_ports; do
      if _sbcf_candidate_usable "$candidate"; then
        printf '%s\n' "$candidate"
        return 0
      fi
    done
  fi

  for attempt in $(seq 1 80); do
    candidate="$(sbcf_random_port)"
    if _sbcf_candidate_usable "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  sbcf_die "无法分配空闲的 ${proto} 端口，请检查系统端口占用。"
}

sbcf_render_server_config() {
  local out_file="$1" uuid="$2" reality_sni="$3" reality_pvk="$4" reality_sid="$5"
  local ws_path="$6" domain="$7" cert_file="$8" key_file="$9"
  local vmess_tls="${10}" vl_port="${11}" vm_port="${12}" hy2_port="${13}" tu5_port="${14}" an_port="${15}"

  jq -n \
    --arg uuid "$uuid" \
    --arg reality_sni "$reality_sni" \
    --arg reality_pvk "$reality_pvk" \
    --arg reality_sid "$reality_sid" \
    --arg ws_path "$ws_path" \
    --arg domain "$domain" \
    --arg cert_file "$cert_file" \
    --arg key_file "$key_file" \
    --argjson vmess_tls "$vmess_tls" \
    --argjson vl_port "$vl_port" \
    --argjson vm_port "$vm_port" \
    --argjson hy2_port "$hy2_port" \
    --argjson tu5_port "$tu5_port" \
    --argjson an_port "$an_port" \
    '{
      log: {
        disabled: false,
        level: "info",
        timestamp: true
      },
      inbounds: [
        {
          type: "vless",
          tag: "vless-in",
          listen: "::",
          listen_port: $vl_port,
          users: [
            {
              uuid: $uuid,
              flow: "xtls-rprx-vision"
            }
          ],
          tls: {
            enabled: true,
            server_name: $reality_sni,
            reality: {
              enabled: true,
              handshake: {
                server: $reality_sni,
                server_port: 443
              },
              private_key: $reality_pvk,
              short_id: [$reality_sid]
            }
          }
        },
        {
          type: "vmess",
          tag: "vmess-in",
          listen: "::",
          listen_port: $vm_port,
          users: [
            {
              uuid: $uuid,
              alterId: 0
            }
          ],
          transport: {
            type: "ws",
            path: $ws_path,
            max_early_data: 2048,
            early_data_header_name: "Sec-WebSocket-Protocol"
          },
          tls: (
            if $vmess_tls then
              {
                enabled: true,
                server_name: $domain,
                certificate_path: $cert_file,
                key_path: $key_file
              }
            else
              {
                enabled: false
              }
            end
          )
        },
        {
          type: "hysteria2",
          tag: "hysteria2-in",
          listen: "::",
          listen_port: $hy2_port,
          users: [
            {
              password: $uuid
            }
          ],
          ignore_client_bandwidth: false,
          tls: {
            enabled: true,
            server_name: $domain,
            alpn: ["h3"],
            certificate_path: $cert_file,
            key_path: $key_file
          }
        },
        {
          type: "tuic",
          tag: "tuic-in",
          listen: "::",
          listen_port: $tu5_port,
          users: [
            {
              uuid: $uuid,
              password: $uuid
            }
          ],
          congestion_control: "bbr",
          tls: {
            enabled: true,
            server_name: $domain,
            alpn: ["h3"],
            certificate_path: $cert_file,
            key_path: $key_file
          }
        },
        {
          type: "anytls",
          tag: "anytls-in",
          listen: "::",
          listen_port: $an_port,
          users: [
            {
              password: $uuid
            }
          ],
          padding_scheme: [],
          tls: {
            enabled: true,
            server_name: $domain,
            certificate_path: $cert_file,
            key_path: $key_file
          }
        }
      ],
      outbounds: [
        {
          type: "direct",
          tag: "direct"
        }
      ],
      route: {
        rules: [
          {
            action: "sniff"
          }
        ],
        final: "direct"
      }
    }' > "$out_file"
}

sbcf_preflight_singbox_service() {
  if [[ ! -f "$SBCF_SB_DIR/config.json" && -f "$SBCF_SINGBOX_SERVICE_FILE" ]]; then
    if ! grep -Fq "$SBCF_SB_DIR/config.json" "$SBCF_SINGBOX_SERVICE_FILE" 2>/dev/null; then
      sbcf_die "检测到已存在外部 $SBCF_SINGBOX_SERVICE_FILE 但缺少 $SBCF_SB_DIR/config.json（可能已安装其他版本 sing-box）；为避免覆盖现有服务，请先卸载冲突服务后重试。"
    fi
  fi
}

sbcf_install_singbox_service() {
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    install -d -m 0755 "$(dirname "$SBCF_SINGBOX_OPENRC_FILE")"
    cat > "$SBCF_SINGBOX_OPENRC_FILE" <<EOF
#!/sbin/openrc-run
description="Sing-box proxy service (managed by sb-cf.sh)"
command="${SBCF_SINGBOX_BIN}"
command_args="run -c ${SBCF_SB_DIR}/config.json"
command_background="yes"
pidfile="/run/sing-box.pid"

depend() {
  need net
}
EOF
    chmod 0755 "$SBCF_SINGBOX_OPENRC_FILE"
    rc-update add sing-box default >/dev/null 2>&1 || true
    rc-service sing-box restart >/dev/null 2>&1 || rc-service sing-box start >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    install -d -m 0755 "$(dirname "$SBCF_SINGBOX_SERVICE_FILE")"
    cat > "$SBCF_SINGBOX_SERVICE_FILE" <<EOF
[Unit]
Description=Sing-box proxy service (managed by sb-cf.sh)
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=root
WorkingDirectory=${SBCF_SB_DIR}
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
ExecStart=${SBCF_SINGBOX_BIN} run -c ${SBCF_SB_DIR}/config.json
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now sing-box.service >/dev/null 2>&1 || true
    systemctl restart sing-box.service >/dev/null 2>&1 || true
  else
    sbcf_warn "未检测到 systemd 或 OpenRC，已跳过 sing-box 系统服务注册。"
  fi
}

sbcf_restart_sing_box() {
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    rc-service sing-box restart >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl restart sing-box >/dev/null 2>&1 || true
  fi
}

sbcf_service_is_active() {
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    rc-service sing-box status 2>/dev/null | grep -qw started
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet sing-box 2>/dev/null
  else
    return 1
  fi
}

sbcf_open_active_firewall_ports() {
  [[ "$SBCF_KEEP_FIREWALL" == "true" || "$SBCF_UFW" == "true" ]] && return 0
  [[ -f "$SBCF_SB_DIR/config.json" ]] || return 0

  local vl_port vm_port hy2_port tu5_port an_port
  vl_port="$(sbcf_sb_inbound_field vless '.listen_port')"
  vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
  hy2_port="$(sbcf_sb_inbound_field hysteria2 '.listen_port')"
  tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"
  an_port="$(sbcf_sb_inbound_field anytls '.listen_port')"

  if command -v firewall-cmd >/dev/null 2>&1 && [[ "$(firewall-cmd --state 2>/dev/null || true)" == "running" ]]; then
    sbcf_info "检测到运行中的 firewalld，正在放行 Sing-box 节点端口（不关闭防火墙）..."
    local spec
    for spec in "${vl_port}/tcp" "${vm_port}/tcp" "${hy2_port}/udp" "${tu5_port}/udp" "${an_port}/tcp"; do
      sbcf_is_port "${spec%%/*}" && firewall-cmd --permanent --add-port="$spec" >/dev/null 2>&1 || true
    done
    firewall-cmd --reload >/dev/null 2>&1 || true
  elif command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -Eq '^Status:[[:space:]]+active'; then
    sbcf_info "检测到已启用的 UFW，正在放行 Sing-box 节点端口..."
    local spec
    for spec in "${vl_port}/tcp" "${vm_port}/tcp" "${hy2_port}/udp" "${tu5_port}/udp" "${an_port}/tcp"; do
      sbcf_is_port "${spec%%/*}" && ufw allow "$spec" >/dev/null 2>&1 || true
    done
  fi
}

sbcf_write_state() {
  install -d -m 0755 "$SBCF_SB_DIR"
  local tmp_state vmess_bool="true"
  [[ "$SBCF_VMESS_TLS" == "true" ]] || vmess_bool="false"
  tmp_state="$(mktemp "$SBCF_SB_DIR/.state.json.XXXXXX")"
  chmod 0600 "$tmp_state"
  jq -n \
    --arg version "$SBCF_VERSION" \
    --arg domain "$SBCF_DOMAIN" \
    --arg dns_type "$SBCF_DNS_TYPE" \
    --arg target_ip "$SBCF_TARGET_IP" \
    --arg ip_version "$SBCF_IP_VERSION" \
    --argjson vmess_tls "$vmess_bool" \
    --arg argo_mode "$SBCF_ARGO" \
    --arg argo_domain "$SBCF_ARGO_ACTIVE_DOMAIN" \
    --arg argo_cdn_host "$SBCF_ARGO_CDN_HOST" \
    '{
      version: $version,
      domain: $domain,
      dns_type: $dns_type,
      target_ip: $target_ip,
      ip_version: $ip_version,
      vmess_tls: $vmess_tls,
      argo_mode: $argo_mode,
      argo_domain: $argo_domain,
      argo_cdn_host: $argo_cdn_host
    }' > "$tmp_state"
  mv -f -- "$tmp_state" "$SBCF_STATE_FILE"
}

sbcf_load_state() {
  if [[ -f "$SBCF_STATE_FILE" ]]; then
    [[ -n "$SBCF_DOMAIN" ]] || SBCF_DOMAIN="$(jq -r '.domain // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    [[ -n "$SBCF_DNS_TYPE" ]] || SBCF_DNS_TYPE="$(jq -r '.dns_type // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    [[ -n "$SBCF_TARGET_IP" ]] || SBCF_TARGET_IP="$(jq -r '.target_ip // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    local st_vmess_tls st_argo_domain st_argo_cdn st_argo_mode
    st_vmess_tls="$(jq -r 'if .vmess_tls == false then "false" else "true" end' "$SBCF_STATE_FILE" 2>/dev/null || printf 'true')"
    SBCF_VMESS_TLS="$st_vmess_tls"
    st_argo_mode="$(jq -r '.argo_mode // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    [[ -n "$st_argo_mode" ]] && SBCF_ARGO="$st_argo_mode"
    st_argo_domain="$(jq -r '.argo_domain // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    [[ -n "$SBCF_ARGO_ACTIVE_DOMAIN" ]] || SBCF_ARGO_ACTIVE_DOMAIN="$st_argo_domain"
    st_argo_cdn="$(jq -r '.argo_cdn_host // empty' "$SBCF_STATE_FILE" 2>/dev/null || true)"
    [[ -n "$st_argo_cdn" ]] && SBCF_ARGO_CDN_HOST="$st_argo_cdn"
  fi

  if [[ -f "$SBCF_SB_DIR/config.json" ]]; then
    if [[ -z "$SBCF_DOMAIN" ]]; then
      SBCF_DOMAIN="$(sbcf_sb_inbound_field hysteria2 '.tls.server_name')"
    fi
    if [[ -z "$SBCF_DOMAIN" && -f "$SBCF_CERT_DIR/domain.txt" ]]; then
      SBCF_DOMAIN="$(sbcf_trim "$(cat "$SBCF_CERT_DIR/domain.txt" 2>/dev/null || true)")"
    fi
    local vm_tls_cur
    vm_tls_cur="$(sbcf_sb_inbound_field vmess '.tls.enabled')"
    if [[ "$vm_tls_cur" == "false" ]]; then
      SBCF_VMESS_TLS="false"
    elif [[ "$vm_tls_cur" == "true" ]]; then
      SBCF_VMESS_TLS="true"
    fi
  fi

  if [[ -z "$SBCF_DNS_TYPE" && -n "$SBCF_TARGET_IP" ]]; then
    [[ "$SBCF_TARGET_IP" == *:* ]] && SBCF_DNS_TYPE="AAAA" || SBCF_DNS_TYPE="A"
  fi
  if [[ -z "$SBCF_ARGO_ACTIVE_DOMAIN" && -s "$SBCF_SB_DIR/argo-domain.txt" ]]; then
    SBCF_ARGO_ACTIVE_DOMAIN="$(sbcf_trim "$(cat "$SBCF_SB_DIR/argo-domain.txt")")"
  fi
}

sbcf_build_vmess_link() {
  local add_host="$1" port="$2" host_hdr="$3" uuid="$4" ws_path="$5" ps_name="$6" use_tls="$7" json b64
  if [[ "$use_tls" == "true" ]]; then
    json="$(jq -nc \
      --arg add "$add_host" \
      --arg host "$host_hdr" \
      --arg id "$uuid" \
      --arg path "$ws_path" \
      --arg port "$port" \
      --arg ps "$ps_name" \
      '{add:$add, aid:"0", host:$host, id:$id, net:"ws", path:$path, port:$port, ps:$ps, tls:"tls", sni:$host, fp:"chrome", type:"none", v:"2"}')"
  else
    json="$(jq -nc \
      --arg add "$add_host" \
      --arg host "$host_hdr" \
      --arg id "$uuid" \
      --arg path "$ws_path" \
      --arg port "$port" \
      --arg ps "$ps_name" \
      '{add:$add, aid:"0", host:$host, id:$id, net:"ws", path:$path, port:$port, ps:$ps, tls:"", type:"none", v:"2"}')"
  fi
  b64="$(printf '%s' "$json" | base64 | tr -d '\r\n')"
  printf 'vmess://%s\n' "$b64"
}

sbcf_build_argo_vmess_link() {
  local argo_domain="$1" uuid="$2" ws_path="$3" cdn_host="$4" host_label="$5"
  sbcf_build_vmess_link "$cdn_host" "443" "$argo_domain" "$uuid" "$ws_path" "vm-argo-${host_label}" "true"
}

sbcf_write_mihomo_profile() {
  local out_file="$1" host_label="$2" raw_ip="$3" domain="$4" uuid="$5"
  local vl_port="$6" reality_sni="$7" pbk="$8" sid="$9"
  local vm_port="${10}" vm_tls="${11}" ws_path="${12}"
  local hy2_port="${13}" tu5_port="${14}" an_port="${15}"
  local argo_domain="${16:-}" argo_cdn="${17:-}"

  local vm_name="vm-ws-tls-${host_label}" vm_server="$domain" vm_tls_yaml="true"
  if [[ "$vm_tls" != "true" ]]; then
    vm_name="vm-ws-${host_label}"
    vm_server="$raw_ip"
    vm_tls_yaml="false"
  fi

  local argo_proxy_block="" argo_member_line=""
  if [[ -n "$argo_domain" && -n "$argo_cdn" ]]; then
    argo_member_line="      - vm-argo-${host_label}"
    argo_proxy_block="$(cat <<EOF

  - name: vm-argo-${host_label}
    type: vmess
    server: ${argo_cdn}
    port: 443
    uuid: ${uuid}
    alterId: 0
    cipher: auto
    udp: true
    tls: true
    servername: ${argo_domain}
    client-fingerprint: chrome
    network: ws
    ws-opts:
      path: "${ws_path}"
      headers:
        Host: ${argo_domain}
EOF
)"
  fi

  cat > "$out_file" <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
unified-delay: true
tcp-concurrent: true

proxies:
  - name: vl-reality-${host_label}
    type: vless
    server: ${raw_ip}
    port: ${vl_port}
    uuid: ${uuid}
    network: tcp
    udp: true
    tls: true
    flow: xtls-rprx-vision
    servername: ${reality_sni}
    client-fingerprint: chrome
    reality-opts:
      public-key: ${pbk}
      short-id: "${sid}"

  - name: ${vm_name}
    type: vmess
    server: ${vm_server}
    port: ${vm_port}
    uuid: ${uuid}
    alterId: 0
    cipher: auto
    udp: true
    tls: ${vm_tls_yaml}
    servername: ${domain}
    client-fingerprint: chrome
    network: ws
    ws-opts:
      path: "${ws_path}"
      headers:
        Host: ${domain}

  - name: hy2-${host_label}
    type: hysteria2
    server: ${domain}
    port: ${hy2_port}
    password: ${uuid}
    sni: ${domain}
    alpn:
      - h3

  - name: tu5-${host_label}
    type: tuic
    server: ${domain}
    port: ${tu5_port}
    uuid: ${uuid}
    password: ${uuid}
    sni: ${domain}
    congestion-controller: bbr
    udp-relay-mode: native
    alpn:
      - h3

  - name: anytls-${host_label}
    type: anytls
    server: ${domain}
    port: ${an_port}
    password: ${uuid}
    udp: true
    sni: ${domain}
    client-fingerprint: chrome
    idle-session-check-interval: 30
    idle-session-timeout: 30${argo_proxy_block}

proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - 自动选择
      - vl-reality-${host_label}
      - ${vm_name}
      - hy2-${host_label}
      - tu5-${host_label}
      - anytls-${host_label}${argo_member_line:+
${argo_member_line}}

  - name: 自动选择
    type: url-test
    url: https://www.gstatic.com/generate_204
    interval: 300
    tolerance: 50
    proxies:
      - vl-reality-${host_label}
      - ${vm_name}
      - hy2-${host_label}
      - tu5-${host_label}
      - anytls-${host_label}${argo_member_line:+
${argo_member_line}}

rules:
  - GEOIP,LAN,DIRECT,no-resolve
  - GEOIP,CN,DIRECT
  - MATCH,节点选择
EOF
}

sbcf_write_singbox_client_profile() {
  local out_file="$1" host_label="$2" raw_ip="$3" domain="$4" uuid="$5"
  local vl_port="$6" reality_sni="$7" pbk="$8" sid="$9"
  local vm_port="${10}" vm_tls="${11}" ws_path="${12}"
  local hy2_port="${13}" tu5_port="${14}" an_port="${15}"
  local argo_domain="${16:-}" argo_cdn="${17:-}"

  local vm_tls_bool="true"
  [[ "$vm_tls" == "true" ]] || vm_tls_bool="false"

  jq -n \
    --arg label "$host_label" \
    --arg raw_ip "$raw_ip" \
    --arg domain "$domain" \
    --arg uuid "$uuid" \
    --arg reality_sni "$reality_sni" \
    --arg pbk "$pbk" \
    --arg sid "$sid" \
    --arg ws_path "$ws_path" \
    --arg argo_domain "$argo_domain" \
    --arg argo_cdn "$argo_cdn" \
    --argjson vm_tls "$vm_tls_bool" \
    --argjson vl_port "$vl_port" \
    --argjson vm_port "$vm_port" \
    --argjson hy2_port "$hy2_port" \
    --argjson tu5_port "$tu5_port" \
    --argjson an_port "$an_port" \
    '
    ("vl-reality-" + $label) as $vl_tag |
    ((if $vm_tls then "vm-ws-tls-" else "vm-ws-" end) + $label) as $vm_tag |
    ("hy2-" + $label) as $hy2_tag |
    ("tu5-" + $label) as $tu5_tag |
    ("anytls-" + $label) as $an_tag |
    ("vm-argo-" + $label) as $argo_tag |
    (if ($argo_domain != "" and $argo_cdn != "") then [$vl_tag, $vm_tag, $hy2_tag, $tu5_tag, $an_tag, $argo_tag]
     else [$vl_tag, $vm_tag, $hy2_tag, $tu5_tag, $an_tag] end) as $node_tags |
    {
      log: { level: "info", timestamp: true },
      dns: {
        servers: [
          { type: "udp", tag: "dns-direct", server: "223.5.5.5", server_port: 53 },
          { type: "https", tag: "dns-remote", server: "1.1.1.1", detour: "select" }
        ],
        final: "dns-remote"
      },
      inbounds: [
        { type: "mixed", tag: "mixed-in", listen: "127.0.0.1", listen_port: 2080 }
      ],
      outbounds: (
        [
          { type: "selector", tag: "select", outbounds: (["auto"] + $node_tags) },
          { type: "urltest", tag: "auto", outbounds: $node_tags },
          {
            type: "vless",
            tag: $vl_tag,
            server: $raw_ip,
            server_port: $vl_port,
            uuid: $uuid,
            flow: "xtls-rprx-vision",
            tls: {
              enabled: true,
              server_name: $reality_sni,
              utls: { enabled: true, fingerprint: "chrome" },
              reality: { enabled: true, public_key: $pbk, short_id: $sid }
            }
          },
          {
            type: "vmess",
            tag: $vm_tag,
            server: (if $vm_tls then $domain else $raw_ip end),
            server_port: $vm_port,
            uuid: $uuid,
            security: "auto",
            transport: {
              type: "ws",
              path: $ws_path,
              headers: { Host: $domain },
              max_early_data: 2048,
              early_data_header_name: "Sec-WebSocket-Protocol"
            },
            tls: (
              if $vm_tls then
                { enabled: true, server_name: $domain, utls: { enabled: true, fingerprint: "chrome" } }
              else
                { enabled: false }
              end
            )
          },
          {
            type: "hysteria2",
            tag: $hy2_tag,
            server: $domain,
            server_port: $hy2_port,
            password: $uuid,
            tls: { enabled: true, server_name: $domain, alpn: ["h3"] }
          },
          {
            type: "tuic",
            tag: $tu5_tag,
            server: $domain,
            server_port: $tu5_port,
            uuid: $uuid,
            password: $uuid,
            congestion_control: "bbr",
            udp_relay_mode: "native",
            tls: { enabled: true, server_name: $domain, alpn: ["h3"] }
          },
          {
            type: "anytls",
            tag: $an_tag,
            server: $domain,
            server_port: $an_port,
            password: $uuid,
            idle_session_check_interval: "30s",
            idle_session_timeout: "30s",
            min_idle_session: 5,
            tls: { enabled: true, server_name: $domain, utls: { enabled: true, fingerprint: "chrome" } }
          }
        ] +
        (
          if ($argo_domain != "" and $argo_cdn != "") then
            [
              {
                type: "vmess",
                tag: $argo_tag,
                server: $argo_cdn,
                server_port: 443,
                uuid: $uuid,
                security: "auto",
                transport: {
                  type: "ws",
                  path: $ws_path,
                  headers: { Host: $argo_domain },
                  max_early_data: 2048,
                  early_data_header_name: "Sec-WebSocket-Protocol"
                },
                tls: { enabled: true, server_name: $argo_domain, utls: { enabled: true, fingerprint: "chrome" } }
              }
            ]
          else [] end
        ) +
        [
          { type: "direct", tag: "direct" }
        ]
      ),
      route: {
        auto_detect_interface: true,
        default_domain_resolver: "dns-direct",
        rules: [
          { action: "sniff" },
          { protocol: "dns", action: "hijack-dns" },
          { ip_is_private: true, outbound: "direct" }
        ],
        final: "select"
      }
    }' > "$out_file"
}

sbcf_write_client_outputs() {
  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "缺少 $SBCF_SB_DIR/config.json，无法生成节点输出文件。"

  local uuid pbk sid reality_sni ws_path vm_tls
  local vl_port vm_port hy2_port tu5_port an_port
  uuid="$(sbcf_sb_inbound_field vless '.users[0].uuid')"
  reality_sni="$(sbcf_sb_inbound_field vless '.tls.server_name')"
  sid="$(sbcf_sb_inbound_field vless '.tls.reality.short_id[0]')"
  pbk="$(sbcf_trim "$(cat "$SBCF_SB_DIR/public.key" 2>/dev/null || true)")"
  ws_path="$(sbcf_sb_inbound_field vmess '.transport.path')"
  vm_tls="$(sbcf_sb_inbound_field vmess '.tls.enabled')"
  vl_port="$(sbcf_sb_inbound_field vless '.listen_port')"
  vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
  hy2_port="$(sbcf_sb_inbound_field hysteria2 '.listen_port')"
  tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"
  an_port="$(sbcf_sb_inbound_field anytls '.listen_port')"

  [[ -n "$uuid" && -n "$pbk" && -n "$vl_port" && -n "$vm_port" && -n "$hy2_port" && -n "$tu5_port" && -n "$an_port" ]] ||
    sbcf_die "从 $SBCF_SB_DIR/config.json 或 public.key 读取节点凭据失败。"

  local raw_ip uri_ip host_label
  raw_ip="$(sbcf_strip_uri_brackets "$SBCF_TARGET_IP")"
  uri_ip="$(sbcf_format_host_for_uri "$raw_ip")"
  host_label="$(hostname 2>/dev/null | tr -cd 'A-Za-z0-9._-' || true)"
  [[ -n "$host_label" ]] || host_label="vps"

  local vl_link vm_link hy2_link tu5_link an_link
  vl_link="vless://${uuid}@${uri_ip}:${vl_port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${reality_sni}&fp=chrome&pbk=${pbk}&sid=${sid}&type=tcp&headerType=none#vl-reality-${host_label}"
  printf '%s\n' "$vl_link" > "$SBCF_SB_DIR/vless-reality.txt"

  rm -f -- "$SBCF_SB_DIR/vmess-ws-tls.txt" "$SBCF_SB_DIR/vmess-ws.txt"
  if [[ "$vm_tls" == "true" ]]; then
    vm_link="$(sbcf_build_vmess_link "$SBCF_DOMAIN" "$vm_port" "$SBCF_DOMAIN" "$uuid" "$ws_path" "vm-ws-tls-${host_label}" "true")"
    printf '%s\n' "$vm_link" > "$SBCF_SB_DIR/vmess-ws-tls.txt"
  else
    vm_link="$(sbcf_build_vmess_link "$raw_ip" "$vm_port" "$SBCF_DOMAIN" "$uuid" "$ws_path" "vm-ws-${host_label}" "false")"
    printf '%s\n' "$vm_link" > "$SBCF_SB_DIR/vmess-ws.txt"
  fi

  hy2_link="hysteria2://${uuid}@${SBCF_DOMAIN}:${hy2_port}?security=tls&alpn=h3&insecure=0&allowInsecure=0&sni=${SBCF_DOMAIN}#hy2-${host_label}"
  tu5_link="tuic://${uuid}:${uuid}@${SBCF_DOMAIN}:${tu5_port}?congestion_control=bbr&udp_relay_mode=native&alpn=h3&sni=${SBCF_DOMAIN}&insecure=0&allowInsecure=0&allow_insecure=0#tu5-${host_label}"
  an_link="anytls://${uuid}@${SBCF_DOMAIN}:${an_port}?sni=${SBCF_DOMAIN}&fp=chrome&insecure=0&allowInsecure=0#anytls-${host_label}"

  printf '%s\n' "$hy2_link" > "$SBCF_SB_DIR/hysteria2.txt"
  printf '%s\n' "$tu5_link" > "$SBCF_SB_DIR/tuic5.txt"
  printf '%s\n' "$an_link" > "$SBCF_SB_DIR/anytls.txt"

  local argo_domain="" argo_link=""
  if [[ "$SBCF_ARGO" != "false" ]]; then
    if [[ -n "$SBCF_ARGO_ACTIVE_DOMAIN" ]]; then
      argo_domain="$SBCF_ARGO_ACTIVE_DOMAIN"
    elif [[ "$SBCF_ARGO" == "true" && -s "$SBCF_SB_DIR/argo-domain.txt" ]]; then
      argo_domain="$(sbcf_trim "$(cat "$SBCF_SB_DIR/argo-domain.txt")")"
    fi
    if [[ -n "$argo_domain" ]]; then
      argo_link="$(sbcf_build_argo_vmess_link "$argo_domain" "$uuid" "$ws_path" "$SBCF_ARGO_CDN_HOST" "$host_label")"
      SBCF_ARGO_ACTIVE_DOMAIN="$argo_domain"
      SBCF_ARGO_LINK="$argo_link"
      printf '%s\n' "$argo_link" > "$SBCF_SB_DIR/vmess-ws-argo.txt"
    fi
  fi

  {
    printf '%s\n' "$vl_link" "$vm_link" "$hy2_link" "$tu5_link" "$an_link"
    [[ -n "$argo_link" ]] && printf '%s\n' "$argo_link"
  } > "$SBCF_SB_DIR/links.txt"

  sbcf_write_mihomo_profile "$SBCF_SB_DIR/mihomo.yaml" "$host_label" "$raw_ip" "$SBCF_DOMAIN" "$uuid" \
    "$vl_port" "$reality_sni" "$pbk" "$sid" "$vm_port" "$vm_tls" "$ws_path" \
    "$hy2_port" "$tu5_port" "$an_port" "$argo_domain" "$SBCF_ARGO_CDN_HOST"

  sbcf_write_singbox_client_profile "$SBCF_SB_DIR/sing-box-client.json" "$host_label" "$raw_ip" "$SBCF_DOMAIN" "$uuid" \
    "$vl_port" "$reality_sni" "$pbk" "$sid" "$vm_port" "$vm_tls" "$ws_path" \
    "$hy2_port" "$tu5_port" "$an_port" "$argo_domain" "$SBCF_ARGO_CDN_HOST"

  sbcf_write_state
}

sbcf_deploy_or_update_sb() {
  sbcf_preflight_singbox_service
  install -d -m 0755 "$SBCF_SB_DIR"
  sbcf_install_sing_box

  local cur_uuid="" cur_pvk="" cur_pbk="" cur_sid="" cur_sni="" cur_ws_path=""
  local cur_vl_port="" cur_vm_port="" cur_hy2_port="" cur_tu5_port="" cur_an_port=""
  if [[ -f "$SBCF_SB_DIR/config.json" ]]; then
    cur_uuid="$(sbcf_sb_inbound_field vless '.users[0].uuid')"
    cur_pvk="$(sbcf_sb_inbound_field vless '.tls.reality.private_key')"
    cur_sid="$(sbcf_sb_inbound_field vless '.tls.reality.short_id[0]')"
    cur_sni="$(sbcf_sb_inbound_field vless '.tls.server_name')"
    cur_ws_path="$(sbcf_sb_inbound_field vmess '.transport.path')"
    cur_vl_port="$(sbcf_sb_inbound_field vless '.listen_port')"
    cur_vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
    cur_hy2_port="$(sbcf_sb_inbound_field hysteria2 '.listen_port')"
    cur_tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"
    cur_an_port="$(sbcf_sb_inbound_field anytls '.listen_port')"
    [[ -s "$SBCF_SB_DIR/public.key" ]] && cur_pbk="$(sbcf_trim "$(cat "$SBCF_SB_DIR/public.key")")"
  fi

  local uuid="$cur_uuid" pvk="$cur_pvk" pbk="$cur_pbk" sid="$cur_sid" ws_path="$cur_ws_path"
  if [[ "$SBCF_ROTATE_UUID" == "true" || -z "$uuid" || -z "$pvk" || -z "$pbk" || -z "$sid" ]]; then
    sbcf_info "正在生成全协议 UUID 与 VLESS-Reality 密钥对..."
    uuid="$(sbcf_generate_uuid)"
    local kp
    kp="$(sbcf_generate_reality_keypair)"
    pvk="${kp%%|*}"
    pbk="${kp#*|}"
    sid="$(sbcf_generate_short_id)"
    ws_path="/${uuid}-vm"
  elif [[ -z "$ws_path" ]]; then
    ws_path="/${uuid}-vm"
  fi

  local reality_sni="${SBCF_REALITY_SNI:-${cur_sni:-apple.com}}"
  local owned_tcp="" owned_udp=""
  if sbcf_service_is_active; then
    owned_tcp="${cur_vl_port} ${cur_vm_port} ${cur_an_port}"
    owned_udp="${cur_hy2_port} ${cur_tu5_port}"
  fi

  # Allocate explicitly pinned TCP/UDP ports first so random/preferred ports never collide with them
  local used_tcp="" used_udp="" vl_port="" vm_port="" hy2_port="" tu5_port="" an_port="" vm_prefer=""
  if [[ "$SBCF_VMESS_TLS" == "true" ]]; then
    vm_prefer="8443 2053 2083 2087 2096"
  else
    vm_prefer="8080 8880 2052 2082 2086 2095"
  fi

  [[ -n "$SBCF_REALITY_PORT" ]] && { vl_port="$(sbcf_allocate_port "$SBCF_REALITY_PORT" "" TCP "$used_tcp" "$owned_tcp")"; used_tcp+=" $vl_port"; }
  [[ -n "$SBCF_VMESS_PORT" ]] && { vm_port="$(sbcf_allocate_port "$SBCF_VMESS_PORT" "" TCP "$used_tcp" "$owned_tcp")"; used_tcp+=" $vm_port"; }
  [[ -n "$SBCF_ANYTLS_PORT" ]] && { an_port="$(sbcf_allocate_port "$SBCF_ANYTLS_PORT" "" TCP "$used_tcp" "$owned_tcp")"; used_tcp+=" $an_port"; }
  [[ -n "$SBCF_HY2_PORT" ]] && { hy2_port="$(sbcf_allocate_port "$SBCF_HY2_PORT" "" UDP "$used_udp" "$owned_udp")"; used_udp+=" $hy2_port"; }
  [[ -n "$SBCF_TUIC_PORT" ]] && { tu5_port="$(sbcf_allocate_port "$SBCF_TUIC_PORT" "" UDP "$used_udp" "$owned_udp")"; used_udp+=" $tu5_port"; }

  [[ -n "$vl_port" ]] || { vl_port="$(sbcf_allocate_port "" "$cur_vl_port" TCP "$used_tcp" "$owned_tcp")"; used_tcp+=" $vl_port"; }
  [[ -n "$vm_port" ]] || { vm_port="$(sbcf_allocate_port "" "$cur_vm_port" TCP "$used_tcp" "$owned_tcp" "$vm_prefer")"; used_tcp+=" $vm_port"; }
  [[ -n "$an_port" ]] || { an_port="$(sbcf_allocate_port "" "$cur_an_port" TCP "$used_tcp" "$owned_tcp")"; used_tcp+=" $an_port"; }
  [[ -n "$hy2_port" ]] || { hy2_port="$(sbcf_allocate_port "" "$cur_hy2_port" UDP "$used_udp" "$owned_udp")"; used_udp+=" $hy2_port"; }
  [[ -n "$tu5_port" ]] || { tu5_port="$(sbcf_allocate_port "" "$cur_tu5_port" UDP "$used_udp" "$owned_udp")"; used_udp+=" $tu5_port"; }

  local vmess_bool="true" tmp_cfg
  [[ "$SBCF_VMESS_TLS" == "true" ]] || vmess_bool="false"
  tmp_cfg="$(mktemp "$SBCF_SB_DIR/.config.json.XXXXXX")"
  chmod 0600 "$tmp_cfg"

  sbcf_render_server_config "$tmp_cfg" "$uuid" "$reality_sni" "$pvk" "$sid" \
    "$ws_path" "$SBCF_DOMAIN" "$SBCF_CERT_DIR/cert.crt" "$SBCF_CERT_DIR/private.key" \
    "$vmess_bool" "$vl_port" "$vm_port" "$hy2_port" "$tu5_port" "$an_port"

  if ! "$SBCF_SINGBOX_BIN" check -c "$tmp_cfg" >/dev/null 2>&1; then
    local err_detail
    err_detail="$("$SBCF_SINGBOX_BIN" check -c "$tmp_cfg" 2>&1 || true)"
    rm -f -- "$tmp_cfg"
    sbcf_die "Sing-box 配置校验未通过（sing-box check 失败）：$err_detail"
  fi

  (
    umask 077
    printf '%s\n' "$pbk" > "$SBCF_SB_DIR/public.key"
  )
  mv -f -- "$tmp_cfg" "$SBCF_SB_DIR/config.json"

  sbcf_install_singbox_service
  sbcf_open_active_firewall_ports
  sbcf_write_client_outputs
  sbcf_ok "Sing-box 五协议服务已就绪（Reality=${vl_port}/TCP, VMess=${vm_port}/TCP, Hy2=${hy2_port}/UDP, Tuic5=${tu5_port}/UDP, AnyTLS=${an_port}/TCP）"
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
  sbcf_init_tmp
  local arch url tmp_bin="$SBCF_TMP_DIR/cloudflared.$$"
  arch="$(sbcf_cloudflared_arch)"
  url="${SBCF_CLOUDFLARED_BASE_URL}/cloudflared-linux-${arch}"
  sbcf_info "正在下载官方 cloudflared ($arch)：$url"
  mkdir -p "$(dirname "$SBCF_CLOUDFLARED_BIN")"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 2 "$url" -o "$tmp_bin"
  chmod 0755 "$tmp_bin"
  mv -f -- "$tmp_bin" "$SBCF_CLOUDFLARED_BIN"
}

sbcf_install_argo_service() {
  local tunnel_token="$1"
  mkdir -p "$(dirname "$SBCF_ARGO_ENV_FILE")"
  (
    umask 077
    printf 'TUNNEL_TOKEN=%s\n' "$tunnel_token" > "$SBCF_ARGO_ENV_FILE"
  )

  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    install -d -m 0755 "$(dirname "$SBCF_ARGO_OPENRC_FILE")"
    cat > "$SBCF_ARGO_OPENRC_FILE" <<EOF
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
    chmod 0755 "$SBCF_ARGO_OPENRC_FILE"
    rc-update add argo default >/dev/null 2>&1 || true
    rc-service argo restart >/dev/null 2>&1 || rc-service argo start >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    install -d -m 0755 "$(dirname "$SBCF_ARGO_SERVICE_FILE")"
    cat > "$SBCF_ARGO_SERVICE_FILE" <<EOF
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
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    rc-service argo status 2>/dev/null | grep -qw started
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet argo.service 2>/dev/null
  else
    return 1
  fi
}

sbcf_stop_argo_service() {
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    rc-service argo stop >/dev/null 2>&1 || true
    rc-update del argo default >/dev/null 2>&1 || true
  elif command -v systemctl >/dev/null 2>&1; then
    systemctl disable --now argo.service >/dev/null 2>&1 || true
  fi
}

sbcf_remove_exact_line() {
  local file="$1" needle="$2" tmp
  [[ -f "$file" && -n "$needle" ]] || return 0
  grep -Fxq -- "$needle" "$file" || return 0
  tmp="$(mktemp "${file}.XXXXXX")"
  awk -v target="$needle" '$0 != target { print }' "$file" > "$tmp"
  mv -f -- "$tmp" "$file"
}

sbcf_cleanup_local_argo_artifacts() {
  local old_link
  if [[ -s "$SBCF_SB_DIR/vmess-ws-argo.txt" ]]; then
    old_link="$(cat "$SBCF_SB_DIR/vmess-ws-argo.txt")"
    sbcf_remove_exact_line "$SBCF_SB_DIR/links.txt" "$old_link"
  fi
  rm -f -- "$SBCF_SB_DIR/vmess-ws-argo.txt" "$SBCF_SB_DIR/argo-domain.txt"
}

sbcf_setup_argo() {
  if [[ "$SBCF_ARGO" == "false" ]]; then
    sbcf_cleanup_local_argo_artifacts
    if [[ -f "$SBCF_ARGO_ENV_FILE" ]]; then
      sbcf_stop_argo_service
      rm -f -- "$SBCF_ARGO_ENV_FILE"
    fi
    SBCF_ARGO_ACTIVE_DOMAIN=""
    SBCF_ARGO_LINK=""
    if [[ -f "$SBCF_SB_DIR/config.json" && -s "$SBCF_SB_DIR/public.key" ]]; then
      sbcf_write_client_outputs
    fi
    sbcf_info "已指定 --no-argo，跳过第 6 个 Argo 节点配置。"
    return 0
  fi

  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "缺少 $SBCF_SB_DIR/config.json，无法配置 Argo 隧道。"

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
  uuid="$(sbcf_sb_inbound_field vless '.users[0].uuid')"
  [[ -n "$uuid" ]] || uuid="$(sbcf_sb_inbound_field vmess '.users[0].uuid')"
  vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
  vm_tls="$(sbcf_sb_inbound_field vmess '.tls.enabled')"
  ws_path="$(sbcf_sb_inbound_field vmess '.transport.path')"
  [[ -n "$uuid" && -n "$vm_port" && -n "$ws_path" ]] ||
    sbcf_die "无法从 $SBCF_SB_DIR/config.json 读取 Vmess 参数（uuid/port/path），无法绑定 Argo 隧道。"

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

  local host_label old_link
  host_label="$(hostname 2>/dev/null | tr -cd 'A-Za-z0-9._-' || true)"
  [[ -n "$host_label" ]] || host_label="vps"
  SBCF_ARGO_ACTIVE_DOMAIN="$argo_domain"
  SBCF_ARGO_LINK="$(sbcf_build_argo_vmess_link "$argo_domain" "$uuid" "$ws_path" "$SBCF_ARGO_CDN_HOST" "$host_label")"

  if [[ -s "$SBCF_SB_DIR/vmess-ws-argo.txt" ]]; then
    old_link="$(cat "$SBCF_SB_DIR/vmess-ws-argo.txt")"
    [[ "$old_link" == "$SBCF_ARGO_LINK" ]] || sbcf_remove_exact_line "$SBCF_SB_DIR/links.txt" "$old_link"
  fi

  printf '%s\n' "$argo_domain" > "$SBCF_SB_DIR/argo-domain.txt"
  printf '%s\n' "$SBCF_ARGO_LINK" > "$SBCF_SB_DIR/vmess-ws-argo.txt"

  if [[ -s "$SBCF_SB_DIR/public.key" ]]; then
    sbcf_write_client_outputs
  elif [[ -f "$SBCF_SB_DIR/links.txt" ]] && ! grep -Fxq -- "$SBCF_ARGO_LINK" "$SBCF_SB_DIR/links.txt"; then
    printf '%s\n' "$SBCF_ARGO_LINK" >> "$SBCF_SB_DIR/links.txt"
  fi
  sbcf_ok "第 6 个 Argo 固定隧道节点已就绪：$argo_domain -> 本地 Vmess(${vm_tls:+TLS=}$vm_tls, 127.0.0.1:$vm_port)"
}

# --- UFW, verification, lifecycle commands & final summary ---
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

  if [[ -f "$SBCF_SB_DIR/config.json" ]]; then
    local vl_port vm_port hy2_port tu5_port an_port
    vl_port="$(sbcf_sb_inbound_field vless '.listen_port')"
    vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
    hy2_port="$(sbcf_sb_inbound_field hysteria2 '.listen_port')"
    tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"
    an_port="$(sbcf_sb_inbound_field anytls '.listen_port')"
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

sbcf_install_manager_bin() {
  local src="${BASH_SOURCE[0]:-}"
  [[ -n "$src" && -f "$src" ]] || return 0
  local dst_dir
  dst_dir="$(dirname "$SBCF_MANAGER_BIN")"
  [[ -d "$dst_dir" && -w "$dst_dir" ]] || return 0
  if [[ "$(cd "$(dirname "$src")" && pwd)/$(basename "$src")" == "$SBCF_MANAGER_BIN" ]]; then
    return 0
  fi
  install -m 0755 "$src" "$SBCF_MANAGER_BIN" 2>/dev/null || true
}

sbcf_verify_and_print_summary() {
  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "未找到 $SBCF_SB_DIR/config.json，部署未完成。"

  local status_text="未知" cert_expiry="" sb_ver=""
  if sbcf_service_is_active; then
    status_text="运行中 (active)"
  else
    status_text="未运行（请执行 journalctl -u sing-box -n 50 查看日志）"
    sbcf_warn "sing-box 服务当前未处于运行状态，请执行 journalctl -u sing-box -n 50 检查日志。"
  fi
  cert_expiry="$(sbcf_cert_expiry_info)"
  sb_ver="$(sbcf_installed_singbox_version || true)"

  local vl_port vm_port hy2_port tu5_port an_port
  vl_port="$(sbcf_sb_inbound_field vless '.listen_port')"
  vm_port="$(sbcf_sb_inbound_field vmess '.listen_port')"
  hy2_port="$(sbcf_sb_inbound_field hysteria2 '.listen_port')"
  tu5_port="$(sbcf_sb_inbound_field tuic '.listen_port')"
  an_port="$(sbcf_sb_inbound_field anytls '.listen_port')"

  local vl_link="" vm_link="" hy2_link="" tu5_link="" an_link="" argo_link="" argo_status="未启用"
  [[ -s "$SBCF_SB_DIR/vless-reality.txt" ]] && vl_link="$(cat "$SBCF_SB_DIR/vless-reality.txt")"
  if [[ -s "$SBCF_SB_DIR/vmess-ws-tls.txt" ]]; then
    vm_link="$(cat "$SBCF_SB_DIR/vmess-ws-tls.txt")"
  elif [[ -s "$SBCF_SB_DIR/vmess-ws.txt" ]]; then
    vm_link="$(cat "$SBCF_SB_DIR/vmess-ws.txt")"
  fi
  [[ -s "$SBCF_SB_DIR/hysteria2.txt" ]] && hy2_link="$(cat "$SBCF_SB_DIR/hysteria2.txt")"
  [[ -s "$SBCF_SB_DIR/tuic5.txt" ]] && tu5_link="$(cat "$SBCF_SB_DIR/tuic5.txt")"
  [[ -s "$SBCF_SB_DIR/anytls.txt" ]] && an_link="$(cat "$SBCF_SB_DIR/anytls.txt")"
  if [[ -n "$SBCF_ARGO_LINK" ]]; then
    argo_link="$SBCF_ARGO_LINK"
  elif [[ "$SBCF_ARGO" != "false" && -s "$SBCF_SB_DIR/vmess-ws-argo.txt" ]]; then
    if [[ "$SBCF_ARGO" == "true" || "$SBCF_ACTION" != "deploy" ]]; then
      argo_link="$(cat "$SBCF_SB_DIR/vmess-ws-argo.txt")"
    fi
  fi
  if [[ -n "$argo_link" && -z "$SBCF_ARGO_ACTIVE_DOMAIN" && -s "$SBCF_SB_DIR/argo-domain.txt" ]]; then
    SBCF_ARGO_ACTIVE_DOMAIN="$(sbcf_trim "$(cat "$SBCF_SB_DIR/argo-domain.txt")")"
  fi
  if [[ -n "$argo_link" ]]; then
    if sbcf_argo_service_is_active; then
      argo_status="运行中 (active)"
    else
      argo_status="已配置（请检查 systemctl status argo）"
    fi
  fi

  local domain_warnings=()
  if [[ -n "$SBCF_DOMAIN" ]]; then
    if [[ -n "$hy2_link" && "$hy2_link" != *"@${SBCF_DOMAIN}:"* ]]; then
      domain_warnings+=("Hysteria2 链接未使用预期域名 $SBCF_DOMAIN")
    fi
    if [[ -n "$tu5_link" && "$tu5_link" != *"@${SBCF_DOMAIN}:"* ]]; then
      domain_warnings+=("Tuic5 链接未使用预期域名 $SBCF_DOMAIN")
    fi
    if [[ -n "$an_link" && "$an_link" != *"@${SBCF_DOMAIN}:"* ]]; then
      domain_warnings+=("Anytls 链接未使用预期域名 $SBCF_DOMAIN")
    fi
  fi

  local combined_links="" item node_count="五" mgr_hint="systemctl status sing-box"
  [[ -n "$argo_link" ]] && node_count="六"
  [[ -x "$SBCF_MANAGER_BIN" ]] && mgr_hint="sb-cf --status | --refresh | --rotate-uuid | --uninstall"
  for item in "$vl_link" "$vm_link" "$hy2_link" "$tu5_link" "$an_link" "$argo_link"; do
    [[ -n "$item" ]] || continue
    combined_links+="${item}"$'\n'
  done

  printf '\n'
  printf '======================================================================\n'
  printf '  部署完成！%s协议节点汇总 (sb-cf.sh v%s%s)\n' "$node_count" "$SBCF_VERSION" "${sb_ver:+, sing-box v$sb_ver}"
  printf '======================================================================\n'
  printf '  主域名     : %s (%s -> %s，灰云直连)\n' "${SBCF_DOMAIN:-未知}" "${SBCF_DNS_TYPE:-IP}" "${SBCF_TARGET_IP:-未知}"
  if [[ -n "$SBCF_ARGO_ACTIVE_DOMAIN" ]]; then
    printf '  Argo 域名  : %s (独立 CNAME 小黄云 -> %s)\n' "$SBCF_ARGO_ACTIVE_DOMAIN" "$argo_status"
  fi
  printf '  证书路径   : %s/cert.crt%s\n' "$SBCF_CERT_DIR" "${cert_expiry:+ (到期: $cert_expiry)}"
  printf '  服务状态   : %s\n' "$status_text"
  if [[ "$SBCF_ACTION" == "deploy" ]]; then
    printf '  系统优化   : %s\n' "${SBCF_OPT_SUMMARY:-未启用 (--no-optimize)}"
  fi
  printf '  运维命令   : %s\n' "$mgr_hint"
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
  printf '  - 聚合链接  : %s/links.txt\n' "$SBCF_SB_DIR"
  printf '  - Mihomo    : %s/mihomo.yaml\n' "$SBCF_SB_DIR"
  printf '  - Sing-box  : %s/sing-box-client.json\n' "$SBCF_SB_DIR"
}

sbcf_run_status() {
  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "当前尚未部署 Sing-box（未找到 $SBCF_SB_DIR/config.json）。"
  sbcf_load_state
  sbcf_verify_and_print_summary
}

sbcf_run_refresh() {
  sbcf_require_root
  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "当前尚未部署 Sing-box（未找到 $SBCF_SB_DIR/config.json）。"
  sbcf_load_state
  if [[ -z "$SBCF_TARGET_IP" ]] || command -v curl >/dev/null 2>&1; then
    sbcf_detect_public_ips
  fi
  sbcf_write_client_outputs
  sbcf_verify_and_print_summary
}

sbcf_run_rotate_local() {
  sbcf_require_root
  [[ -f "$SBCF_SB_DIR/config.json" ]] || sbcf_die "当前尚未部署 Sing-box（未找到 $SBCF_SB_DIR/config.json），请先执行完整部署。"
  sbcf_load_state
  [[ -n "$SBCF_DOMAIN" ]] || sbcf_die "无法从现有状态读取主域名，请补充 --domain 后重试。"
  [[ -n "$SBCF_TARGET_IP" ]] || sbcf_detect_public_ips
  SBCF_ROTATE_UUID="true"
  sbcf_deploy_or_update_sb
  sbcf_verify_and_print_summary
}

sbcf_run_uninstall() {
  sbcf_require_root
  sbcf_info "正在停止并卸载 sing-box 与 argo 服务..."
  if command -v apk >/dev/null 2>&1 && command -v rc-service >/dev/null 2>&1; then
    for svc in argo sing-box; do
      rc-service "$svc" stop >/dev/null 2>&1 || true
      rc-update del "$svc" default >/dev/null 2>&1 || true
    done
  elif command -v systemctl >/dev/null 2>&1; then
    for svc in argo.service sing-box.service; do
      systemctl disable --now "$svc" >/dev/null 2>&1 || true
    done
  fi
  rm -f -- "$SBCF_SINGBOX_SERVICE_FILE" "$SBCF_SINGBOX_OPENRC_FILE" "$SBCF_ARGO_SERVICE_FILE" "$SBCF_ARGO_OPENRC_FILE"
  command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload >/dev/null 2>&1 || true
  rm -rf -- "$SBCF_SB_DIR"
  rm -f -- "$SBCF_MANAGER_BIN"
  sbcf_ok "卸载完成（已清理服务与 $SBCF_SB_DIR；保留了 $SBCF_ACME_HOME、SSH 配置、Swap 与系统防火墙规则）。"
}

sbcf_main() {
  sbcf_parse_args "$@"

  case "$SBCF_ACTION" in
    status)
      sbcf_run_status
      return 0
      ;;
    refresh)
      sbcf_run_refresh
      return 0
      ;;
    uninstall)
      sbcf_run_uninstall
      return 0
      ;;
  esac

  if [[ "$SBCF_ROTATE_UUID" == "true" && -f "$SBCF_SB_DIR/config.json" && -z "$CF_ACCOUNT_ID" && -z "$CF_API_TOKEN" && -z "$SBCF_DOMAIN" ]]; then
    SBCF_ACTION="rotate"
    sbcf_run_rotate_local
    return 0
  fi

  sbcf_require_root
  sbcf_prompt_missing_inputs
  sbcf_validate_inputs
  sbcf_preflight_ufw
  sbcf_install_dependencies
  sbcf_cf_verify_token
  sbcf_detect_public_ips
  sbcf_run_vps_optimizations
  sbcf_cf_ensure_dns
  sbcf_issue_cert
  sbcf_deploy_or_update_sb
  sbcf_setup_argo
  sbcf_setup_ufw
  sbcf_install_manager_bin
  sbcf_verify_and_print_summary
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" || -z "${BASH_SOURCE[0]:-}" ]]; then
  sbcf_main "$@"
fi
