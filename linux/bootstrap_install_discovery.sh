#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=""
LOCAL_INSTALLER_PATH=""
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  LOCAL_INSTALLER_PATH="$SCRIPT_DIR/install_discovery_server.sh"
fi

BS_RESET=""
BS_BOLD=""
BS_DIM=""
BS_RED=""
BS_GREEN=""
BS_YELLOW=""
BS_BLUE=""
BS_MAGENTA=""
BS_CYAN=""
BS_COLOR_MODE="none"

_bootstrap_detect_color_mode() {
  local override="${DISCOVERY_COLOR_MODE:-auto}"
  override="$(printf '%s' "$override" | tr '[:upper:]' '[:lower:]')"
  case "$override" in
    none|off|0) printf 'none'; return 0 ;;
    16|ansi)    printf '16'; return 0 ;;
    256)        printf '256'; return 0 ;;
    truecolor|24bit|tc) printf 'truecolor'; return 0 ;;
  esac
  if [[ ! -t 2 || -n "${NO_COLOR:-}" || "${TERM:-dumb}" == "dumb" ]]; then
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

_bootstrap_is_utf8() {
  [[ "${LC_ALL:-${LANG:-}}" =~ [Uu][Tt][Ff]-?8 ]]
}

_bootstrap_term_cols() {
  local cols=""
  if command -v tput >/dev/null 2>&1; then
    cols="$(tput cols 2>/dev/null || true)"
  fi
  if [[ ! "$cols" =~ ^[0-9]+$ ]] || (( cols <= 0 )); then
    cols="${COLUMNS:-80}"
  fi
  printf '%s' "$cols"
}

init_bootstrap_ui_colors() {
  BS_COLOR_MODE="$(_bootstrap_detect_color_mode)"
  if [[ "$BS_COLOR_MODE" != "none" ]]; then
    BS_RESET=$'\033[0m'
    BS_BOLD=$'\033[1m'
    BS_DIM=$'\033[2m'
    BS_RED=$'\033[31m'
    BS_GREEN=$'\033[32m'
    BS_YELLOW=$'\033[33m'
    BS_BLUE=$'\033[34m'
    BS_MAGENTA=$'\033[35m'
    BS_CYAN=$'\033[36m'
  else
    BS_RESET=""
    BS_BOLD=""
    BS_DIM=""
    BS_RED=""
    BS_GREEN=""
    BS_YELLOW=""
    BS_BLUE=""
    BS_MAGENTA=""
    BS_CYAN=""
  fi
}

init_bootstrap_ui_colors

bootstrap_clear_screen() {
  if [[ "${non_interactive:-0}" -eq 0 && -t 2 && "${TERM:-dumb}" != "dumb" && -z "${DISCOVERY_NO_CLEAR:-}" ]]; then
    printf '\033[2J\033[H' >&2
  fi
}

bootstrap_divider() {
  local thin_line="----------------------------------------"
  if [[ -t 2 ]] && _bootstrap_is_utf8; then
    local cols
    cols="$(_bootstrap_term_cols)"
    if (( cols >= 76 )); then
      thin_line="────────────────────────────────────────────────────────────────────────────"
    else
      thin_line="────────────────────────────────────────────────────────────"
    fi
  fi
  printf '%s%s%s\n' "$BS_DIM" "$thin_line" "$BS_RESET" >&2
}

log() {
  printf '%s[bootstrap]%s %s\n' "$BS_CYAN" "$BS_RESET" "$*"
}

warn() {
  printf '%s[bootstrap][aviso]%s %s\n' "$BS_YELLOW" "$BS_RESET" "$*" >&2
}

fail() {
  printf '%s[bootstrap][erro]%s %s\n' "$BS_RED" "$BS_RESET" "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "Comando obrigatorio ausente: $1"
}

run_privileged() {
  if [[ "$EUID" -eq 0 ]]; then
    "$@"
    return
  fi

  if command -v sudo >/dev/null 2>&1; then
    sudo "$@"
    return
  fi

  return 1
}

ensure_bootstrap_command() {
  local command_name="$1"
  shift

  if command -v "$command_name" >/dev/null 2>&1; then
    return
  fi

  if ! command -v apt-get >/dev/null 2>&1; then
    fail "Comando obrigatorio ausente: $command_name. Instale os pacotes: $*"
  fi

  warn "Comando '$command_name' ausente; tentando instalar pacotes: $*"
  if ! run_privileged env DEBIAN_FRONTEND=noninteractive apt-get update -y; then
    fail "Nao foi possivel atualizar a lista de pacotes para instalar: $*"
  fi

  if ! run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"; then
    fail "Nao foi possivel instalar os pacotes: $*"
  fi

  require_cmd "$command_name"
}

ensure_bootstrap_dependencies() {
  require_cmd bash
  ensure_bootstrap_command mktemp coreutils
  ensure_bootstrap_command git git ca-certificates
  if [[ -f /etc/os-release ]]; then
    local os_id
    os_id="$(. /etc/os-release && printf '%s' "${ID:-}" | tr '[:upper:]' '[:lower:]')"
    case "$os_id" in
      ubuntu|debian) ;;
      *) fail "Sistema operacional nao suportado: ${os_id}. O instalador requer Ubuntu ou Debian." ;;
    esac
  else
    fail "Sistema operacional nao suportado: /etc/os-release nao encontrado."
  fi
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
    amd64|x86_64)
      printf 'linux-x64'
      ;;
    arm64|aarch64)
      printf 'linux-arm64'
      ;;
    *)
      return 1
      ;;
  esac
}

BOOTSTRAP_BACK_RC=10

is_bootstrap_back_input() {
  local raw="${1:-}"
  local normalized
  normalized="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    voltar|back|\<) return 0 ;;
    *) return 1 ;;
  esac
}

is_valid_branch_syntax() {
  local raw="${1:-}"
  [[ "$raw" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || return 1
  [[ "$raw" != *..* ]] || return 1
  return 0
}

normalize_branch() {
  local raw="$1"
  local normalized
  normalized="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]')"

  case "$normalized" in
    lts|release|beta|dev)
      printf '%s' "$normalized"
      return
      ;;
  esac

  # Sem '-' inicial (injecao de flag em `git clone -b`) e sem '..' (traversal).
  is_valid_branch_syntax "$raw" || fail "Branch invalida: $raw"
  printf '%s' "$raw"
}

is_maintenance_mode() {
  local mode_raw="${1:-}"
  local mode
  mode="$(printf '%s' "$mode_raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$mode" in
    maintenance|advanced|manutencao) return 0 ;;
    *) return 1 ;;
  esac
}

installer_supports_maintenance() {
  local installer_path="$1"
  [[ -f "$installer_path" ]] || return 1
  grep -Eq 'apply_maintenance_mode|--maintenance|maintenance|manutencao' "$installer_path"
}

exec_installer() {
  local installer_path="$1"
  shift

  log "Executando instalador"
  # `${VAR:-}` e obrigatorio: o fast-path de maintenance executa esta funcao
  # ANTES da deteccao de runtime (com set -u, referenciar var unset aborta).
  # Nao usa `exec` mesmo em --non-interactive para que o trap cleanup_bootstrap_workdir
  # sempre limpe /tmp/discovery-bootstrap.* ao finalizar.
  local -a env_vars=(
    "DISCOVERY_FROM_BOOTSTRAP=1"
    "DISCOVERY_DOTNET_RUNTIME=${DISCOVERY_DOTNET_RUNTIME:-}"
    "DISCOVERY_INSTALLER_REF=$INSTALLER_REF"
    "DISCOVERY_INSTALLER_LANG=${DISCOVERY_INSTALLER_LANG:-pt-BR}"
    "DISCOVERY_RETURN_TO_MENU=${BOOTSTRAP_RETURN_TO_MENU:-0}"
    "TERM=${TERM:-xterm-256color}"
  )
  [[ -n "${COLORTERM:-}" ]] && env_vars+=("COLORTERM=${COLORTERM}")
  [[ -n "${DISCOVERY_COLOR_MODE:-}" ]] && env_vars+=("DISCOVERY_COLOR_MODE=${DISCOVERY_COLOR_MODE}")
  [[ -n "${LANG:-}" ]] && env_vars+=("LANG=${LANG}")
  [[ -n "${LC_ALL:-}" ]] && env_vars+=("LC_ALL=${LC_ALL}")
  # Passa DISCOVERY_GIT_BRANCH/DISCOVERY_RELEASE_CHANNEL apenas quando explicitos
  # (--branch/env) ou no modo full (apos escolha interativa), para nao
  # sobrescrever silenciosamente a branch gravada em discovery.env no update.
  if [[ "${INITIAL_BRANCH_EXPLICIT:-0}" -eq 1 || "${BOOTSTRAP_INSTALL_MODE:-}" == "full" ]]; then
    env_vars+=("DISCOVERY_GIT_BRANCH=$APP_BRANCH")
    env_vars+=("DISCOVERY_RELEASE_CHANNEL=$APP_BRANCH")
  fi

  local rc=0
  env "${env_vars[@]}" bash "$installer_path" "$@" || rc=$?
  return "$rc"
}

