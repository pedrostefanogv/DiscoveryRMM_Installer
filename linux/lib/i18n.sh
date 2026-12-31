# Discovery RMM installer – internationalization (i18n) loader
# Supports: pt-BR (default for non-interactive backwards compatibility), en-US
# Sourced by install_discovery_server.sh after common.sh.

declare -gA I18N=()
DISCOVERY_INSTALLER_LANG="${DISCOVERY_INSTALLER_LANG:-}"

normalize_installer_lang() {
  local raw="${1:-}"
  raw="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$raw" in
    1|en|en-us|en_us|english|ingles) printf 'en-US' ;;
    2|pt|pt-br|pt_br|portugues|portuguese) printf 'pt-BR' ;;
    *) return 1 ;;
  esac
}

_installer_lang_pref_file() {
  printf '%s/discovery-installer/lang' "${XDG_CONFIG_HOME:-${HOME:-/tmp}/.config}"
}

save_installer_lang_pref() {
  local lang="${1:-${DISCOVERY_INSTALLER_LANG:-pt-BR}}"
  local pref_file dir_path
  pref_file="$(_installer_lang_pref_file)"
  dir_path="$(dirname "$pref_file")"
  mkdir -p "$dir_path" 2>/dev/null || return 0
  chmod 700 "$dir_path" 2>/dev/null || true
  printf '%s\n' "$lang" > "$pref_file" 2>/dev/null || true
  chmod 600 "$pref_file" 2>/dev/null || true
}

detect_saved_installer_lang() {
  local found=""
  local env_file="${DISCOVERY_ENV_FILE:-/etc/discovery-api/discovery.env}"
  if [[ "${EUID}" -eq 0 && -f "$env_file" ]]; then
    found="$(awk -F= '/^DISCOVERY_INSTALLER_LANG=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
  elif sudo -n test -f "$env_file" 2>/dev/null; then
    found="$(sudo -n awk -F= '/^DISCOVERY_INSTALLER_LANG=/{sub("^[^=]*=",""); print; exit}' "$env_file" 2>/dev/null || true)"
  fi
  found="$(printf '%s' "$found" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  if [[ -n "$found" ]] && found="$(normalize_installer_lang "$found")"; then
    printf '%s' "$found"
    return 0
  fi

  local pref_file
  pref_file="$(_installer_lang_pref_file)"
  if [[ -f "$pref_file" ]]; then
    found="$(head -n 1 "$pref_file" 2>/dev/null | tr -d '\r' || true)"
    if [[ -n "$found" ]] && found="$(normalize_installer_lang "$found")"; then
      printf '%s' "$found"
      return 0
    fi
  fi
  return 1
}

render_discovery_ascii_banner() {
  local fd="${1:-1}"
  local c1="${UI_CYAN:-}" cb="${UI_BOLD:-}" cr="${UI_RESET:-}"
  {
    printf '%s%s' "$cb" "$c1"
    cat <<'BANNER_EOF'
  _____  _                                     _____  __  __ __  __
 |  __ \(_)                                   |  __ \|  \/  |  \/  |
 | |  | |_ ___  ___ _____   _____ _ __ _   _  | |__) | \  / | \  / |
 | |  | | / __|/ __/ _ \ \ / / _ \ '__| | | | |  _  /| |\/| | |\/| |
 | |__| | \__ \ (_| (_) \ V /  __/ |  | |_| | | | \ \| |  | | |  | |
 |_____/|_|___/\___\___/ \_/ \___|_|   \__, | |_|  \_\_|  |_|_|  |_|
                                        __/ |
                                       |___/
BANNER_EOF
    printf '%s\n' "$cr"
  } >&"$fd"
}

load_installer_lang_catalog() {
  local lang="${1:-${DISCOVERY_INSTALLER_LANG:-pt-BR}}"
  local normalized=""
  if normalized="$(normalize_installer_lang "$lang")"; then
    DISCOVERY_INSTALLER_LANG="$normalized"
  else
    DISCOVERY_INSTALLER_LANG="pt-BR"
  fi
  export DISCOVERY_INSTALLER_LANG

  local i18n_dir="${LIB_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}/i18n"
  local catalog="${i18n_dir}/${DISCOVERY_INSTALLER_LANG}.sh"
  I18N=()
  if [[ -f "$catalog" ]]; then
    # shellcheck disable=SC1090
    source "$catalog"
  elif [[ -f "${i18n_dir}/pt-BR.sh" ]]; then
    # shellcheck disable=SC1090
    source "${i18n_dir}/pt-BR.sh"
  fi
}

init_installer_language() {
  local resolved=""
  if [[ -n "${DISCOVERY_INSTALLER_LANG:-}" ]]; then
    if resolved="$(normalize_installer_lang "$DISCOVERY_INSTALLER_LANG")"; then
      load_installer_lang_catalog "$resolved"
      return 0
    fi
  fi

  if resolved="$(detect_saved_installer_lang)"; then
    load_installer_lang_catalog "$resolved"
    return 0
  fi

  if [[ "${NON_INTERACTIVE:-0}" -eq 1 || ! -t 0 || ! -t 1 ]]; then
    load_installer_lang_catalog "pt-BR"
    return 0
  fi

  local notice="" choice=""
  while true; do
    ui_clear_screen 1
    render_discovery_ascii_banner 1
    ui_divider 1
    printf ' %sSelect installer language / Selecione o idioma do assistente%s\n' "$UI_BOLD" "$UI_RESET"
    ui_divider 1
    printf '  %s1)%s English (en-US)\n' "$UI_BOLD" "$UI_RESET"
    printf '  %s2)%s Portugues (pt-BR)\n' "$UI_BOLD" "$UI_RESET"
    ui_divider 1
    if [[ -n "$notice" ]]; then
      printf '%s%s%s\n' "$UI_YELLOW" "$notice" "$UI_RESET"
      notice=""
    fi
    if ! safe_read "Option / Opcao [1]: " choice; then
      load_installer_lang_catalog "pt-BR"
      return 0
    fi
    choice="${choice:-1}"
    if resolved="$(normalize_installer_lang "$choice")"; then
      save_installer_lang_pref "$resolved"
      load_installer_lang_catalog "$resolved"
      return 0
    fi
    notice="Invalid option / Opcao invalida: '$choice' (1 = English, 2 = Portugues)."
  done
}

# Translate key with optional printf arguments: t "key" [arg1 arg2 ...]
t() {
  local key="$1"
  shift
  local fmt="${I18N[$key]:-$key}"
  if (( $# > 0 )); then
    # shellcheck disable=SC2059
    printf "$fmt" "$@"
  else
    printf '%s' "$fmt"
  fi
}

# Load default catalog immediately on source so t() always resolves safely.
load_installer_lang_catalog "${DISCOVERY_INSTALLER_LANG:-pt-BR}"
