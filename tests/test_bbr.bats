#!/usr/bin/env bats

setup() {
  export PROJECT_ROOT="$BATS_TEST_DIRNAME/.."
  export XIAO_ROOT="$BATS_TEST_TMPDIR/root"
  # shellcheck source=/dev/null
  source "$PROJECT_ROOT/install.sh"

  XIAO_STATE_FILE="$XIAO_ROOT/state.json"
  XIAO_SYSCTL_CONFIG="$BATS_TEST_TMPDIR/99-xiao-bbr.conf"
  mkdir -p "$XIAO_ROOT"
  jq -n '{network:{bbr:{owned:false,previous_congestion_control:"",previous_default_qdisc:""}}}' > "$XIAO_STATE_FILE"

  CURRENT_CC="cubic"
  CURRENT_QDISC="fq_codel"
  # shellcheck disable=SC2317,SC2329
  xiao_require_sysctl_scope() { :; }
  # shellcheck disable=SC2317,SC2329
  xiao_bbr_available() { return 0; }
  # shellcheck disable=SC2317,SC2329
  sysctl() {
    if [[ "$1" == "-n" ]]; then
      case "$2" in
        net.ipv4.tcp_congestion_control) printf '%s\n' "$CURRENT_CC" ;;
        net.core.default_qdisc) printf '%s\n' "$CURRENT_QDISC" ;;
        *) return 1 ;;
      esac
      return
    fi
    [[ "$1" == "-q" ]] || return 1
    case "$2" in
      net.ipv4.tcp_congestion_control=*) CURRENT_CC="${2#*=}" ;;
      net.core.default_qdisc=*) CURRENT_QDISC="${2#*=}" ;;
      *) return 1 ;;
    esac
  }
}

@test "BBR and fq are enabled with previous values recorded" {
  xiao_enable_bbr

  [ "$CURRENT_CC" = "bbr" ]
  [ "$CURRENT_QDISC" = "fq" ]
  [ "$(jq -r '.network.bbr.owned' "$XIAO_STATE_FILE")" = "true" ]
  [ "$(jq -r '.network.bbr.previous_congestion_control' "$XIAO_STATE_FILE")" = "cubic" ]
  [ "$(jq -r '.network.bbr.previous_default_qdisc' "$XIAO_STATE_FILE")" = "fq_codel" ]
  grep -Fxq 'net.core.default_qdisc = fq' "$XIAO_SYSCTL_CONFIG"
  grep -Fxq 'net.ipv4.tcp_congestion_control = bbr' "$XIAO_SYSCTL_CONFIG"
}

@test "BBR removal restores the captured runtime values" {
  xiao_enable_bbr
  xiao_restore_bbr

  [ "$CURRENT_CC" = "cubic" ]
  [ "$CURRENT_QDISC" = "fq_codel" ]
  [ "$(jq -r '.network.bbr.owned' "$XIAO_STATE_FILE")" = "false" ]
  [ ! -e "$XIAO_SYSCTL_CONFIG" ]
}

@test "reapplying BBR keeps the original rollback values" {
  xiao_enable_bbr
  CURRENT_CC="reno"
  CURRENT_QDISC="pfifo_fast"

  xiao_enable_bbr

  [ "$(jq -r '.network.bbr.previous_congestion_control' "$XIAO_STATE_FILE")" = "cubic" ]
  [ "$(jq -r '.network.bbr.previous_default_qdisc' "$XIAO_STATE_FILE")" = "fq_codel" ]
  [ "$CURRENT_CC" = "bbr" ]
  [ "$CURRENT_QDISC" = "fq" ]
}

@test "an unowned sysctl file is never overwritten" {
  printf 'existing\n' > "$XIAO_SYSCTL_CONFIG"

  run xiao_enable_bbr

  [ "$status" -ne 0 ]
  [ "$(cat "$XIAO_SYSCTL_CONFIG")" = "existing" ]
  [ "$(jq -r '.network.bbr.owned' "$XIAO_STATE_FILE")" = "false" ]
}

@test "unsupported kernel leaves bbr owned false and writes no sysctl file" {
  # shellcheck disable=SC2317,SC2329
  xiao_bbr_available() { return 1; }

  run xiao_enable_bbr

  [ "$status" -ne 0 ]
  [ ! -e "$XIAO_SYSCTL_CONFIG" ]
  [ "$(jq -r '.network.bbr.owned' "$XIAO_STATE_FILE")" = "false" ]
}