# ── Bootstrap standalone i18n (pt-BR / en-US) ──────────────────────────────
DISCOVERY_INSTALLER_LANG="${DISCOVERY_INSTALLER_LANG:-}"

_bootstrap_normalize_lang() {
  local raw="${1:-}"
  raw="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$raw" in
    1|en|en-us|en_us|english|ingles) printf 'en-US' ;;
    2|pt|pt-br|pt_br|portugues|portuguese) printf 'pt-BR' ;;
    *) return 1 ;;
  esac
}

_bootstrap_lang_pref_file() {
  printf '%s/discovery-installer/lang' "${XDG_CONFIG_HOME:-${HOME:-/tmp}/.config}"
}

_bootstrap_save_lang_pref() {
  local lang="$1"
  local pref_file dir_path
  pref_file="$(_bootstrap_lang_pref_file)"
  dir_path="$(dirname "$pref_file")"
  mkdir -p "$dir_path" 2>/dev/null || return 0
  chmod 700 "$dir_path" 2>/dev/null || true
  printf '%s\n' "$lang" > "$pref_file" 2>/dev/null || true
  chmod 600 "$pref_file" 2>/dev/null || true
}

_bootstrap_detect_saved_lang() {
  local found="" env_file="/etc/discovery-api/discovery.env"
  if [[ "$EUID" -eq 0 && -f "$env_file" ]]; then
    found="$(awk -F= '/^DISCOVERY_INSTALLER_LANG=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
  elif sudo -n test -f "$env_file" 2>/dev/null; then
    found="$(sudo -n awk -F= '/^DISCOVERY_INSTALLER_LANG=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
  fi
  found="$(printf '%s' "$found" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  if [[ -n "$found" ]] && found="$(_bootstrap_normalize_lang "$found")"; then
    printf '%s' "$found"
    return 0
  fi
  local pref_file
  pref_file="$(_bootstrap_lang_pref_file)"
  if [[ -f "$pref_file" ]]; then
    found="$(head -n 1 "$pref_file" 2>/dev/null | tr -d '\r' || true)"
    if [[ -n "$found" ]] && found="$(_bootstrap_normalize_lang "$found")"; then
      printf '%s' "$found"
      return 0
    fi
  fi
  return 1
}

_bootstrap_render_ascii_banner() {
  printf '%s%s' "$BS_BOLD" "$BS_CYAN" >&2
  cat >&2 <<'BANNER_EOF'
  _____  _                                     _____  __  __ __  __
 |  __ \(_)                                   |  __ \|  \/  |  \/  |
 | |  | |_ ___  ___ _____   _____ _ __ _   _  | |__) | \  / | \  / |
 | |  | | / __|/ __/ _ \ \ / / _ \ '__| | | | |  _  /| |\/| | |\/| |
 | |__| | \__ \ (_| (_) \ V /  __/ |  | |_| | | | \ \| |  | | |  | |
 |_____/|_|___/\___\___/ \_/ \___|_|   \__, | |_|  \_\_|  |_|_|  |_|
                                        __/ |
                                       |___/
BANNER_EOF
  printf '%s\n' "$BS_RESET" >&2
}

bootstrap_init_language() {
  local resolved=""
  if [[ -n "${DISCOVERY_INSTALLER_LANG:-}" ]]; then
    if resolved="$(_bootstrap_normalize_lang "$DISCOVERY_INSTALLER_LANG")"; then
      DISCOVERY_INSTALLER_LANG="$resolved"
      return 0
    fi
  fi
  if resolved="$(_bootstrap_detect_saved_lang)"; then
    DISCOVERY_INSTALLER_LANG="$resolved"
    return 0
  fi
  if [[ "${non_interactive:-0}" -eq 1 || ! -t 0 || ! -t 2 ]]; then
    DISCOVERY_INSTALLER_LANG="pt-BR"
    return 0
  fi

  local notice="" choice=""
  while true; do
    bootstrap_clear_screen
    _bootstrap_render_ascii_banner
    bootstrap_divider
    printf ' %sSelect installer language / Selecione o idioma do assistente%s\n' "$BS_BOLD" "$BS_RESET" >&2
    bootstrap_divider
    printf '  %s1)%s English (en-US)\n' "$BS_BOLD" "$BS_RESET" >&2
    printf '  %s2)%s Portugues (pt-BR)\n' "$BS_BOLD" "$BS_RESET" >&2
    bootstrap_divider
    if [[ -n "$notice" ]]; then
      printf '%s%s%s\n' "$BS_YELLOW" "$notice" "$BS_RESET" >&2
      notice=""
    fi
    read -r -p "Option / Opcao [1]: " choice || { DISCOVERY_INSTALLER_LANG="pt-BR"; return 0; }
    choice="${choice:-1}"
    if resolved="$(_bootstrap_normalize_lang "$choice")"; then
      DISCOVERY_INSTALLER_LANG="$resolved"
      _bootstrap_save_lang_pref "$resolved"
      return 0
    fi
    notice="Invalid option / Opcao invalida: '$choice' (1 = English, 2 = Portugues)."
  done
}

