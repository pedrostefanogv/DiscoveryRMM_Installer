# Discovery RMM installer – common utilities
# This file is sourced by install_discovery_server.sh and other lib modules.

# ── Terminal UI & adaptive ANSI colors ─────────────────────────────────────
UI_RESET=""
UI_BOLD=""
UI_DIM=""
UI_RED=""
UI_GREEN=""
UI_YELLOW=""
UI_CYAN=""
UI_BLUE=""
UI_MAGENTA=""
UI_COLOR_MODE="none"

_detect_color_mode() {
  local fd="${1:-1}"
  local override="${DISCOVERY_COLOR_MODE:-auto}"
  override="$(printf '%s' "$override" | tr '[:upper:]' '[:lower:]')"
  case "$override" in
    none|off|0) printf 'none'; return 0 ;;
    16|ansi)    printf '16'; return 0 ;;
    256)        printf '256'; return 0 ;;
    truecolor|24bit|tc) printf 'truecolor'; return 0 ;;
  esac

  if [[ ! -t "$fd" || -n "${NO_COLOR:-}" || "${TERM:-dumb}" == "dumb" ]]; then
    printf 'none'
    return 0
  fi

  local ct
  ct="$(printf '%s' "${COLORTERM:-}" | tr '[:upper:]' '[:lower:]')"
  if [[ ( "$ct" == "truecolor" || "$ct" == "24bit" ) && "${TERM:-}" != "linux" ]]; then
    printf 'truecolor'
    return 0
  fi

  if [[ "${TERM:-}" == *256color* ]]; then
    printf '256'
    return 0
  fi

  if command -v tput >/dev/null 2>&1; then
    local ncolors
    ncolors="$(tput colors 2>/dev/null || echo 0)"
    if [[ "$ncolors" =~ ^[0-9]+$ ]] && (( ncolors >= 256 )); then
      printf '256'
      return 0
    fi
  fi

  printf '16'
}

_is_utf8_locale() {
  [[ "${LC_ALL:-${LANG:-}}" =~ [Uu][Tt][Ff]-?8 ]]
}

init_ui_colors() {
  UI_COLOR_MODE="$(_detect_color_mode 1)"
  if [[ "$UI_COLOR_MODE" != "none" ]]; then
    UI_RESET=$'\033[0m'
    UI_BOLD=$'\033[1m'
    UI_DIM=$'\033[2m'
    UI_RED=$'\033[31m'
    UI_GREEN=$'\033[32m'
    UI_YELLOW=$'\033[33m'
    UI_BLUE=$'\033[34m'
    UI_MAGENTA=$'\033[35m'
    UI_CYAN=$'\033[36m'
  else
    UI_RESET=""
    UI_BOLD=""
    UI_DIM=""
    UI_RED=""
    UI_GREEN=""
    UI_YELLOW=""
    UI_BLUE=""
    UI_MAGENTA=""
    UI_CYAN=""
  fi
}

init_ui_colors

# ── Persistent installer log (unfiltered, ANSI-stripped) ───────────────────
DISCOVERY_INSTALLER_LOG_FILE=""

_strip_ansi() {
  sed -E $'s/\033\\[[0-9;?=>]*[[:alpha:]]//g'
}