# Compact bilingual helper for standalone bootstrap screens (pt-BR / en-US).
_bs_t() {
  local key="$1"
  if [[ "${DISCOVERY_INSTALLER_LANG:-pt-BR}" == "en-US" ]]; then
    case "$key" in
      server) printf 'Server' ;;
      disk) printf 'Disk' ;;
      versions) printf 'Versions' ;;
      services) printf 'Services' ;;
      tip) printf 'Tip' ;;
      locked) printf '[locked]' ;;
      not_installed) printf 'not installed' ;;
      install_hint) printf 'Run option 1 to install the full stack' ;;
      menu_intro) printf 'Choose what you want to run right now:' ;;
      opt1) printf 'Full installation (API + web portal + Postgres + NATS + services)' ;;
      opt1_tag) printf '[installed]' ;;
      opt2) printf 'Update NATS configuration only (includes issuer/auth_callout)' ;;
      opt3_plain) printf 'Update existing installation (repos + rebuild API/portal + restart services)' ;;
      opt3_locked) printf 'Update existing installation (locked branch:' ;;
      opt4) printf 'View server details (current install, user, keys and certificates)' ;;
      opt5) printf 'Advanced maintenance (admin, MFA, TLS, cleanup, storage, Turnstile)' ;;
      opt0) printf 'Exit' ;;
      updated) printf 'Updated' ;;
      refresh_now) printf '[r] refresh now' ;;
      option_prompt) printf 'Option' ;;
      reinstall_warn) printf 'System is already installed.' ;;
      reinstall_hint) printf 'Use option 3 to update or option 1 only to reinstall from scratch.' ;;
      reinstall_confirm) printf "Type 'full' to confirm full reinstallation (Enter cancels): " ;;
      reinstall_cancel) printf 'Reinstallation cancelled.' ;;
      invalid_opt) printf 'Invalid option:' ;;
      use_1_5) printf 'Use 1-5 or 0 to exit.' ;;
      info_hdr) printf 'Server details' ;;
      tab1) printf 'General & Ops' ;;
      tab2) printf 'NATS & Realtime' ;;
      tab3) printf 'Security, TLS & Auth' ;;
      tab4) printf 'Remote Access & Debug' ;;
      tab5) printf 'Storage & Web Push' ;;
      empty_sec) printf '(no keys in this section)' ;;
      nav_next) printf 'Next' ;;
      nav_prev) printf 'Previous' ;;
      nav_sec) printf 'Section' ;;
      nav_back) printf 'Back to menu' ;;
      nav_prompt) printf 'Navigation [n]: ' ;;
      missing) printf 'missing' ;;
      *) printf '%s' "$key" ;;
    esac
  else
    case "$key" in
      server) printf 'Servidor' ;;
      disk) printf 'Disco' ;;
      versions) printf 'Versoes' ;;
      services) printf 'Servicos' ;;
      tip) printf 'Dica' ;;
      locked) printf '[travada]' ;;
      not_installed) printf 'nao instalado' ;;
      install_hint) printf 'Execute a opcao 1 para instalar a stack completa' ;;
      menu_intro) printf 'Escolha o que sera executado neste momento:' ;;
      opt1) printf 'Instalacao completa (API + portal web + Postgres + NATS + servicos)' ;;
      opt1_tag) printf '[ja instalado]' ;;
      opt2) printf 'Atualizar somente configuracao do NATS (inclui issuer/auth_callout)' ;;
      opt3_plain) printf 'Atualizar instalacao existente (repositorios + rebuild API/portal + restart servicos)' ;;
      opt3_locked) printf 'Atualizar instalacao existente (branch gravada:' ;;
      opt4) printf 'Ver dados do servidor (instalacao atual, usuario, chaves e certificados)' ;;
      opt5) printf 'Manutencao avancada (admin, MFA, TLS, limpeza, storage, Turnstile)' ;;
      opt0) printf 'Sair' ;;
      updated) printf 'Atualizado' ;;
      refresh_now) printf '[r] atualizar agora' ;;
      option_prompt) printf 'Opcao' ;;
      reinstall_warn) printf 'Sistema ja instalado.' ;;
      reinstall_hint) printf 'Use a opcao 3 para atualizar ou a opcao 1 apenas se quiser reinstalar do zero.' ;;
      reinstall_confirm) printf "Digite 'full' para confirmar a reinstalacao completa (Enter cancela): " ;;
      reinstall_cancel) printf 'Reinstalacao cancelada.' ;;
      invalid_opt) printf 'Opcao invalida:' ;;
      use_1_5) printf 'Use 1-5 ou 0 para sair.' ;;
      info_hdr) printf 'Dados do servidor' ;;
      tab1) printf 'Geral & Operacao' ;;
      tab2) printf 'NATS & Realtime' ;;
      tab3) printf 'Seguranca, TLS & Auth' ;;
      tab4) printf 'Acesso Remoto & Debug' ;;
      tab5) printf 'Storage & Web Push' ;;
      empty_sec) printf '(nenhuma chave nesta secao)' ;;
      nav_next) printf 'Proxima' ;;
      nav_prev) printf 'Anterior' ;;
      nav_sec) printf 'Secao' ;;
      nav_back) printf 'Voltar ao menu' ;;
      nav_prompt) printf 'Navegacao [n]: ' ;;
      missing) printf 'ausente' ;;
      *) printf '%s' "$key" ;;
    esac
  fi
}

bootstrap_header() {
  local title="$1"
  local step_label="${2:-}"
  local heavy_line="========================================"
  local thin_line="----------------------------------------"
  if [[ -t 2 && "${LC_ALL:-${LANG:-}}" =~ [Uu][Tt][Ff]-?8 ]]; then
    heavy_line="════════════════════════════════════════════════════════════"
    thin_line="────────────────────────────────────────────────────────────"
  fi

  bootstrap_clear_screen
  printf '%s%s%s\n' "$BS_CYAN" "$heavy_line" "$BS_RESET" >&2
  if [[ -n "$step_label" ]]; then
    printf ' %sDiscovery RMM%s %s· Etapa %s%s\n' "$BS_BOLD" "$BS_RESET" "$BS_DIM" "$step_label" "$BS_RESET" >&2
  else
    printf ' %sDiscovery RMM%s %s· Assistente%s\n' "$BS_BOLD" "$BS_RESET" "$BS_DIM" "$BS_RESET" >&2
  fi
  printf '%s%s%s\n' "$BS_DIM" "$thin_line" "$BS_RESET" >&2
  printf ' %s%s%s\n' "$BS_BOLD" "$title" "$BS_RESET" >&2
  printf '%s%s%s\n' "$BS_DIM" "$thin_line" "$BS_RESET" >&2
}

_bootstrap_is_installed() {
  if [[ "$EUID" -eq 0 ]]; then
    [[ -f /etc/discovery-api/discovery.env && -e /etc/systemd/system/discovery-api.service ]]
    return $?
  fi
  sudo -n test -f /etc/discovery-api/discovery.env 2>/dev/null \
    && sudo -n test -e /etc/systemd/system/discovery-api.service 2>/dev/null
}

_bootstrap_read_installed_branch() {
  local env_file="/etc/discovery-api/discovery.env"
  local detected=""
  local can_read=0
  if [[ "$EUID" -eq 0 && -f "$env_file" ]]; then
    can_read=1
  elif sudo -n test -f "$env_file" 2>/dev/null; then
    can_read=1
  fi
  if [[ "$can_read" -eq 1 ]]; then
    if [[ "$EUID" -eq 0 ]]; then
      detected="$(awk -F= '/^DISCOVERY_GIT_BRANCH=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
      [[ -z "$detected" ]] && detected="$(awk -F= '/^DISCOVERY_RELEASE_CHANNEL=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
    else
      detected="$(sudo -n awk -F= '/^DISCOVERY_GIT_BRANCH=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
      [[ -z "$detected" ]] && detected="$(sudo -n awk -F= '/^DISCOVERY_RELEASE_CHANNEL=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
    fi
    detected="$(printf '%s' "$detected" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  fi
  if [[ -z "$detected" ]]; then
    local api_source="/opt/discovery-api/source"
    if [[ "$EUID" -eq 0 && -d "$api_source/.git" ]]; then
      detected="$(git -C "$api_source" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    elif sudo -n -u discovery-api test -d "$api_source/.git" 2>/dev/null; then
      detected="$(sudo -n -u discovery-api git -C "$api_source" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    fi
    [[ "$detected" == "HEAD" ]] && detected=""
  fi
  printf '%s' "$detected"
}

_bootstrap_compact_bar() {
  local pct="${1:-0}"
  local width="${2:-8}"
  [[ "$pct" =~ ^[0-9]+$ ]] || pct=0
  (( pct > 100 )) && pct=100
  local filled=$(( (pct * width + 50) / 100 ))
  (( filled > width )) && filled=$width
  local empty=$(( width - filled ))
  local fill_ch="#" empty_ch="-" bar_color="$BS_GREEN"
  if _bootstrap_is_utf8; then
    fill_ch="█"
    empty_ch="░"
  fi
  if (( pct >= 85 )); then
    bar_color="$BS_RED"
  elif (( pct >= 70 )); then
    bar_color="$BS_YELLOW"
  fi
  local f_str="" e_str="" i
  for (( i = 0; i < filled; i++ )); do f_str+="$fill_ch"; done
  for (( i = 0; i < empty; i++ )); do e_str+="$empty_ch"; done
  printf '%s[%s%s%s%s%s]%s' "$BS_DIM" "$BS_RESET" "${bar_color}${f_str}${BS_RESET}" "${BS_DIM}${e_str}" "$BS_RESET" "$BS_DIM" "$BS_RESET"
}

_bootstrap_logo_lines() {
  local c_or="" c_co="" c_pk="" c_mg="" c_cy="" c_bl="" c_vi="" rst=""
  case "${BS_COLOR_MODE:-none}" in
    truecolor)
      c_or=$'\033[38;2;255;160;26m'
      c_co=$'\033[38;2;255;98;106m'
      c_pk=$'\033[38;2;255;46;147m'
      c_mg=$'\033[38;2;225;29;116m'
      c_cy=$'\033[38;2;0;229;255m'
      c_bl=$'\033[38;2;43;155;255m'
      c_vi=$'\033[38;2;139;47;201m'
      rst="$BS_RESET"
      ;;
    256)
      c_or=$'\033[38;5;214m'
      c_co=$'\033[38;5;204m'
      c_pk=$'\033[38;5;198m'
      c_mg=$'\033[38;5;162m'
      c_cy=$'\033[38;5;51m'
      c_bl=$'\033[38;5;39m'
      c_vi=$'\033[38;5;98m'
      rst="$BS_RESET"
      ;;
    16)
      c_or="$BS_YELLOW"
      c_co="$BS_RED"
      c_pk="$BS_MAGENTA"
      c_mg="$BS_MAGENTA"
      c_cy="$BS_CYAN"
      c_bl="$BS_BLUE"
      c_vi="$BS_MAGENTA"
      rst="$BS_RESET"
      ;;
  esac

  if _bootstrap_is_utf8; then
    BS_LOGO_LINES=(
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
    BS_LOGO_LINES=(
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

_bootstrap_svc_state_badge() {
  local svc="$1"
  local state="${2:-unknown}"
  local dot_on="*" dot_mid="~" dot_off="o"
  if _bootstrap_is_utf8; then
    dot_on="●"; dot_mid="◐"; dot_off="○"
  fi
  local label="$svc"
  case "$svc" in
    discovery-api) label="api" ;;
    nats-server)   label="nats" ;;
    postgresql)    label="pg" ;;
    redis-server)  label="redis" ;;
  esac
  case "$state" in
    active) printf '%s%s%s %s' "$BS_GREEN" "$dot_on" "$BS_RESET" "$label" ;;
    activating|reloading) printf '%s%s%s %s' "$BS_YELLOW" "$dot_mid" "$BS_RESET" "$label" ;;
    *) printf '%s%s%s %s' "$BS_RED" "$dot_off" "$BS_RESET" "$label" ;;
  esac
}

bootstrap_render_status_panel() {
  local installed="${1:-0}"
  local host_name os_pretty kernel_rel arch_name uptime_str cores ip_addr
  host_name="$(hostname -s 2>/dev/null || uname -n 2>/dev/null || echo servidor)"
  os_pretty="Linux"
  [[ -f /etc/os-release ]] && os_pretty="$(awk -F= '/^PRETTY_NAME=/{gsub(/^"|"$/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null || echo Linux)"
  kernel_rel="$(uname -r 2>/dev/null || echo n/d)"
  arch_name="$(detect_system_architecture)"
  local secs_raw=""
  secs_raw="$(awk '{print int($1)}' /proc/uptime 2>/dev/null || true)"
  uptime_str="n/d"
  if [[ "$secs_raw" =~ ^[0-9]+$ ]]; then
    local d=$(( secs_raw / 86400 )) h=$(( (secs_raw % 86400) / 3600 )) m=$(( (secs_raw % 3600) / 60 ))
    if (( d > 0 )); then uptime_str="${d}d ${h}h ${m}m"
    elif (( h > 0 )); then uptime_str="${h}h ${m}m"
    else uptime_str="${m}m"
    fi
  fi
  cores="$(nproc 2>/dev/null || echo '?')"
  ip_addr=""
  command -v ip >/dev/null 2>&1 && ip_addr="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}' || true)"
  [[ -z "$ip_addr" ]] && command -v hostname >/dev/null 2>&1 && ip_addr="$(hostname -I 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i !~ /^127\./) {print $i; exit}}' || true)"

  local ram_vals="n/d" ram_pct=0 ram_ok=0
  if [[ -r /proc/meminfo ]]; then
    local ram_raw
    ram_raw="$(awk '
      /^MemTotal:/ { t=$2 } /^MemAvailable:/ { a=$2 } /^MemFree:/ { f=$2 } /^Buffers:/ { b=$2 } /^Cached:/ { c=$2 }
      END { if (t<=0) exit; if (a<=0) a=f+b+c; u=t-a; printf "%.1fG / %.1fG|%d", u/1048576, t/1048576, int((u*100)/t+0.5) }' /proc/meminfo 2>/dev/null || true)"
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

  local disk_target="/opt" disk_vals="n/d" disk_pct=0 disk_ok=0 disk_raw=""
  [[ -d "$disk_target" ]] || disk_target="/"
  disk_raw="$(df -hP "$disk_target" 2>/dev/null | awk 'NR==2 {p=$(NF-1); gsub(/%/,"",p); print $(NF-3) " / " $(NF-4) "|" $(NF-2) "|" p}' || true)"
  if [[ -n "$disk_raw" ]]; then
    local d_used d_free
    IFS='|' read -r d_used d_free disk_pct <<< "$disk_raw"
    disk_vals="${disk_target} ${d_used} (${d_free})"
    disk_ok=1
  fi

  local thin="--------------------------------------------------------"
  _bootstrap_is_utf8 && thin="────────────────────────────────────────────────────────"

  local info_w=56
  local k_short="$kernel_rel"
  (( ${#k_short} > 26 )) && k_short="${k_short:0:25}~"
  local cpu_text
  cpu_text="$(printf '%s vCPU, load %s' "$cores" "$load_1m")"
  local ram_text="$ram_vals"
  local disk_text="$disk_vals"
  (( ${#disk_text} > 26 )) && disk_text="${disk_text:0:25}~"

  local cpu_bar ram_bar disk_bar
  cpu_bar="$(printf '%s %3d%%' "$(_bootstrap_compact_bar "$cpu_pct" 10)" "$cpu_pct")"
  local cpu_bar_w=17 ram_bar_w=17 disk_bar_w=17
  if [[ "$ram_ok" -eq 1 ]]; then
    ram_bar="$(printf '%s %3d%%' "$(_bootstrap_compact_bar "$ram_pct" 10)" "$ram_pct")"
  else
    ram_bar="${BS_DIM}n/d${BS_RESET}"; ram_bar_w=3
  fi
  if [[ "$disk_ok" -eq 1 ]]; then
    disk_bar="$(printf '%s %3d%%' "$(_bootstrap_compact_bar "$disk_pct" 10)" "$disk_pct")"
  else
    disk_bar="${BS_DIM}n/d${BS_RESET}"; disk_bar_w=3
  fi

  _bs_justified_row() {
    local lbl="$1" left="$2" right="$3" right_vis_w="$4"
    local avail=$(( info_w - 10 - ${#left} - right_vis_w ))
    (( avail < 2 )) && avail=2
    local gap=""
    printf -v gap '%*s' "$avail" ""
    printf '%s%-9s%s %s%s%s' "$BS_CYAN" "$lbl" "$BS_RESET" "$left" "$gap" "$right"
  }

  local uptime_right="Uptime  ${uptime_str}"
  local host_right="${host_name} (${os_pretty}, ${arch_name:-n/d})"
  (( ${#host_right} > 46 )) && host_right="${host_right:0:45}~"

  local -a info_lines=(
    "${BS_BOLD}Discovery RMM${BS_RESET} ${BS_DIM}· $(_bs_t server)${BS_RESET}"
    "${BS_DIM}${thin}${BS_RESET}"
    "$(printf '%s%-9s%s %s' "$BS_CYAN" "Host" "$BS_RESET" "$host_right")"
    "$(_bs_justified_row "Kernel" "$k_short" "${BS_CYAN}Uptime${BS_RESET}  ${uptime_str}" "${#uptime_right}")"
  )

  if [[ "$installed" -eq 1 ]]; then
    local branch api_commit="n/d" site_commit="n/d" svc_line="" cert_info="n/d"
    branch="$(_bootstrap_read_installed_branch)"
    local br_lock_lbl
    br_lock_lbl="$(_bs_t locked)"
    local br_plain="Branch  ${branch:-n/d} ${br_lock_lbl}"
    info_lines+=("$(_bs_justified_row "IP" "${ip_addr:-n/d}" "${BS_CYAN}Branch${BS_RESET}  ${branch:-n/d} ${BS_DIM}${br_lock_lbl}${BS_RESET}" "${#br_plain}")")
    info_lines+=("$(_bs_justified_row "CPU" "$cpu_text" "$cpu_bar" "$cpu_bar_w")")
    info_lines+=("$(_bs_justified_row "RAM" "$ram_text" "$ram_bar" "$ram_bar_w")")
    info_lines+=("$(_bs_justified_row "$(_bs_t disk)" "$disk_text" "$disk_bar" "$disk_bar_w")")
    if [[ "$EUID" -eq 0 && -d /opt/discovery-api/source/.git ]]; then
      api_commit="$(git -c safe.directory='*' -C /opt/discovery-api/source rev-parse --short HEAD 2>/dev/null || echo n/d)"
    elif sudo -n -u discovery-api test -d /opt/discovery-api/source/.git 2>/dev/null; then
      api_commit="$(sudo -n -u discovery-api git -C /opt/discovery-api/source rev-parse --short HEAD 2>/dev/null || echo n/d)"
    fi
    if [[ "$EUID" -eq 0 && -d /opt/discovery-site/source/.git ]]; then
      site_commit="$(git -c safe.directory='*' -C /opt/discovery-site/source rev-parse --short HEAD 2>/dev/null || echo n/d)"
    elif sudo -n -u discovery-api test -d /opt/discovery-site/source/.git 2>/dev/null; then
      site_commit="$(sudo -n -u discovery-api git -C /opt/discovery-site/source rev-parse --short HEAD 2>/dev/null || echo n/d)"
    fi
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
      svc_line+="$(_bootstrap_svc_state_badge "${svcs[$i]}" "${states[$i]:-unknown}") "
    done
    if command -v openssl >/dev/null 2>&1 && { [[ "$EUID" -eq 0 && -f /etc/discovery-api/certs/api-internal.crt ]] || sudo -n test -f /etc/discovery-api/certs/api-internal.crt 2>/dev/null; }; then
      local end_date end_epoch now_epoch days_left
      if [[ "$EUID" -eq 0 ]]; then
        end_date="$(openssl x509 -in /etc/discovery-api/certs/api-internal.crt -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
      else
        end_date="$(sudo -n openssl x509 -in /etc/discovery-api/certs/api-internal.crt -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
      fi
      if [[ -n "$end_date" ]]; then
        end_epoch="$(date -d "$end_date" +%s 2>/dev/null || true)"
        now_epoch="$(date +%s)"
        if [[ -n "$end_epoch" ]]; then
          days_left=$(( (end_epoch - now_epoch) / 86400 ))
          if (( days_left < 0 )); then cert_info="${BS_RED}EXP(${days_left}d)${BS_RESET}"
          elif (( days_left < 30 )); then cert_info="${BS_YELLOW}${days_left}d${BS_RESET}"
          else cert_info="${BS_GREEN}${days_left}d${BS_RESET}"
          fi
        fi
      fi
    fi
    info_lines+=("$(printf '%s%-9s%s API %s | Site %s | TLS %s' "$BS_CYAN" "$(_bs_t versions)" "$BS_RESET" "$api_commit" "$site_commit" "$cert_info")")
    info_lines+=("$(printf '%s%-9s%s %s' "$BS_CYAN" "$(_bs_t services)" "$BS_RESET" "$svc_line")")
  else
    local st_val
    st_val="$(_bs_t not_installed)"
    local st_plain="Status  ${st_val}"
    info_lines+=("$(_bs_justified_row "IP" "${ip_addr:-n/d}" "${BS_CYAN}Status${BS_RESET}  ${BS_YELLOW}${st_val}${BS_RESET}" "${#st_plain}")")
    info_lines+=("$(_bs_justified_row "CPU" "$cpu_text" "$cpu_bar" "$cpu_bar_w")")
    info_lines+=("$(_bs_justified_row "RAM" "$ram_text" "$ram_bar" "$ram_bar_w")")
    info_lines+=("$(_bs_justified_row "$(_bs_t disk)" "$disk_text" "$disk_bar" "$disk_bar_w")")
    info_lines+=("$(printf '%s%-9s%s %s%s%s' "$BS_CYAN" "$(_bs_t tip)" "$BS_RESET" "$BS_DIM" "$(_bs_t install_hint)" "$BS_RESET")")
  fi

  local cols
  cols="$(_bootstrap_term_cols)"
  if (( cols >= 80 )); then
    _bootstrap_logo_lines
    local max_lines="${#BS_LOGO_LINES[@]}"
    (( ${#info_lines[@]} > max_lines )) && max_lines="${#info_lines[@]}"
    local idx
    for (( idx = 0; idx < max_lines; idx++ )); do
      printf ' %s  %s\033[K\n' "${BS_LOGO_LINES[$idx]:-                }" "${info_lines[$idx]:-}" >&2
    done
  else
    local line
    for line in "${info_lines[@]}"; do
      printf ' %s\033[K\n' "$line" >&2
    done
  fi
  bootstrap_divider
}

choose_branch_interactive() {
  local current_mode="${1:-}"

  local detected_branch=""
  local detected_label=""
  local default_idx="2"

  if [[ "$current_mode" == "update" || "$current_mode" == "nats" ]]; then
    if run_privileged test -f /etc/discovery-api/discovery.env 2>/dev/null; then
      detected_branch="$(run_privileged awk -F= '/^DISCOVERY_GIT_BRANCH=/{sub("^[^=]*=",""); print; exit}' /etc/discovery-api/discovery.env 2>/dev/null || true)"
      if [[ -z "$detected_branch" ]]; then
        detected_branch="$(run_privileged awk -F= '/^DISCOVERY_RELEASE_CHANNEL=/{sub("^[^=]*=",""); print; exit}' /etc/discovery-api/discovery.env 2>/dev/null || true)"
      fi
      if [[ -z "$detected_branch" ]]; then
        local api_source="/opt/discovery-api/source"
        if run_privileged test -d "$api_source/.git" 2>/dev/null; then
          detected_branch="$(run_privileged git -C "$api_source" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
          [[ "$detected_branch" == "HEAD" ]] && detected_branch=""
        fi
      fi
    fi
    if [[ -n "$detected_branch" ]]; then
      detected_label="$detected_branch"
      case "$(printf '%s' "$detected_branch" | tr '[:upper:]' '[:lower:]')" in
        lts)     default_idx="1" ;;
        release) default_idx="2" ;;
        beta)    default_idx="3" ;;
        dev)     default_idx="4" ;;
        *)
          default_idx="5"
          detected_label="$detected_branch (custom)"
          ;;
      esac
    fi
  fi

  local menu_notice=""
  while true; do
    bootstrap_header "Canal/branch de instalacao" "2/2"
    echo "Selecione o canal/branch:" >&2
    printf '  %s1)%s lts     - suporte longo prazo\n' "$BS_BOLD" "$BS_RESET" >&2
    printf '  %s2)%s release - canal estavel\n' "$BS_BOLD" "$BS_RESET" >&2
    printf '  %s3)%s beta    - novidades em teste\n' "$BS_BOLD" "$BS_RESET" >&2
    printf '  %s4)%s dev     - desenvolvimento\n' "$BS_BOLD" "$BS_RESET" >&2
    printf '  %s5)%s custom  - informar branch manualmente\n' "$BS_BOLD" "$BS_RESET" >&2
    bootstrap_divider
    if [[ -n "$detected_branch" ]]; then
      printf ' %sBranch atual detectado:%s %s\n' "$BS_DIM" "$BS_RESET" "${detected_label}" >&2
      printf ' %sPressione Enter para manter ou digite nova opcao para alterar.%s\n' "$BS_DIM" "$BS_RESET" >&2
    else
      printf ' %sDica: digite o numero ou o nome (ex: release).%s\n' "$BS_DIM" "$BS_RESET" >&2
    fi
    printf ' %sDica: digite '\''voltar'\'' (ou '\''<'\'') para retornar ao modo de operacao. Padrao: [%s].%s\n' "$BS_DIM" "${default_idx}" "$BS_RESET" >&2
    if [[ -n "$menu_notice" ]]; then
      printf '\n%s%s%s\n' "$BS_YELLOW" "$menu_notice" "$BS_RESET" >&2
      menu_notice=""
    fi

    local selected_option=""
    read -r -p "Opcao [${default_idx}]: " selected_option || return "$BOOTSTRAP_BACK_RC"
    if is_bootstrap_back_input "$selected_option"; then
      return "$BOOTSTRAP_BACK_RC"
    fi
    selected_option="${selected_option:-$default_idx}"
    selected_option="$(printf '%s' "$selected_option" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

    case "$(printf '%s' "$selected_option" | tr '[:upper:]' '[:lower:]')" in
      1|lts)
        printf 'lts'
        return 0
        ;;
      2|release)
        printf 'release'
        return 0
        ;;
      3|beta)
        printf 'beta'
        return 0
        ;;
      4|dev)
        printf 'dev'
        return 0
        ;;
      5|custom)
        local custom_branch=""
        if [[ -n "$detected_branch" && "$default_idx" == "5" ]]; then
          read -r -p "Informe a branch custom [${detected_branch}]: " custom_branch || return "$BOOTSTRAP_BACK_RC"
          if is_bootstrap_back_input "$custom_branch"; then
            return "$BOOTSTRAP_BACK_RC"
          fi
          custom_branch="$(printf '%s' "${custom_branch:-$detected_branch}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        else
          read -r -p "Informe a branch custom: " custom_branch || return "$BOOTSTRAP_BACK_RC"
          if is_bootstrap_back_input "$custom_branch"; then
            return "$BOOTSTRAP_BACK_RC"
          fi
          custom_branch="$(printf '%s' "$custom_branch" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        fi
        if [[ -z "$custom_branch" ]]; then
          menu_notice="Branch custom nao informada. Tente novamente."
          continue
        fi
        if ! is_valid_branch_syntax "$custom_branch"; then
          menu_notice="Branch invalida: '$custom_branch'. Use letras, digitos, '.', '_', '/' ou '-'."
          continue
        fi
        printf '%s' "$(normalize_branch "$custom_branch")"
        return 0
        ;;
      *)
        menu_notice="Opcao invalida: '$selected_option'. Use 1-5, o nome da branch ou 'voltar'."
        ;;
    esac
  done
}

bootstrap_show_server_info_paginated() {
  local env_file="/etc/discovery-api/discovery.env"
  local can_read=0
  if [[ "$EUID" -eq 0 && -f "$env_file" ]]; then
    can_read=1
  elif run_privileged test -f "$env_file" 2>/dev/null; then
    can_read=1
  fi

  if [[ "$can_read" -ne 1 ]]; then
    bootstrap_header "Dados do servidor" "Info"
    echo "  Arquivo $env_file nao encontrado." >&2
    bootstrap_divider
    read -r -p "Pressione Enter para voltar ao menu..." _ || true
    return 0
  fi

  local -a page_titles=(
    "$(_bs_t tab1)"
    "$(_bs_t tab2)"
    "$(_bs_t tab3)"
    "$(_bs_t tab4)"
    "$(_bs_t tab5)"
  )
  local -a p1=() p2=() p3=() p4=() p5=()

  local line key val key_up is_secret formatted
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" != *=* ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    key_up="$(printf '%s' "$key" | tr '[:lower:]' '[:upper:]')"
    is_secret=0
    if [[ "$key_up" =~ PASSWORD|PASSWD|SEED|TOKEN|SECRET|EAB|HMAC|SIGNINGKEY|CONNECTIONSTRINGS|PRIVATEKEY|PRIVATE_KEY|ACCESS_KEY|ACCESSKEY|API_KEY|APIKEY|(^|_)PAT($|_) ]]; then
      is_secret=1
    fi
    if [[ "$is_secret" -eq 1 ]]; then
      val="********"
    elif [[ -z "$val" ]]; then
      val="(vazio)"
    fi
    formatted="$(printf '  %s%-38s%s %s' "$BS_CYAN" "$key" "$BS_RESET" "$val")"

    case "$key" in
      Nats__*|NATS_*|DISCOVERY_SITE_*)
        p2+=("$formatted") ;;
      Authentication__*|Security__*|TLS_*|ZEROSSL_*|LETSENCRYPT_*|TURNSTILE_*|AgentMtls__*|DISCOVERY_FIDO2_*|DISCOVERY_ADDITIONAL_*)
        p3+=("$formatted") ;;
      RemoteAccess__*|RemoteDebug__*)
        p4+=("$formatted") ;;
      ObjectStorage__*|DISCOVERY_OBJECT_STORAGE_*|Push__*)
        p5+=("$formatted") ;;
      *)
        p1+=("$formatted") ;;
    esac
  done < <(
    if [[ "$EUID" -eq 0 ]]; then
      cat "$env_file"
    else
      run_privileged cat "$env_file"
    fi
  )

  # Adiciona status dos arquivos de chaves e certificados na aba de Seguranca/TLS.
  local cert_item cert_lbl cert_path cert_st
  for cert_item in \
    "JWT public key|/etc/discovery-api/certs/jwt-public.pem" \
    "JWT private key|/etc/discovery-api/certs/jwt-private.pem" \
    "TLS cert|/etc/discovery-api/certs/api-internal.crt" \
    "TLS key|/etc/discovery-api/certs/api-internal.key"; do
    cert_lbl="${cert_item%%|*}"
    cert_path="${cert_item#*|}"
    if { [[ "$EUID" -eq 0 && -f "$cert_path" ]] || sudo -n test -f "$cert_path" 2>/dev/null; }; then
      cert_st="$cert_path"
    else
      cert_st="${BS_DIM}ausente${BS_RESET}"
    fi
    p3+=("$(printf '  %s%-38s%s %s' "$BS_CYAN" "$cert_lbl" "$BS_RESET" "$cert_st")")
  done

  local total_pages="${#page_titles[@]}"
  local page_idx=1
  while true; do
    bootstrap_header "$(_bs_t info_hdr) (${page_idx}/${total_pages}) — ${page_titles[$((page_idx - 1))]}" "Info ${page_idx}/${total_pages}"

    # Barra compacta de abas
    local tabs=" " t
    for (( t = 1; t <= total_pages; t++ )); do
      if (( t == page_idx )); then
        tabs+="${BS_BOLD}${BS_CYAN}[${t}] ${page_titles[$((t - 1))]}${BS_RESET}  "
      else
        tabs+="${BS_DIM}${t}) ${page_titles[$((t - 1))]}${BS_RESET}  "
      fi
    done
    printf '%s\n' "$tabs" >&2
    bootstrap_divider

    local -a current_lines=()
    case "$page_idx" in
      1) current_lines=("${p1[@]+"${p1[@]}"}") ;;
      2) current_lines=("${p2[@]+"${p2[@]}"}") ;;
      3) current_lines=("${p3[@]+"${p3[@]}"}") ;;
      4) current_lines=("${p4[@]+"${p4[@]}"}") ;;
      5) current_lines=("${p5[@]+"${p5[@]}"}") ;;
    esac

    if (( ${#current_lines[@]} == 0 )); then
      printf '  %s%s%s\n' "$BS_DIM" "$(_bs_t empty_sec)" "$BS_RESET" >&2
    else
      local entry
      for entry in "${current_lines[@]}"; do
        printf '%s\n' "$entry" >&2
      done
    fi

    bootstrap_divider
    printf '  %s[n/Enter]%s %s  %s[a]%s %s  %s[1-%d]%s %s  %s[0/v]%s %s\n' \
      "$BS_BOLD" "$BS_RESET" "$(_bs_t nav_next)" "$BS_BOLD" "$BS_RESET" "$(_bs_t nav_prev)" "$BS_BOLD" "$total_pages" "$BS_RESET" "$(_bs_t nav_sec)" "$BS_BOLD" "$BS_RESET" "$(_bs_t nav_back)" >&2
    local nav=""
    read -r -p "$(_bs_t nav_prompt)" nav || return 0
    nav="$(printf '%s' "${nav:-n}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    case "$nav" in
      0|v|voltar|back|q|sair) return 0 ;;
      n|next|p|prox)
        if (( page_idx < total_pages )); then page_idx=$((page_idx + 1)); else page_idx=1; fi ;;
      a|prev|ant)
        if (( page_idx > 1 )); then page_idx=$((page_idx - 1)); else page_idx="$total_pages"; fi ;;
      1|2|3|4|5)
        page_idx="$nav" ;;
      *) ;;
    esac
  done
}