init_installer_log_file() {
  local mode="${1:-${LOG_CONTEXT:-install}}"
  local ts
  ts="$(date +%Y%m%d-%H%M%S)"
  local file_name="${mode}-${ts}.log"
  local candidate_dir=""

  if [[ "${EUID}" -eq 0 ]]; then
    if mkdir -p /var/log/discovery-installer 2>/dev/null; then
      chmod 755 /var/log/discovery-installer 2>/dev/null || true
      candidate_dir="/var/log/discovery-installer"
    fi
  elif sudo -n mkdir -p /var/log/discovery-installer >/dev/null 2>&1; then
    # 0755 permite travessia para o usuario instalador; cada arquivo .log nasce 0600.
    sudo -n chmod 755 /var/log/discovery-installer >/dev/null 2>&1 || true
    if sudo -n touch "/var/log/discovery-installer/${file_name}" >/dev/null 2>&1 \
       && sudo -n chown "$(id -u):$(id -g)" "/var/log/discovery-installer/${file_name}" >/dev/null 2>&1 \
       && sudo -n chmod 600 "/var/log/discovery-installer/${file_name}" >/dev/null 2>&1 \
       && : >> "/var/log/discovery-installer/${file_name}" 2>/dev/null; then
      candidate_dir="/var/log/discovery-installer"
    fi
  fi

  if [[ -z "$candidate_dir" ]]; then
    local state_dir="${XDG_STATE_HOME:-${HOME:-/tmp}/.local/state}/discovery-installer"
    if mkdir -p "$state_dir" 2>/dev/null && chmod 700 "$state_dir" 2>/dev/null; then
      candidate_dir="$state_dir"
    fi
  fi

  if [[ -z "$candidate_dir" ]]; then
    candidate_dir="/tmp/discovery-installer-$(id -u)"
    mkdir -p "$candidate_dir" 2>/dev/null || true
    chmod 700 "$candidate_dir" 2>/dev/null || true
  fi

  local log_path="${candidate_dir}/${file_name}"
  local old_umask
  old_umask="$(umask)"
  umask 077
  if : >> "$log_path" 2>/dev/null; then
    chmod 600 "$log_path" 2>/dev/null || true
    DISCOVERY_INSTALLER_LOG_FILE="$log_path"
  else
    DISCOVERY_INSTALLER_LOG_FILE=""
  fi
  umask "$old_umask"

  if [[ -n "$DISCOVERY_INSTALLER_LOG_FILE" ]]; then
    # Keep last 14 installer logs to avoid unbounded disk growth.
    local -a old_logs=()
    mapfile -t old_logs < <(ls -1dt "${candidate_dir}"/*.log 2>/dev/null || true)
    local idx=0 f
    for f in "${old_logs[@]}"; do
      idx=$((idx + 1))
      (( idx <= 14 )) && continue
      rm -f "$f" 2>/dev/null || sudo -n rm -f "$f" 2>/dev/null || true
    done
  fi
}

# Escreve uma linha limpa no arquivo de log (sem fork de sed quando nao ha ESC).
_write_installer_log_line() {
  local line="$1"
  [[ -n "${DISCOVERY_INSTALLER_LOG_FILE:-}" ]] || return 0
  if [[ "$line" == *$'\033'* ]]; then
    printf '%s\n' "$line" | _strip_ansi >> "$DISCOVERY_INSTALLER_LOG_FILE" 2>/dev/null || true
  else
    printf '%s\n' "$line" >> "$DISCOVERY_INSTALLER_LOG_FILE" 2>/dev/null || true
  fi
}

# ── Fixed-header scrollable log viewport (pure Bash + DECSTBM) ─────────────
TUI_VIEWPORT_ACTIVE=0
TUI_VIEWPORT_HEADER_ROWS=0
TUI_VIEWPORT_TITLE=""
TUI_VIEWPORT_SUBTITLE=""
TUI_VIEWPORT_STARTED_AT=0
TUI_STAGE_LABELS=()
TUI_STAGE_STATUSES=()   # pending | running | ok | warn | fail
TUI_STAGE_ELAPSED=()

_term_rows() {
  local rows=""
  if command -v tput >/dev/null 2>&1; then
    rows="$(tput lines 2>/dev/null || true)"
  fi
  if [[ ! "$rows" =~ ^[0-9]+$ ]] || (( rows <= 0 )); then
    rows="${LINES:-24}"
  fi
  printf '%s' "$rows"
}

_term_cols() {
  local cols=""
  if command -v tput >/dev/null 2>&1; then
    cols="$(tput cols 2>/dev/null || true)"
  fi
  if [[ ! "$cols" =~ ^[0-9]+$ ]] || (( cols <= 0 )); then
    cols="${COLUMNS:-80}"
  fi
  printf '%s' "$cols"
}

tui_viewport_supported() {
  [[ "${NON_INTERACTIVE:-0}" -eq 0 ]] || return 1
  [[ "${DISCOVERY_NO_TUI:-0}" != "1" ]] || return 1
  [[ -t 1 ]] || return 1
  [[ "${TERM:-dumb}" != "dumb" ]] || return 1
  local rows cols
  rows="$(_term_rows)"
  cols="$(_term_cols)"
  (( rows >= 24 && cols >= 80 )) || return 1
  return 0
}

tui_viewport_render_header() {
  [[ "${TUI_VIEWPORT_ACTIVE:-0}" -eq 1 ]] || return 0
  local rows cols now elapsed mins secs
  rows="$(_term_rows)"
  cols="$(_term_cols)"
  now="$(date +%s)"
  elapsed=$((now - ${TUI_VIEWPORT_STARTED_AT:-now}))
  mins=$((elapsed / 60))
  secs=$((elapsed % 60))

  local heavy="========================================"
  local thin="----------------------------------------"
  if _is_utf8_locale; then
    heavy="══════════════════════════════════════════════════════════════════════════════"
    thin="──────────────────────────────────────────────────────────────────────────────"
  fi
  heavy="${heavy:0:$((cols > 78 ? 78 : cols))}"
  thin="${thin:0:$((cols > 78 ? 78 : cols))}"

  # Save cursor (DECSC), jump to home, draw fixed header, restore cursor (DECRC).
  printf '\0337\033[H'
  printf '\033[2K%s%s%s\n' "$UI_CYAN" "$heavy" "$UI_RESET"
  printf '\033[2K %s%s%s' "$UI_BOLD" "${TUI_VIEWPORT_TITLE:-Discovery RMM}" "$UI_RESET"
  if [[ -n "${TUI_VIEWPORT_SUBTITLE:-}" ]]; then
    printf ' %s(%s)%s' "$UI_DIM" "$TUI_VIEWPORT_SUBTITLE" "$UI_RESET"
  fi
  printf '  %s[%02d:%02d]%s\n' "$UI_CYAN" "$mins" "$secs" "$UI_RESET"
  printf '\033[2K%s%s%s\n' "$UI_DIM" "$thin" "$UI_RESET"

  local i total icon color st el lbl
  total="${#TUI_STAGE_LABELS[@]}"
  for (( i = 0; i < total; i++ )); do
    st="${TUI_STAGE_STATUSES[$i]:-pending}"
    el="${TUI_STAGE_ELAPSED[$i]:-}"
    lbl="${TUI_STAGE_LABELS[$i]:-}"
    case "$st" in
      ok)
        icon="OK"; _is_utf8_locale && icon="✓"
        color="$UI_GREEN"
        ;;
      running)
        icon="*"; _is_utf8_locale && icon="●"
        color="$UI_CYAN"
        ;;
      warn)
        icon="!"; _is_utf8_locale && icon="!"
        color="$UI_YELLOW"
        ;;
      fail)
        icon="X"; _is_utf8_locale && icon="✗"
        color="$UI_RED"
        ;;
      *)
        icon=" "
        color="$UI_DIM"
        ;;
    esac
    if [[ -n "$el" ]]; then
      printf '\033[2K  %s[%s]%s %d/%d  %s %s(%ss)%s\n' "$color" "$icon" "$UI_RESET" "$((i + 1))" "$total" "$lbl" "$UI_DIM" "$el" "$UI_RESET"
    else
      printf '\033[2K  %s[%s]%s %d/%d  %s\n' "$color" "$icon" "$UI_RESET" "$((i + 1))" "$total" "$lbl"
    fi
  done
  printf '\033[2K%s%s%s\n' "$UI_CYAN" "$heavy" "$UI_RESET"

  # Footer line at bottom row showing persistent log file path (truncated to avoid wrap).
  if [[ -n "${DISCOVERY_INSTALLER_LOG_FILE:-}" ]] && (( rows >= 12 )); then
    local footer_path="$DISCOVERY_INSTALLER_LOG_FILE"
    local max_path=$(( cols - 8 ))
    (( max_path > 10 && ${#footer_path} > max_path )) && footer_path="...${footer_path: -$((max_path - 3))}"
    printf '\033[%d;1H\033[2K%s Log:%s %s' "$rows" "$UI_DIM" "$UI_RESET" "$footer_path"
  fi
  printf '\0338'
}

tui_viewport_apply_region() {
  [[ "${TUI_VIEWPORT_ACTIVE:-0}" -eq 1 ]] || return 0
  local rows top bottom
  rows="$(_term_rows)"
  top=$(( ${TUI_VIEWPORT_HEADER_ROWS:-4} + 1 ))
  bottom=$(( rows - 1 ))
  if (( bottom <= top )); then
    return 0
  fi
  printf '\033[%d;%dr' "$top" "$bottom"
}

tui_viewport_on_resize() {
  [[ "${TUI_VIEWPORT_ACTIVE:-0}" -eq 1 ]] || return 0
  if ! tui_viewport_supported; then
    tui_viewport_stop
    return 0
  fi
  tui_viewport_apply_region
  # DECSTBM move o cursor para (1,1): reposiciona dentro da regiao rolavel
  # ANTES do DECSC/DECRC de tui_viewport_render_header para nao sobrescrever o topo.
  printf '\033[%d;1H' "$(( ${TUI_VIEWPORT_HEADER_ROWS:-4} + 1 ))"
  tui_viewport_render_header
}

tui_viewport_start() {
  local title="$1"
  local subtitle="${2:-}"
  shift 2
  TUI_STAGE_LABELS=("$@")
  TUI_STAGE_STATUSES=()
  TUI_STAGE_ELAPSED=()
  local i
  for (( i = 0; i < ${#TUI_STAGE_LABELS[@]}; i++ )); do
    TUI_STAGE_STATUSES+=("pending")
    TUI_STAGE_ELAPSED+=("")
  done

  if ! tui_viewport_supported; then
    TUI_VIEWPORT_ACTIVE=0
    return 1
  fi

  TUI_VIEWPORT_TITLE="$title"
  TUI_VIEWPORT_SUBTITLE="$subtitle"
  TUI_VIEWPORT_STARTED_AT="$(date +%s)"
  # 4 chrome rows (heavy + title + thin + heavy) + stage count
  TUI_VIEWPORT_HEADER_ROWS=$(( 4 + ${#TUI_STAGE_LABELS[@]} ))
  TUI_VIEWPORT_ACTIVE=1

  printf '\033[2J\033[H'
  tui_viewport_apply_region
  tui_viewport_render_header
  printf '\033[%d;1H' "$((TUI_VIEWPORT_HEADER_ROWS + 1))"
  trap tui_viewport_on_resize WINCH
  return 0
}

tui_viewport_stop() {
  if [[ "${TUI_VIEWPORT_ACTIVE:-0}" -eq 1 ]]; then
    local rows
    rows="$(_term_rows)"
    TUI_VIEWPORT_ACTIVE=0
    trap - WINCH 2>/dev/null || true
    printf '\033[r\033[?25h\033[%d;1H\n' "$rows"
  fi
}

# Fallback seguro caso common.sh seja carregado isoladamente em testes sem i18n.sh.
if ! declare -F t >/dev/null 2>&1; then
  t() {
    local _k="$1"; shift
    if (( $# > 0 )); then printf '%s' "$*"; else printf '%s' "$_k"; fi
  }
fi

set_log_context() {
  local context="${1:-install}"
  LOG_CONTEXT="$context"
}

log() {
  local ts msg
  ts="$(date +%H:%M:%S)"
  msg="$*"
  printf '%s[%s]%s %s%s%s %s\n' \
    "$UI_DIM" "$ts" "$UI_RESET" \
    "$UI_CYAN" "${LOG_CONTEXT:-install}" "$UI_RESET" \
    "$msg"
  _write_installer_log_line "[${ts}] ${LOG_CONTEXT:-install} ${msg}"
}

warn() {
  local ts msg
  ts="$(date +%H:%M:%S)"
  msg="$*"
  printf '%s[%s]%s %s %s[aviso]%s %s\n' \
    "$UI_DIM" "$ts" "$UI_RESET" \
    "${LOG_CONTEXT:-install}" \
    "$UI_YELLOW" "$UI_RESET" \
    "$msg" >&2
  _write_installer_log_line "[${ts}] ${LOG_CONTEXT:-install} [aviso] ${msg}"
}

fail() {
  local ts msg
  ts="$(date +%H:%M:%S)"
  msg="$*"
  tui_viewport_stop
  printf '%s[%s]%s %s %s[erro]%s %s\n' \
    "$UI_DIM" "$ts" "$UI_RESET" \
    "${LOG_CONTEXT:-install}" \
    "$UI_RED" "$UI_RESET" \
    "$msg" >&2
  _write_installer_log_line "[${ts}] ${LOG_CONTEXT:-install} [erro] ${msg}"
  exit 1
}

ui_ok() {
  printf '%s[OK]%s %s\n' "$UI_GREEN" "$UI_RESET" "$*"
}

ui_section() {
  printf '\n%s%s%s\n' "${UI_BOLD}${UI_CYAN}" "$*" "$UI_RESET"
}

ui_clear_screen() {
  local fd="${1:-1}"
  if [[ "${NON_INTERACTIVE:-0}" -eq 0 && -t "$fd" && "${TERM:-dumb}" != "dumb" && -z "${DISCOVERY_NO_CLEAR:-}" ]]; then
    if [[ "$fd" == "2" ]]; then
      printf '\033[2J\033[H' >&2
    else
      clear 2>/dev/null || printf '\033[2J\033[H'
    fi
  fi
}

ui_divider() {
  local fd="${1:-1}"
  local thin_line="----------------------------------------"
  if [[ -t "$fd" ]] && _is_utf8_locale; then
    local cols
    cols="$(_term_cols)"
    if (( cols >= 76 )); then
      thin_line="────────────────────────────────────────────────────────────────────────────"
    else
      thin_line="────────────────────────────────────────────────────────────"
    fi
  fi
  if [[ "$fd" == "2" ]]; then
    printf '%s%s%s\n' "$UI_DIM" "$thin_line" "$UI_RESET" >&2
  else
    printf '%s%s%s\n' "$UI_DIM" "$thin_line" "$UI_RESET"
  fi
}

trim_lower() {
  local val="${1:-}"
  val="${val#"${val%%[![:space:]]*}"}"
  val="${val%"${val##*[![:space:]]}"}"
  printf '%s' "${val,,}"
}

# Leitura segura que trata EOF (Ctrl+D / pipe fechado) retornando WIZARD_BACK_RC
# em vez de abortar silenciosamente sob set -e.
safe_read() {
  local __sr_silent=0
  if [[ "${1:-}" == "-s" ]]; then
    __sr_silent=1
    shift
  fi
  local __sr_prompt="${1:-}"
  local __sr_var_name="${2:-REPLY}"
  local __sr_input=""
  local __sr_rc=0
  if [[ "$__sr_silent" -eq 1 ]]; then
    read -r -s -p "$__sr_prompt" __sr_input || __sr_rc=$?
    echo >&2
  else
    read -r -p "$__sr_prompt" __sr_input || __sr_rc=$?
  fi
  if (( __sr_rc != 0 )); then
    return "${WIZARD_BACK_RC:-10}"
  fi
  printf -v "$__sr_var_name" '%s' "$__sr_input"
  return 0
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "Comando obrigatorio ausente: $1"
}

validate_host_os() {
  if [[ ! -f /etc/os-release ]]; then
    fail "Sistema operacional nao suportado: /etc/os-release nao encontrado."
  fi
  local os_id
  os_id="$(. /etc/os-release && printf '%s' "${ID:-}" | tr '[:upper:]' '[:lower:]')"
  case "$os_id" in
    ubuntu|debian) return 0 ;;
    *) fail "Sistema operacional nao suportado: ${os_id}. O instalador requer Ubuntu ou Debian." ;;
  esac
}

detect_system_architecture() {
  local arch=""

  if command -v dpkg >/dev/null 2>&1; then
    arch="$(dpkg --print-architecture 2>/dev/null || true)"
  fi

  if [[ -z "$arch" ]]; then
    arch="$(uname -m 2>/dev/null || true)"
  fi

  printf '%s' "$arch"
}

map_arch_to_dotnet_runtime() {
  local arch_raw="${1:-}"
  local arch
  arch="$(printf '%s' "$arch_raw" | tr '[:upper:]' '[:lower:]')"

  case "$arch" in
    amd64|x86_64)  printf 'linux-x64'   ;;
    arm64|aarch64) printf 'linux-arm64' ;;
    *)             return 1              ;;
  esac
}

validate_dotnet_runtime() {
  local runtime="$1"
  case "$runtime" in
    linux-x64|linux-arm64) return ;;
    *) fail "DISCOVERY_DOTNET_RUNTIME invalido: $runtime (use linux-x64 ou linux-arm64)" ;;
  esac
}

map_arch_to_dotnet_install_arch() {
  local arch_raw="${1:-}"
  local arch
  arch="$(printf '%s' "$arch_raw" | tr '[:upper:]' '[:lower:]')"

  case "$arch" in
    amd64|x86_64)  printf 'x64'   ;;
    arm64|aarch64) printf 'arm64' ;;
    armhf|armv7l)  printf 'arm'   ;;
    *)             return 1       ;;
  esac
}

# ── Wizard navigation helpers ──────────────────────────────────────────────
WIZARD_BACK_RC=10
WIZARD_REPROMPT=0
WIZARD_SHOW_BACK_HINT=0

is_wizard_back_input() {
  local raw="${1:-}"
  local normalized
  normalized="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    voltar|back|\<) return 0 ;;
    *) return 1 ;;
  esac
}

wizard_step_label() {
  local legacy_root_step="${1:-}"
  local step_label="${2:-$legacy_root_step}"
  printf '%s' "$step_label"
}

_render_wizard_header() {
  local fd="$1"
  local title="$2"
  local step_label="${3:-}"
  local heavy_line="========================================"
  local thin_line="----------------------------------------"
  if [[ -t "$fd" ]] && _is_utf8_locale; then
    local cols
    cols="$(_term_cols)"
    if (( cols >= 76 )); then
      heavy_line="════════════════════════════════════════════════════════════════════════════"
      thin_line="────────────────────────────────────────────────────────────────────────────"
    else
      heavy_line="════════════════════════════════════════════════════════════"
      thin_line="────────────────────────────────────────────────────────────"
    fi
  fi

  ui_clear_screen "$fd"
  {
    printf '%s%s%s\n' "$UI_CYAN" "$heavy_line" "$UI_RESET"
    if [[ -n "$step_label" ]]; then
      printf ' %sDiscovery RMM%s %s· %s%s\n' "$UI_BOLD" "$UI_RESET" "$UI_DIM" "$(t hdr_step "$step_label")" "$UI_RESET"
    else
      printf ' %sDiscovery RMM%s %s· %s%s\n' "$UI_BOLD" "$UI_RESET" "$UI_DIM" "$(t hdr_assistant)" "$UI_RESET"
    fi
    printf '%s%s%s\n' "$UI_DIM" "$thin_line" "$UI_RESET"
    printf ' %s%s%s\n' "$UI_BOLD" "$title" "$UI_RESET"
    printf '%s%s%s\n' "$UI_DIM" "$thin_line" "$UI_RESET"
    if [[ "${NON_INTERACTIVE:-0}" -eq 0 && "${WIZARD_SHOW_BACK_HINT:-0}" -eq 1 ]]; then
      printf ' %s%s%s\n' "$UI_DIM" "$(t hdr_back_hint)" "$UI_RESET"
    fi
  } >&"$fd"
}

wizard_header() {
  _render_wizard_header 1 "$1" "${2:-}"
}

wizard_header_stderr() {
  _render_wizard_header 2 "$1" "${2:-}"
}

refresh_sudo_credentials() {
  if [[ "${EUID}" -eq 0 ]]; then
    return
  fi

  # Quando o instalador foi reexecutado como usuario instalador
  # (bootstrap_root_execution), a senha do sudo chega por SUDO_ASKPASS, porque
  # nao existe tty para o sudo pedir a senha.
  if [[ -n "${SUDO_ASKPASS:-}" ]]; then
    sudo -A -v >/dev/null 2>&1 || fail "sudo nao aceitou a senha do usuario instalador."
    return
  fi

  if sudo -n -v >/dev/null 2>&1; then
    return
  fi

  sudo -n true >/dev/null 2>&1 || fail "sudo sem credencial ativa. Execute: sudo -v"
}

# Em sessoes headless sem TTY (ex.: re-exec via SUDO_ASKPASS em builds >15min),
# injeta -A automaticamente nas chamadas sudo que nao sejam -n/-A/-v para evitar
# falha "a terminal is required" apos expirar o timestamp_type=ppid.
_install_sudo_askpass_wrapper() {
  if [[ "${EUID}" -ne 0 && -n "${SUDO_ASKPASS:-}" && ! -t 0 ]]; then
    sudo() {
      case "${1:-}" in
        -n|-A|-v|-k|-K) command sudo "$@" ;;
        *) command sudo -A "$@" ;;
      esac
    }
  fi
}

start_sudo_keepalive() {
  if [[ "${EUID}" -eq 0 ]]; then
    return
  fi

  _install_sudo_askpass_wrapper
  refresh_sudo_credentials
  (
    while true; do
      sleep 60
      if [[ -n "${SUDO_ASKPASS:-}" ]]; then
        sudo -A -v >/dev/null 2>&1 || exit 1
      else
        sudo -n -v >/dev/null 2>&1 || exit 1
      fi
    done
  ) &
  SUDO_KEEPALIVE_PID="$!"
}

cleanup_sudo_keepalive() {
  if [[ -n "${SUDO_KEEPALIVE_PID:-}" ]]; then
    kill "$SUDO_KEEPALIVE_PID" >/dev/null 2>&1 || true
  fi
}

cleanup_all() {
  tui_viewport_stop
  if [[ -n "${DISCOVERY_RECOVER_PW_FILE:-}" ]]; then
    sudo rm -f "$DISCOVERY_RECOVER_PW_FILE" 2>/dev/null || rm -f "$DISCOVERY_RECOVER_PW_FILE" 2>/dev/null || true
    DISCOVERY_RECOVER_PW_FILE=""
  fi
  if declare -F cleanup_git_askpass >/dev/null 2>&1; then
    cleanup_git_askpass
  fi
  cleanup_sudo_keepalive
}

cleanup_on_exit() {
  cleanup_all
}

generate_random_password() {
  local length="${1:-24}"
  local generated

  # tr recebe SIGPIPE quando `head` fecha o pipe (exit 141). Salva e restaura o
  # estado real do pipefail em vez de forcar um estado global.
  local pipefail_was_on=0
  if [[ -o pipefail ]]; then pipefail_was_on=1; fi
  set +o pipefail
  generated="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c "$length")"
  if [[ "$pipefail_was_on" -eq 1 ]]; then
    set -o pipefail
  fi

  [[ -n "$generated" ]] || fail "Nao foi possivel gerar senha aleatoria."
  (( ${#generated} == length )) || fail "Senha aleatoria gerada com comprimento insuficiente: ${#generated} de ${length}."
  printf '%s' "$generated"
}

# Falha cedo (mensagem clara) se nao houver espaco em disco para builds.
check_disk_space() {
  local path="${1:-/opt}"
  local required_mb="${2:-2048}"
  local check_path="$path"
  local available_mb

  while [[ ! -d "$check_path" && "$check_path" != "/" ]]; do
    check_path="$(dirname "$check_path")"
  done

  if [[ ! -d "$check_path" ]]; then
    return 0
  fi

  available_mb="$(df -Pm "$check_path" 2>/dev/null | awk 'NR==2 {print $4}')"
  if [[ -z "$available_mb" ]]; then
    warn "Nao foi possivel verificar espaco em disco em $path ($check_path)."
    return 0
  fi

  if (( available_mb < required_mb )); then
    fail "Espaco insuficiente em $path ($check_path): ${available_mb}MB livres (minimo exigido: ${required_mb}MB)."
  fi
}

is_pkg_installed() {
  local pkg="${1:-}"
  [[ -n "$pkg" ]] || return 1
  local status
  status="$(dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null || true)"
  [[ "$status" == "install ok installed" ]]
}

systemd_unit_exists() {
  local unit="${1:-}"
  [[ -n "$unit" ]] || return 1
  systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep -q .
}

# ── Installation detection ─────────────────────────────────────────────────

is_discovery_installed() {
  # `systemctl list-unit-files PATTERN` sai 0 mesmo sem nenhum match — comparar
  # o exit code e sempre-verdadeiro. Testar a existencia do unit file.
  if [[ "${EUID}" -eq 0 ]]; then
    [[ -f /etc/discovery-api/discovery.env && -e /etc/systemd/system/discovery-api.service ]]
    return $?
  fi
  if sudo -n test -f /etc/discovery-api/discovery.env 2>/dev/null \
     && sudo -n test -e /etc/systemd/system/discovery-api.service 2>/dev/null; then
    return 0
  fi
  return 1
}

is_valid_repo_url() {
  local url="$1"
  if [[ "$url" =~ ^(https?|ssh):// ]]; then
    return 0
  fi
  if [[ "$url" =~ ^git@[^:]+:.+\.git$ ]]; then
    return 0
  fi
  return 1
}

detect_internal_ipv4() {
  local ip_candidate=""

  if command -v ip >/dev/null 2>&1; then
    ip_candidate="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}')"
  fi

  if [[ -z "$ip_candidate" ]] && command -v hostname >/dev/null 2>&1; then
    ip_candidate="$(hostname -I 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i !~ /^127\./) {print $i; exit}}')"
  fi

  if [[ "$ip_candidate" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '%s' "$ip_candidate"
  fi
}

build_certificate_san_entry() {
  local host="$1"
  [[ -n "$host" ]] || return 0
  if [[ "$host" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'IP:%s' "$host"
  else
    printf 'DNS:%s' "$host"
  fi
}

is_ipv4_address() {
  local value="$1"
  [[ "$value" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

normalize_host_without_scheme() {
  local value="$1"
  value="${value#http://}"
  value="${value#https://}"
  value="${value%%/*}"
  printf '%s' "$value"
}

build_https_origin_from_host() {
  local host="$1"
  [[ -n "$host" ]] || return 0
  host="$(normalize_host_without_scheme "$host")"
  [[ -n "$host" ]] || return 0
  printf 'https://%s' "$host"
}

build_portal_access_url() {
  local host="$1"
  local origin
  origin="$(build_https_origin_from_host "$host")"
  [[ -n "$origin" ]] || return 0
  printf '%s/' "$origin"
}

build_nip_io_host_from_ipv4() {
  local ip="$1"
  [[ -n "$ip" ]] || return 0
  printf '%s.nip.io' "$(printf '%s' "$ip" | tr '.' '-')"
}

resolve_internal_portal_domain() {
  local internal_host="${INTERNAL_API_HOST:-}"
  internal_host="$(normalize_host_without_scheme "$internal_host")"
  [[ -n "$internal_host" ]] || return 0

  if is_ipv4_address "$internal_host"; then
    build_nip_io_host_from_ipv4 "$internal_host"
    return
  fi
  printf '%s' "$internal_host"
}

resolve_fido2_server_domain() {
  local explicit_domain="${DISCOVERY_FIDO2_SERVER_DOMAIN:-}"
  local access_mode="${ACCESS_MODE:-internal}"
  local resolved=""

  if [[ -n "$explicit_domain" ]]; then
    resolved="$(normalize_host_without_scheme "$explicit_domain")"
  elif [[ "$access_mode" == "external" || "$access_mode" == "hybrid" ]]; then
    resolved="$(normalize_host_without_scheme "${EXTERNAL_API_HOST:-}")"
  elif [[ "$access_mode" == "internal" ]]; then
    resolved="$(normalize_host_without_scheme "${INTERNAL_API_HOST:-}")"
  fi

  # C-fix (instalacao atras de tunel Cloudflare — 502 no 14/10): no UPDATE o shell
  # roda limpo e esta instalacao nao tem ACCESS_MODE/hosts nem dominio de
  # certificado persistidos. Sem este fallback a funcao devolvia "localhost", o
  # server_name do nginx renderizava apenas "localhost 127.0.0.1" e o catch-all
  # (server_name _; return 444) descartava TODO o trafego do dominio real — a
  # Cloudflare traduzia o EOF em 502. O dominio continua persistido no
  # discovery.env pelas chaves da propria API; mesmo criterio (descarta loopback)
  # usado em resolve_object_storage_default_endpoint.
  if [[ -z "$resolved" || "$resolved" == "localhost" || "$resolved" == 127.* \
        || "$resolved" == "0.0.0.0" || "$resolved" == "::1" || "$resolved" == "[::1]" ]]; then
    local env_file="${DISCOVERY_ENV_FILE:-/etc/discovery-api/discovery.env}"
    local candidate
    for candidate in \
      "$(sudo awk -F= -v k=Authentication__Fido2__ServerDomain '$1==k{sub("^[^=]*=","");print;exit}' "$env_file" 2>/dev/null || true)" \
      "$(sudo awk -F= -v k=AgentPackage__PublicApiServer '$1==k{sub("^[^=]*=","");print;exit}' "$env_file" 2>/dev/null || true)"; do
      candidate="$(normalize_host_without_scheme "$candidate")"
      if [[ -z "$candidate" || "$candidate" == "localhost" || "$candidate" == 127.* \
            || "$candidate" == "0.0.0.0" || "$candidate" == "::1" || "$candidate" == "[::1]" ]]; then
        continue
      fi
      resolved="$candidate"
      break
    done
  fi

  if [[ -z "$resolved" ]]; then
    resolved="localhost"
  fi

  if is_ipv4_address "$resolved"; then
    local nip_host
    nip_host="$(build_nip_io_host_from_ipv4 "$resolved")"
    warn "FIDO2 ServerDomain informado como IP ($resolved). Convertendo automaticamente para dominio compativel: $nip_host"
    resolved="$nip_host"
  fi

  printf '%s' "$resolved"
}

generate_random_admin_login() {
  local suffix
  suffix="$(generate_random_password 10 | tr '[:upper:]' '[:lower:]')"
  printf 'admin%s' "$suffix"
}

# ── context initialization ─────────────────────────────────────────────────

initialize_log_context_from_requested_mode() {
  local requested_mode="${INSTALL_MODE:-${DISCOVERY_INSTALL_MODE:-}}"
  requested_mode="$(printf '%s' "$requested_mode" | tr '[:upper:]' '[:lower:]')"

  if [[ "${MAINTENANCE_MODE:-0}" -eq 1 ]]; then
    set_log_context "maintenance"
    return
  fi

  if [[ "$UPDATE_STACK_ONLY" -eq 1 ]]; then
    set_log_context "update"
    return
  fi

  if [[ "$UPDATE_NATS_CONFIG_ONLY" -eq 1 ]]; then
    set_log_context "update-nats"
    return
  fi

  case "$requested_mode" in
    update|update-stack|rebuild|upgrade) set_log_context "update"       ;;
    nats|nats-only|update-nats)          set_log_context "update-nats"  ;;
    maintenance|advanced|manutencao)     set_log_context "maintenance"  ;;
    *)                                   set_log_context "install"      ;;
  esac
}

resolve_nats_conf_path() {
  local nats_conf
  nats_conf="$(systemctl cat nats-server 2>/dev/null | sed -n 's/.*-c \([^ ]*\).*/\1/p' | head -n 1)"
  printf '%s' "${nats_conf:-/etc/nats-server.conf}"
}

# ── Retencao de backups ─────────────────────────────────────────────────────
# Mantem apenas os <keep> arquivos mais recentes de cada familia de backup.
# Sem isso, cada update/execucao de script de correcao deixa mais um .bak no
# disco e o diretorio vira um deposito (era o caso do discovery.env e do
# nats-server.conf). Glob sem match e ignorado em silencio.
# Uso: prune_backups <keep> <glob...>
# Ex.: prune_backups 2 /etc/discovery-api/discovery.env.bak*
prune_backups() {
  local keep="$1"; shift
  [[ "$keep" =~ ^[0-9]+$ ]] || return 0
  (( $# > 0 )) || return 0

  local resolved=() f
  for f in "$@"; do
    if [[ -e "$f" ]] || sudo test -e "$f" 2>/dev/null; then
      resolved+=("$f")
    fi
  done
  (( ${#resolved[@]} > keep )) || return 0

  local sorted=()
  mapfile -t sorted < <(sudo ls -1dt "${resolved[@]}" 2>/dev/null || ls -1dt "${resolved[@]}" 2>/dev/null || true)
  local i=0
  for f in "${sorted[@]}"; do
    i=$((i + 1))
    (( i <= keep )) && continue
    sudo rm -f "$f" 2>/dev/null || rm -f "$f" 2>/dev/null || true
    log "Backup antigo removido: $f"
  done
}

# Atualiza/insere chaves KEY=VALUE em um arquivo .env de forma atomica e segura
# contra metacaracteres (&, \, |, /) que corromperiam sed.
# Uso: upsert_env_keys <env_file> KEY1=VAL1 [KEY2=VAL2 ...]
upsert_env_keys() {
  local env_file="$1"
  shift
  (( $# > 0 )) || return 0

  local old_umask
  old_umask="$(umask)"
  umask 077

  local pairs_file tmp_file
  pairs_file="$(mktemp)"
  tmp_file="$(mktemp)"
  umask "$old_umask"

  cleanup_upsert_tmp() {
    rm -f "${pairs_file:-}" "${tmp_file:-}" 2>/dev/null || true
  }
  trap cleanup_upsert_tmp RETURN

  local pair
  for pair in "$@"; do
    [[ "$pair" == *=* ]] || continue
    printf '%s\n' "$pair" >> "$pairs_file"
  done

  if [[ ! -s "$pairs_file" ]]; then
    return 0
  fi

  if sudo test -f "$env_file" 2>/dev/null; then
    if ! sudo awk -v pairs_path="$pairs_file" '
      BEGIN {
        order_count = 0
        while ((getline line < pairs_path) > 0) {
          eq = index(line, "=")
          if (eq <= 1) continue
          k = substr(line, 1, eq - 1)
          v = substr(line, eq + 1)
          if (!(k in updates)) {
            order[++order_count] = k
          }
          updates[k] = v
        }
        close(pairs_path)
      }
      {
        raw = $0
        sub(/\r$/, "", raw)
        eq = index(raw, "=")
        if (eq > 1 && raw !~ /^[[:space:]]*#/) {
          k = substr(raw, 1, eq - 1)
          if (k in updates) {
            if (!(k in written)) {
              print k "=" updates[k]
              written[k] = 1
            }
            next
          }
        }
        print raw
      }
      END {
        for (i = 1; i <= order_count; i++) {
          k = order[i]
          if (!(k in written)) {
            print k "=" updates[k]
          }
        }
      }
    ' "$env_file" > "$tmp_file"; then
      rm -f "$pairs_file" "$tmp_file" 2>/dev/null || true
      fail "Falha ao atualizar chaves em $env_file."
    fi
  else
    cp "$pairs_file" "$tmp_file"
  fi

  if [[ ! -s "$tmp_file" ]]; then
    rm -f "$pairs_file" "$tmp_file" 2>/dev/null || true
    fail "Arquivo resultante vazio ao atualizar $env_file."
  fi
  sudo install -m 640 -o root -g discovery-api "$tmp_file" "$env_file"
}

_format_compact_bar() {
  local pct="${1:-0}"
  local width="${2:-10}"
  [[ "$pct" =~ ^[0-9]+$ ]] || pct=0
  (( pct > 100 )) && pct=100
  local filled=$(( (pct * width + 50) / 100 ))
  (( filled > width )) && filled=$width
  local empty=$(( width - filled ))
  local fill_ch="#" empty_ch="-" bar_color="$UI_GREEN"
  if _is_utf8_locale; then
    fill_ch="█"
    empty_ch="░"
  fi
  if (( pct >= 85 )); then
    bar_color="$UI_RED"
  elif (( pct >= 70 )); then
    bar_color="$UI_YELLOW"
  fi
  local f_str="" e_str="" i
  for (( i = 0; i < filled; i++ )); do f_str+="$fill_ch"; done
  for (( i = 0; i < empty; i++ )); do e_str+="$empty_ch"; done
  printf '%s[%s%s%s%s%s]%s' "$UI_DIM" "$UI_RESET" "${bar_color}${f_str}${UI_RESET}" "${UI_DIM}${e_str}" "$UI_RESET" "$UI_DIM" "$UI_RESET"
}

# Gera as 10 linhas da logo customizada "D" (16 colunas visiveis cada),
# fiel ao icone oficial (arco laranja->rosa->magenta + petala ciano/violeta).
# Popula o array global DISCOVERY_LOGO_LINES.
render_discovery_logo_lines() {
  local c_or="" c_co="" c_pk="" c_mg="" c_cy="" c_bl="" c_vi="" rst=""
  case "${UI_COLOR_MODE:-none}" in
    truecolor)
      c_or=$'\033[38;2;255;160;26m'
      c_co=$'\033[38;2;255;98;106m'
      c_pk=$'\033[38;2;255;46;147m'
      c_mg=$'\033[38;2;225;29;116m'
      c_cy=$'\033[38;2;0;229;255m'
      c_bl=$'\033[38;2;43;155;255m'
      c_vi=$'\033[38;2;139;47;201m'
      rst="$UI_RESET"
      ;;
    256)
      c_or=$'\033[38;5;214m'
      c_co=$'\033[38;5;204m'
      c_pk=$'\033[38;5;198m'
      c_mg=$'\033[38;5;162m'
      c_cy=$'\033[38;5;51m'
      c_bl=$'\033[38;5;39m'
      c_vi=$'\033[38;5;98m'
      rst="$UI_RESET"
      ;;
    16)
      c_or="$UI_YELLOW"
      c_co="$UI_RED"
      c_pk="$UI_MAGENTA"
      c_mg="$UI_MAGENTA"
      c_cy="$UI_CYAN"
      c_bl="$UI_BLUE"
      c_vi="$UI_MAGENTA"
      rst="$UI_RESET"
      ;;
  esac

  if _is_utf8_locale; then
    DISCOVERY_LOGO_LINES=(
      " ${c_or}████████████▄${rst}  "
      "  ${c_or}▀▀▀${rst}     ${c_co}▀████${rst} "
      "    ${c_cy}▄███${rst}    ${c_co}████${rst}"
      "   ${c_cy}█████${rst}    ${c_pk}████${rst}"
      "  ${c_cy}██████${rst}    ${c_pk}████${rst}"
      "  ${c_cy}██████${rst}    ${c_mg}████${rst}"
      "  ${c_bl}██████${rst}    ${c_mg}████${rst}"
      "  ${c_vi}▀█████${rst}   ${c_mg}▄████${rst}"
      "  ${c_mg}▄████████████▀${rst}"
      "   ${c_pk}▀▀▀▀▀▀▀▀▀▀▀${rst}  "
    )
  else
    DISCOVERY_LOGO_LINES=(
      " ${c_or}############+${rst}  "
      "  ${c_or}'''${rst}     ${c_co}+####${rst} "
      "    ${c_cy}+###${rst}    ${c_co}####${rst}"
      "   ${c_cy}#####${rst}    ${c_pk}####${rst}"
      "  ${c_cy}######${rst}    ${c_pk}####${rst}"
      "  ${c_cy}######${rst}    ${c_mg}####${rst}"
      "  ${c_bl}######${rst}    ${c_mg}####${rst}"
      "  ${c_vi}+#####${rst}   ${c_mg}+####${rst}"
      "  ${c_mg}+############+${rst}"
      "   ${c_pk}+++++++++++${rst}  "
    )
  fi
}

_format_uptime_short() {
  local secs_raw=""
  secs_raw="$(awk '{print int($1)}' /proc/uptime 2>/dev/null || true)"
  [[ "$secs_raw" =~ ^[0-9]+$ ]] || { printf 'n/d'; return 0; }
  local d=$(( secs_raw / 86400 ))
  local h=$(( (secs_raw % 86400) / 3600 ))
  local m=$(( (secs_raw % 3600) / 60 ))
  if (( d > 0 )); then
    printf '%dd %dh %dm' "$d" "$h" "$m"
  elif (( h > 0 )); then
    printf '%dh %dm' "$h" "$m"
  else
    printf '%dm' "$m"
  fi
}

_format_service_state_badge() {
  local svc="$1"
  local state="${2:-unknown}"
  local dot_on="*" dot_mid="~" dot_off="o"
  if _is_utf8_locale; then
    dot_on="●"
    dot_mid="◐"
    dot_off="○"
  fi
  local label="$svc"
  case "$svc" in
    discovery-api) label="api" ;;
    nats-server)   label="nats" ;;
    postgresql)    label="pg" ;;
    redis-server)  label="redis" ;;
  esac
  case "$state" in
    active)
      printf '%s%s%s %s' "$UI_GREEN" "$dot_on" "$UI_RESET" "$label" ;;
    activating|reloading)
      printf '%s%s%s %s' "$UI_YELLOW" "$dot_mid" "$UI_RESET" "$label" ;;
    *)
      printf '%s%s%s %s' "$UI_RED" "$dot_off" "$UI_RESET" "$label" ;;
  esac
}