choose_operation_mode_interactive() {
  local installed=0
  if _bootstrap_is_installed; then
    installed=1
  fi
  local locked_branch=""
  [[ "$installed" -eq 1 ]] && locked_branch="$(_bootstrap_read_installed_branch)"

  local default_option="1"
  [[ "$installed" -eq 1 ]] && default_option="3"

  local refresh_secs="${DISCOVERY_MENU_REFRESH_SECONDS:-5}"
  [[ "$refresh_secs" =~ ^[0-9]+$ ]] || refresh_secs=5
  local is_refresh=0
  local menu_notice=""
  while true; do
    if [[ "$is_refresh" -eq 1 && -t 2 && "${TERM:-dumb}" != "dumb" && -z "${DISCOVERY_NO_CLEAR:-}" ]]; then
      printf '\033[H' >&2
    else
      bootstrap_clear_screen
    fi
    is_refresh=0
    local heavy_line="========================================"
    if [[ -t 2 ]] && _bootstrap_is_utf8; then
      heavy_line="════════════════════════════════════════════════════════════════════════════"
    fi
    printf '%s%s%s\n' "$BS_CYAN" "$heavy_line" "$BS_RESET" >&2
    bootstrap_render_status_panel "$installed"
    echo "$(_bs_t menu_intro)" >&2
    if [[ "$installed" -eq 1 ]]; then
      printf '  %s1)%s %s %s%s%s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt1)" "$BS_YELLOW" "$(_bs_t opt1_tag)" "$BS_RESET" >&2
    else
      printf '  %s1)%s %s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt1)" >&2
    fi
    printf '  %s2)%s %s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt2)" >&2
    if [[ -n "$locked_branch" ]]; then
      printf '  %s3)%s %s %s%s%s)\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt3_locked)" "$BS_CYAN" "$locked_branch" "$BS_RESET" >&2
    else
      printf '  %s3)%s %s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt3_plain)" >&2
    fi
    printf '  %s4)%s %s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt4)" >&2
    printf '  %s5)%s %s\033[K\n' "$BS_BOLD" "$BS_RESET" "$(_bs_t opt5)" >&2
    printf '  %s0)%s %s\033[K\n' "$BS_DIM" "$BS_RESET" "$(_bs_t opt0)" >&2
    bootstrap_divider
    if (( refresh_secs > 0 )) && [[ -t 0 && -t 2 ]]; then
      printf ' %s%s %s  |  auto-refresh %ss  |  %s%s\033[K\n' "$BS_DIM" "$(_bs_t updated)" "$(date +%H:%M:%S)" "$refresh_secs" "$(_bs_t refresh_now)" "$BS_RESET" >&2
    fi
    if [[ -n "$menu_notice" ]]; then
      printf '%s%s%s\033[K\n' "$BS_YELLOW" "$menu_notice" "$BS_RESET" >&2
    fi

    local selected_option=""
    if (( refresh_secs > 0 )) && [[ -t 0 && -t 2 ]]; then
      local read_rc=0
      printf '%s [%s]: ' "$(_bs_t option_prompt)" "$default_option" >&2
      [[ "${TERM:-dumb}" != "dumb" && -z "${DISCOVERY_NO_CLEAR:-}" ]] && printf '\033[J' >&2
      IFS= read -r -t "$refresh_secs" selected_option || read_rc=$?
      if (( read_rc > 128 )); then
        is_refresh=1
        continue
      elif (( read_rc != 0 )); then
        echo >&2
        printf 'exit'
        return 0
      fi
      menu_notice=""
    else
      menu_notice=""
      read -r -p "$(_bs_t option_prompt) [${default_option}]: " selected_option || { echo >&2; printf 'exit'; return 0; }
    fi
    selected_option="${selected_option:-$default_option}"
    selected_option="$(printf '%s' "$selected_option" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

    case "$(printf '%s' "$selected_option" | tr '[:upper:]' '[:lower:]')" in
      r|refresh|atualizar)
        is_refresh=1
        continue
        ;;
      1|full|install|complete)
        if [[ "$installed" -eq 1 ]]; then
          printf '%sSistema ja instalado.%s Use a opcao 3 para atualizar ou a opcao 1 apenas se quiser reinstalar do zero.\n' "$BS_YELLOW" "$BS_RESET" >&2
          local confirm=""
          read -r -p "Digite 'full' para confirmar a reinstalacao completa (Enter cancela): " confirm || { menu_notice="Reinstalacao cancelada."; continue; }
          confirm="$(printf '%s' "${confirm:-}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
          case "$confirm" in
            full) printf 'full'; return ;;
            *) menu_notice="Reinstalacao cancelada." ;;
          esac
        else
          printf 'full'
          return
        fi
        ;;
      2|nats|nats-only|update-nats)
        printf 'nats'
        return
        ;;
      3|update|update-stack|rebuild|upgrade)
        printf 'update'
        return
        ;;
      4|info|server|dados)
        bootstrap_show_server_info_paginated
        ;;
      5|maintenance|advanced|manutencao)
        printf 'maintenance'
        return
        ;;
      0|sair|exit|quit)
        printf 'exit'
        return 0
        ;;
      *)
        menu_notice="Opcao invalida: '$selected_option'. Use 1-5 ou 0 para sair."
        ;;
    esac
  done
}

BOOTSTRAP_REPO_URL="${DISCOVERY_BOOTSTRAP_REPO_URL:-https://github.com/pedrostefanogv/DiscoveryRMM_Installer.git}"
INSTALLER_REF="${DISCOVERY_INSTALLER_REF:-main}"
APP_BRANCH="${DISCOVERY_BOOTSTRAP_BRANCH:-${DISCOVERY_RELEASE_CHANNEL:-${DISCOVERY_GIT_BRANCH:-release}}}"
BOOTSTRAP_WORKDIR=""
INSTALLER_RELATIVE_PATH="linux/install_discovery_server.sh"
BOOTSTRAP_INSTALL_MODE="${DISCOVERY_INSTALL_MODE:-${INSTALL_MODE:-}}"

INSTALLER_ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      BOOTSTRAP_INSTALL_MODE="${2:-}"
      [[ -n "$BOOTSTRAP_INSTALL_MODE" ]] || fail "Parametro --mode exige valor (full|nats|update|maintenance)"
      shift 2
      ;;
    --branch|-b)
      APP_BRANCH="${2:-}"
      [[ -n "$APP_BRANCH" ]] || fail "Parametro --branch exige valor"
      INITIAL_BRANCH_EXPLICIT=1
      shift 2
      ;;
    --installer-ref)
      INSTALLER_REF="${2:-}"
      [[ -n "$INSTALLER_REF" ]] || fail "Parametro --installer-ref exige valor"
      shift 2
      ;;
    --repo-url)
      BOOTSTRAP_REPO_URL="${2:-}"
      [[ -n "$BOOTSTRAP_REPO_URL" ]] || fail "Parametro --repo-url exige valor"
      shift 2
      ;;
    --lang|-l)
      DISCOVERY_INSTALLER_LANG="${2:-}"
      [[ -n "$DISCOVERY_INSTALLER_LANG" ]] || fail "Parametro --lang exige valor (en|pt|en-US|pt-BR)"
      shift 2
      ;;
    --workdir)
      BOOTSTRAP_WORKDIR="${2:-}"
      [[ -n "$BOOTSTRAP_WORKDIR" ]] || fail "Parametro --workdir exige valor"
      shift 2
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        INSTALLER_ARGS+=("$1")
        shift
      done
      ;;
    *)
      INSTALLER_ARGS+=("$1")
      shift
      ;;
  esac