_format_service_badge() {
  local svc="$1"
  local state="unknown"
  state="$(systemctl is-active "$svc" 2>/dev/null || true)"
  _format_service_state_badge "$svc" "$state"
}

# Exibe painel compacto estilo fastfetch com logo "D" + metricas ao vivo.
render_server_status_panel() {
  local installed=0
  is_discovery_installed && installed=1

  local host_name os_pretty kernel_rel arch_name uptime_str cores ip_addr
  host_name="$(hostname -s 2>/dev/null || uname -n 2>/dev/null || echo servidor)"
  os_pretty="Linux"
  if [[ -f /etc/os-release ]]; then
    os_pretty="$(awk -F= '/^PRETTY_NAME=/{gsub(/^"|"$/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null || echo Linux)"
  fi
  kernel_rel="$(uname -r 2>/dev/null || echo n/d)"
  arch_name="$(detect_system_architecture)"
  uptime_str="$(_format_uptime_short)"
  cores="$(nproc 2>/dev/null || echo '?')"
  ip_addr="$(detect_internal_ipv4)"

  local ram_vals="n/d" ram_pct=0 ram_ok=0
  if [[ -r /proc/meminfo ]]; then
    local ram_raw
    ram_raw="$(awk '
      /^MemTotal:/ { t=$2 }
      /^MemAvailable:/ { a=$2 }
      /^MemFree:/ { f=$2 }
      /^Buffers:/ { b=$2 }
      /^Cached:/ { c=$2 }
      END {
        if (t <= 0) exit
        if (a <= 0) a = f + b + c
        u = t - a
        pct = int((u * 100) / t + 0.5)
        printf "%.1fG / %.1fG|%d", u/1048576, t/1048576, pct
      }' /proc/meminfo 2>/dev/null || true)"
    if [[ -n "$ram_raw" ]]; then
      IFS='|' read -r ram_vals ram_pct <<< "$ram_raw"
      ram_ok=1
    fi
  fi

  local cpu_pct=0 load_1m="0.00"
  if [[ -r /proc/loadavg ]]; then
    load_1m="$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 0.00)"
    if [[ "$cores" =~ ^[0-9]+$ ]] && (( cores > 0 )); then
      cpu_pct="$(awk -v l="$load_1m" -v c="$cores" 'BEGIN { p = int((l * 100) / c + 0.5); if (p < 0) p = 0; if (p > 100) p = 100; print p }' 2>/dev/null || echo 0)"
    fi
  fi

  local disk_target="/opt"
  [[ -d "$disk_target" ]] || disk_target="/"
  local disk_vals="n/d" disk_pct=0 disk_ok=0
  local disk_raw
  disk_raw="$(df -hP "$disk_target" 2>/dev/null | awk 'NR==2 {p=$(NF-1); gsub(/%/,"",p); print $(NF-3) " / " $(NF-4) "|" $(NF-2) "|" p}' || true)"
  if [[ -n "$disk_raw" ]]; then
    local d_used d_free
    IFS='|' read -r d_used d_free disk_pct <<< "$disk_raw"
    disk_vals="${disk_target} ${d_used} (${d_free})"
    disk_ok=1
  fi

  local branch="" turnstile="" api_commit="n/d" site_commit="n/d" cert_info="n/d" svc_line=""
  local turnstile_label="${UI_DIM}off${UI_RESET}"

  if [[ "$installed" -eq 1 ]]; then
    local env_file="${DISCOVERY_ENV_FILE:-/etc/discovery-api/discovery.env}"
    local can_read_env=0
    if [[ "${EUID}" -eq 0 && -f "$env_file" ]]; then
      can_read_env=1
    elif sudo -n test -f "$env_file" 2>/dev/null; then
      can_read_env=1
    fi
    if [[ "$can_read_env" -eq 1 ]]; then
      local release_channel=""
      while IFS='=' read -r k v; do
        case "$k" in
          DISCOVERY_GIT_BRANCH)      [[ -z "$branch" ]] && branch="$v" ;;
          DISCOVERY_RELEASE_CHANNEL) [[ -z "$release_channel" ]] && release_channel="$v" ;;
          TURNSTILE_ENABLED)         [[ -z "$turnstile" ]] && turnstile="$v" ;;
        esac
      done < <(
        if [[ "${EUID}" -eq 0 ]]; then
          awk '
            /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
            { sub(/\r$/, ""); eq = index($0, "="); if (eq <= 1) next; k = substr($0, 1, eq - 1)
              if (k == "DISCOVERY_GIT_BRANCH" || k == "DISCOVERY_RELEASE_CHANNEL" || k == "TURNSTILE_ENABLED") print k "=" substr($0, eq + 1)
            }' "$env_file" 2>/dev/null || true
        else
          sudo -n awk '
            /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
            { sub(/\r$/, ""); eq = index($0, "="); if (eq <= 1) next; k = substr($0, 1, eq - 1)
              if (k == "DISCOVERY_GIT_BRANCH" || k == "DISCOVERY_RELEASE_CHANNEL" || k == "TURNSTILE_ENABLED") print k "=" substr($0, eq + 1)
            }' "$env_file" 2>/dev/null || true
        fi
      )
      [[ -z "$branch" && -n "$release_channel" ]] && branch="$release_channel"
    fi

    local api_src="${DISCOVERY_API_BASE:-/opt/discovery-api}/source"
    local site_src="${DISCOVERY_SITE_BASE:-/opt/discovery-site}/source"
    if [[ "${EUID}" -eq 0 && -d "$api_src/.git" ]]; then
      api_commit="$(git -c safe.directory='*' -C "$api_src" rev-parse --short HEAD 2>/dev/null || echo n/d)"
      if [[ -z "$branch" ]]; then
        branch="$(git -c safe.directory='*' -C "$api_src" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
        [[ "$branch" == "HEAD" ]] && branch=""
      fi
    elif sudo -n -u discovery-api test -d "$api_src/.git" 2>/dev/null; then
      api_commit="$(sudo -n -u discovery-api git -c safe.directory='*' -C "$api_src" rev-parse --short HEAD 2>/dev/null || echo n/d)"
      if [[ -z "$branch" ]]; then
        branch="$(sudo -n -u discovery-api git -c safe.directory='*' -C "$api_src" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
        [[ "$branch" == "HEAD" ]] && branch=""
      fi
    fi
    if [[ "${EUID}" -eq 0 && -d "$site_src/.git" ]]; then
      site_commit="$(git -c safe.directory='*' -C "$site_src" rev-parse --short HEAD 2>/dev/null || echo n/d)"
    elif sudo -n -u discovery-api test -d "$site_src/.git" 2>/dev/null; then
      site_commit="$(sudo -n -u discovery-api git -c safe.directory='*' -C "$site_src" rev-parse --short HEAD 2>/dev/null || echo n/d)"
    fi
    branch="${branch:-n/d}"

    # Batch systemctl is-active in a single fork for fast header rendering.
    local -a svcs=(discovery-api nginx nats-server postgresql redis-server)
    local -a states=()
    if [[ -e /etc/systemd/system/cloudflared.service || -e /lib/systemd/system/cloudflared.service ]]; then
      svcs+=(cloudflared)
    fi
    if command -v systemctl >/dev/null 2>&1; then
      mapfile -t states < <(systemctl is-active "${svcs[@]}" 2>/dev/null || true)
    fi
    local i
    for (( i = 0; i < ${#svcs[@]}; i++ )); do
      svc_line+="$(_format_service_state_badge "${svcs[$i]}" "${states[$i]:-unknown}") "
    done

    local cert_file="/etc/discovery-api/certs/api-internal.crt"
    if command -v openssl >/dev/null 2>&1 && { [[ "${EUID}" -eq 0 && -f "$cert_file" ]] || sudo -n test -f "$cert_file" 2>/dev/null; }; then
      local end_date end_epoch now_epoch days_left
      if [[ "${EUID}" -eq 0 ]]; then
        end_date="$(openssl x509 -in "$cert_file" -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
      else
        end_date="$(sudo -n openssl x509 -in "$cert_file" -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
      fi
      if [[ -n "$end_date" ]]; then
        end_epoch="$(date -d "$end_date" +%s 2>/dev/null || true)"
        now_epoch="$(date +%s)"
        if [[ -n "$end_epoch" ]]; then
          days_left=$(( (end_epoch - now_epoch) / 86400 ))
          if (( days_left < 0 )); then
            cert_info="${UI_RED}EXP(${days_left}d)${UI_RESET}"
          elif (( days_left < 30 )); then
            cert_info="${UI_YELLOW}${days_left}d${UI_RESET}"
          else
            cert_info="${UI_GREEN}${days_left}d${UI_RESET}"
          fi
        fi
      fi
    fi

    if [[ "$turnstile" == "1" || "$turnstile" == "true" ]]; then
      turnstile_label="${UI_GREEN}ativo${UI_RESET}"
    fi
  fi

  local thin="--------------------------------------------------------"
  _is_utf8_locale && thin="────────────────────────────────────────────────────────"

  # Fixed-width justified layout (56 visible cols inside info column;
  # pure ASCII inside padded slots so printf column math is exact in UTF-8).
  local info_w=56
  local k_short="$kernel_rel"
  (( ${#k_short} > 26 )) && k_short="${k_short:0:25}~"
  local cpu_text
  cpu_text="$(printf '%s vCPU, load %s' "$cores" "$load_1m")"
  local ram_text="$ram_vals"
  local disk_text="$disk_vals"
  (( ${#disk_text} > 26 )) && disk_text="${disk_text:0:25}~"

  local cpu_bar ram_bar disk_bar
  cpu_bar="$(printf '%s %3d%%' "$(_format_compact_bar "$cpu_pct" 10)" "$cpu_pct")"
  local cpu_bar_w=17 ram_bar_w=17 disk_bar_w=17
  if [[ "$ram_ok" -eq 1 ]]; then
    ram_bar="$(printf '%s %3d%%' "$(_format_compact_bar "$ram_pct" 10)" "$ram_pct")"
  else
    ram_bar="${UI_DIM}n/d${UI_RESET}"; ram_bar_w=3
  fi
  if [[ "$disk_ok" -eq 1 ]]; then
    disk_bar="$(printf '%s %3d%%' "$(_format_compact_bar "$disk_pct" 10)" "$disk_pct")"
  else
    disk_bar="${UI_DIM}n/d${UI_RESET}"; disk_bar_w=3
  fi

  _fmt_justified_row() {
    local lbl="$1" left="$2" right="$3" right_vis_w="$4"
    local avail=$(( info_w - 10 - ${#left} - right_vis_w ))
    (( avail < 2 )) && avail=2
    local gap=""
    printf -v gap '%*s' "$avail" ""
    printf '%s%-9s%s %s%s%s' "$UI_CYAN" "$lbl" "$UI_RESET" "$left" "$gap" "$right"
  }

  local uptime_right="Uptime  ${uptime_str}"
  local host_right="${host_name} (${os_pretty}, ${arch_name:-n/d})"
  (( ${#host_right} > 46 )) && host_right="${host_right:0:45}~"

  local -a info_lines=()
  info_lines+=("${UI_BOLD}Discovery RMM${UI_RESET} ${UI_DIM}· $(t dash_server)${UI_RESET}")
  info_lines+=("${UI_DIM}${thin}${UI_RESET}")
  info_lines+=("$(printf '%s%-9s%s %s' "$UI_CYAN" "$(t dash_host)" "$UI_RESET" "$host_right")")
  info_lines+=("$(_fmt_justified_row "$(t dash_kernel)" "$k_short" "${UI_CYAN}$(t dash_uptime)${UI_RESET}  ${uptime_str}" "${#uptime_right}")")
  if [[ "$installed" -eq 1 ]]; then
    local br_lock_lbl
    br_lock_lbl="$(t dash_locked)"
    local br_plain="$(t dash_branch)  ${branch:-n/d} ${br_lock_lbl}"
    info_lines+=("$(_fmt_justified_row "$(t dash_ip)" "${ip_addr:-n/d}" "${UI_CYAN}$(t dash_branch)${UI_RESET}  ${branch:-n/d} ${UI_DIM}${br_lock_lbl}${UI_RESET}" "${#br_plain}")")
  else
    local st_val
    st_val="$(t dash_not_installed)"
    local st_plain="$(t dash_status)  ${st_val}"
    info_lines+=("$(_fmt_justified_row "$(t dash_ip)" "${ip_addr:-n/d}" "${UI_CYAN}$(t dash_status)${UI_RESET}  ${UI_YELLOW}${st_val}${UI_RESET}" "${#st_plain}")")
  fi
  info_lines+=("$(_fmt_justified_row "$(t dash_cpu)" "$cpu_text" "$cpu_bar" "$cpu_bar_w")")
  info_lines+=("$(_fmt_justified_row "$(t dash_ram)" "$ram_text" "$ram_bar" "$ram_bar_w")")
  info_lines+=("$(_fmt_justified_row "$(t dash_disk)" "$disk_text" "$disk_bar" "$disk_bar_w")")
  if [[ "$installed" -eq 1 ]]; then
    info_lines+=("$(printf '%s%-9s%s API %s | Site %s | TLS %s | TS %s' "$UI_CYAN" "$(t dash_versions)" "$UI_RESET" "$api_commit" "$site_commit" "$cert_info" "$turnstile_label")")
    info_lines+=("$(printf '%s%-9s%s %s' "$UI_CYAN" "$(t dash_services)" "$UI_RESET" "$svc_line")")
  else
    info_lines+=("$(printf '%s%-9s%s %s%s%s' "$UI_CYAN" "$(t dash_tip)" "$UI_RESET" "$UI_DIM" "$(t dash_install_hint)" "$UI_RESET")")
  fi

  local cols
  cols="$(_term_cols)"
  if (( cols >= 80 )); then
    render_discovery_logo_lines
    local max_lines="${#DISCOVERY_LOGO_LINES[@]}"
    (( ${#info_lines[@]} > max_lines )) && max_lines="${#info_lines[@]}"
    local idx
    for (( idx = 0; idx < max_lines; idx++ )); do
      local logo_part="${DISCOVERY_LOGO_LINES[$idx]:-                }"
      local info_part="${info_lines[$idx]:-}"
      printf ' %s  %s\n' "$logo_part" "$info_part"
    done
  else
    local line
    for line in "${info_lines[@]}"; do
      printf ' %s\n' "$line"
    done
  fi
  ui_divider
}

# Carrega multiplas chaves de um arquivo KEY=VALUE em uma unica chamada awk,
# preenchendo apenas variaveis que estejam vazias/unset no ambiente atual.
load_env_keys_if_unset() {
  local env_file="$1"
  shift
  (( $# > 0 )) || return 0
  sudo test -f "$env_file" 2>/dev/null || return 0

  local -a pending_keys=()
  local k
  for k in "$@"; do
    [[ -n "$k" ]] || continue
    [[ -z "${!k:-}" ]] && pending_keys+=("$k")
  done
  (( ${#pending_keys[@]} > 0 )) || return 0

  local keys_csv
  keys_csv="$(IFS=,; printf '%s' "${pending_keys[*]}")"

  local line key val
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    key="${line%%=*}"
    val="${line#*=}"
    if [[ -n "$key" && -z "${!key:-}" ]]; then
      printf -v "$key" '%s' "$val"
    fi
  done < <(sudo awk -v keys="$keys_csv" '
    BEGIN {
      n = split(keys, arr, ",")
      for (i = 1; i <= n; i++) want[arr[i]] = 1
    }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      sub(/\r$/, "")
      eq = index($0, "=")
      if (eq <= 1) next
      k = substr($0, 1, eq - 1)
      if ((k in want) && !(k in seen)) {
        seen[k] = 1
        print k "=" substr($0, eq + 1)
      }
    }
  ' "$env_file" 2>/dev/null || true)
}