done

ensure_bootstrap_dependencies

non_interactive=0
for arg in "${INSTALLER_ARGS[@]}"; do
  if [[ "$arg" == "--non-interactive" ]]; then
    non_interactive=1
    break
  fi
done

bootstrap_init_language

BASE_INSTALLER_ARGS=("${INSTALLER_ARGS[@]}")
INITIAL_MODE_EXPLICIT=0
[[ -n "$BOOTSTRAP_INSTALL_MODE" ]] && INITIAL_MODE_EXPLICIT=1
INITIAL_BRANCH_EXPLICIT="${INITIAL_BRANCH_EXPLICIT:-0}"
if [[ -n "${DISCOVERY_BOOTSTRAP_BRANCH:-}" || -n "${DISCOVERY_RELEASE_CHANNEL:-}" || -n "${DISCOVERY_GIT_BRANCH:-}" ]]; then
  INITIAL_BRANCH_EXPLICIT=1
fi
INITIAL_BOOTSTRAP_WORKDIR="$BOOTSTRAP_WORKDIR"
BOOTSTRAP_WORKDIR_CREATED=0

if [[ -n "$INITIAL_BOOTSTRAP_WORKDIR" ]]; then
  case "$INITIAL_BOOTSTRAP_WORKDIR" in
    /|/bin|/boot|/dev|/etc|/home|/lib|/lib64|/opt|/proc|/root|/run|/sbin|/sys|/tmp|/usr|/var)
      fail "--workdir invalido (diretorio protegido do sistema): $INITIAL_BOOTSTRAP_WORKDIR"
      ;;
  esac
  if [[ -e "$INITIAL_BOOTSTRAP_WORKDIR" ]] && [[ -n "$(ls -A "$INITIAL_BOOTSTRAP_WORKDIR" 2>/dev/null || true)" ]]; then
    fail "--workdir '$INITIAL_BOOTSTRAP_WORKDIR' ja existe e nao esta vazio. Informe um diretorio vazio ou novo."
  fi
fi

# Clona o ref do instalador com algumas tentativas (sem fallback silencioso).
clone_installer_ref_with_retry() {
  local ref="$1"
  local attempt
  for attempt in 1 2 3; do
    if [[ "${BOOTSTRAP_WORKDIR_CREATED:-0}" -eq 1 ]]; then
      rm -rf "$BOOTSTRAP_WORKDIR"
    elif [[ -d "$BOOTSTRAP_WORKDIR" ]]; then
      find "$BOOTSTRAP_WORKDIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
    fi
    mkdir -p "$BOOTSTRAP_WORKDIR"
    if git clone --depth 1 --branch "$ref" "$BOOTSTRAP_REPO_URL" "$BOOTSTRAP_WORKDIR" >/dev/null 2>&1; then
      return 0
    fi
    log "Falha ao clonar ref '$ref' do instalador (tentativa ${attempt}/3)"
    sleep "$attempt"
  done
  return 1
}

cleanup_bootstrap_workdir() {
  if [[ "${BOOTSTRAP_WORKDIR_CREATED:-0}" -eq 1 && -n "${BOOTSTRAP_WORKDIR:-}" && -d "$BOOTSTRAP_WORKDIR" ]]; then
    rm -rf "$BOOTSTRAP_WORKDIR"
  fi
}
trap cleanup_bootstrap_workdir EXIT INT TERM HUP

while true; do
  INSTALLER_ARGS=("${BASE_INSTALLER_ARGS[@]}")
  BOOTSTRAP_RETURN_TO_MENU=0
  if [[ "$INITIAL_MODE_EXPLICIT" -eq 0 && "$non_interactive" -eq 0 ]]; then
    BOOTSTRAP_RETURN_TO_MENU=1
  fi

  if [[ "$non_interactive" -eq 0 ]]; then
    while true; do
      if [[ -z "$BOOTSTRAP_INSTALL_MODE" ]]; then
        BOOTSTRAP_INSTALL_MODE="$(choose_operation_mode_interactive)"
      fi
      if [[ -z "$BOOTSTRAP_INSTALL_MODE" || "$BOOTSTRAP_INSTALL_MODE" == "exit" ]]; then
        exit 0
      fi
      if is_maintenance_mode "$BOOTSTRAP_INSTALL_MODE"; then
        break
      fi
      # Uma vez instalado, update/nats travam na branch gravada em discovery.env
      # (sem perguntar ao operador). Override apenas via --branch ou env var.
      if [[ "$BOOTSTRAP_INSTALL_MODE" == "update" || "$BOOTSTRAP_INSTALL_MODE" == "nats" ]]; then
        installed_branch_locked="$(_bootstrap_read_installed_branch)"
        if [[ "$INITIAL_BRANCH_EXPLICIT" -eq 1 ]]; then
          if [[ -n "$installed_branch_locked" && "$APP_BRANCH" != "$installed_branch_locked" ]]; then
            warn "Override explicito de branch: '${APP_BRANCH}' (instalada em discovery.env: '${installed_branch_locked}')."
          fi
          break
        fi
        if [[ -n "$installed_branch_locked" ]]; then
          APP_BRANCH="$installed_branch_locked"
          break
        fi
      fi
      if [[ "$INITIAL_BRANCH_EXPLICIT" -eq 1 ]]; then
        break
      fi
      branch_rc=0
      chosen_branch="$(choose_branch_interactive "$BOOTSTRAP_INSTALL_MODE")" || branch_rc=$?
      if [[ "$branch_rc" -eq "$BOOTSTRAP_BACK_RC" ]]; then
        if [[ "$INITIAL_MODE_EXPLICIT" -eq 0 ]]; then
          BOOTSTRAP_INSTALL_MODE=""
          continue
        fi
        echo "Modo de operacao fixado via --mode; nao e possivel voltar ao menu anterior." >&2
        continue
      fi
      if [[ "$branch_rc" -ne 0 ]]; then
        exit "$branch_rc"
      fi
      APP_BRANCH="$chosen_branch"
      break
    done
  fi

  if is_maintenance_mode "$BOOTSTRAP_INSTALL_MODE" && [[ -n "${LOCAL_INSTALLER_PATH:-}" && -f "$LOCAL_INSTALLER_PATH" ]]; then
    if installer_supports_maintenance "$LOCAL_INSTALLER_PATH"; then
      log "Modo maintenance: usando instalador local em $LOCAL_INSTALLER_PATH"
      inst_rc=0
      exec_installer "$LOCAL_INSTALLER_PATH" --mode "$BOOTSTRAP_INSTALL_MODE" "${INSTALLER_ARGS[@]}" || inst_rc=$?
      if [[ "$inst_rc" -eq "$BOOTSTRAP_BACK_RC" && "$non_interactive" -eq 0 ]]; then
        [[ "$INITIAL_MODE_EXPLICIT" -eq 0 ]] && BOOTSTRAP_INSTALL_MODE=""
        continue
      fi
      exit "$inst_rc"
    fi
    warn "Instalador local nao possui suporte ao modo maintenance; tentando clone remoto."
  fi

  if [[ -n "$BOOTSTRAP_INSTALL_MODE" ]]; then
    INSTALLER_ARGS=(--mode "$BOOTSTRAP_INSTALL_MODE" "${INSTALLER_ARGS[@]}")
  fi

  is_valid_branch_syntax "$INSTALLER_REF" || fail "Ref do instalador invalida: $INSTALLER_REF"
  APP_BRANCH="$(normalize_branch "$APP_BRANCH")"

  if [[ -z "${DISCOVERY_DOTNET_RUNTIME:-}" ]]; then
    local_arch="$(detect_system_architecture)"
    if DISCOVERY_DOTNET_RUNTIME="$(map_arch_to_dotnet_runtime "$local_arch")"; then
      log "Runtime .NET detectado para o host: $DISCOVERY_DOTNET_RUNTIME ($local_arch)"
    else
      DISCOVERY_DOTNET_RUNTIME="linux-x64"
      warn "Arquitetura nao mapeada (${local_arch:-desconhecida}); usando runtime padrao linux-x64"
    fi
  fi

  if [[ -z "$BOOTSTRAP_WORKDIR" ]]; then
    BOOTSTRAP_WORKDIR="$(mktemp -d /tmp/discovery-bootstrap.XXXXXX)"
    BOOTSTRAP_WORKDIR_CREATED=1
  fi

  INSTALLER_PATH="$BOOTSTRAP_WORKDIR/$INSTALLER_RELATIVE_PATH"
  # Reutiliza o clone na mesma sessao do menu (evita re-clonar do GitHub a cada retorno).
  if [[ ! -f "$INSTALLER_PATH" ]]; then
    log "Clonando instalador '$INSTALLER_REF' de $BOOTSTRAP_REPO_URL"
    if ! clone_installer_ref_with_retry "$INSTALLER_REF"; then
      fail "Nao foi possivel clonar o ref '$INSTALLER_REF' de $BOOTSTRAP_REPO_URL apos 3 tentativas."
    fi
  fi

  [[ -f "$INSTALLER_PATH" ]] || fail "Instalador ausente no ref '$INSTALLER_REF' ($INSTALLER_RELATIVE_PATH)"

  if is_maintenance_mode "$BOOTSTRAP_INSTALL_MODE" && ! installer_supports_maintenance "$INSTALLER_PATH"; then
    fail "O ref '$INSTALLER_REF' do instalador nao possui suporte ao modo maintenance. Informe --installer-ref <ref> ou execute ./linux/install_discovery_server.sh --mode maintenance em um checkout atualizado."
  fi

  # Quando executado como root, o instalador reexecuta como usuario instalador
  # (bootstrap_root_execution). O checkout temporario (mktemp -d) nasce 0700 do
  # root; sem liberar a leitura, o usuario instalador nao consegue carregar o
  # instalador nem os libs.
  if [[ "$EUID" -eq 0 && "${BOOTSTRAP_WORKDIR_CREATED:-0}" -eq 1 && -n "$BOOTSTRAP_WORKDIR" && -d "$BOOTSTRAP_WORKDIR" ]]; then
    chmod a+rx "$BOOTSTRAP_WORKDIR" 2>/dev/null || true
    chmod -R a+rX "$BOOTSTRAP_WORKDIR" 2>/dev/null || true
  fi

  inst_rc=0
  exec_installer "$INSTALLER_PATH" "${INSTALLER_ARGS[@]}" || inst_rc=$?
  if [[ "$inst_rc" -eq "$BOOTSTRAP_BACK_RC" && "$non_interactive" -eq 0 ]]; then
    [[ "$INITIAL_MODE_EXPLICIT" -eq 0 ]] && BOOTSTRAP_INSTALL_MODE=""
    continue
  fi
  exit "$inst_rc"
done
