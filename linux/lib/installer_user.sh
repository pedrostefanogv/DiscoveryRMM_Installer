# Discovery RMM installer – bootstrap do usuario instalador (com sudo)
#
# Quando o instalador roda como root, a instalacao inteira (arquivos, chaves e
# servicos) fica presa ao root. Para evitar isso, criamos ou reutilizamos um
# usuario comum com sudo e reexecutamos o instalador como esse usuario, usando
# SUDO_ASKPASS para que as chamadas sudo nao fiquem esperando senha no terminal.
#
# Requer: common.sh (log, warn, fail, wizard_header, wizard_step_label,
# generate_random_password, require_cmd) e as variaveis SCRIPT_PATH e
# ORIGINAL_ARGS definidas pelo entrypoint (install_discovery_server.sh).

is_valid_installer_user_name() {
  local user_name="${1:-}"
  [[ "$user_name" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || return 1
  case "$user_name" in
    root|discovery-api|postgres|nats|rustfs|www-data|nobody|daemon|syslog|sync|bin|sys)
      return 1 ;;
    systemd-*)
      return 1 ;;
  esac
  if id -u "$user_name" >/dev/null 2>&1; then
    local uid shell_path
    uid="$(id -u "$user_name" 2>/dev/null || echo 0)"
    shell_path="$(getent passwd "$user_name" 2>/dev/null | cut -d: -f7 || true)"
    if [[ "$uid" =~ ^[0-9]+$ ]] && (( uid < 1000 )); then
      return 1
    fi
    case "$shell_path" in
      */nologin|*/false) return 1 ;;
    esac
  fi
  return 0
}

validate_installer_user_name() {
  local user_name="${1:-}"
  if ! is_valid_installer_user_name "$user_name"; then
    fail "Nome de usuario invalido ou reservado: '${user_name}'. Use um usuario comum (uid >= 1000, nao use root nem contas de servico como discovery-api/postgres/nats)."
  fi
}

validate_installer_user_password() {
  local user_password="${1:-}"
  (( ${#user_password} >= 8 )) || fail "Senha do usuario instalador precisa ter pelo menos 8 caracteres."
  (( ${#user_password} <= 128 )) || fail "Senha do usuario instalador muito longa (max 128 caracteres)."
  [[ "$user_password" != *:* ]] || fail "Senha do usuario instalador nao pode conter ':' (quebra o chpasswd)."
  [[ ! "$user_password" =~ [[:cntrl:]] ]] || fail "Senha do usuario instalador nao pode conter caracteres de controle."
}

prompt_installer_user_name() {
  DISCOVERY_INSTALL_USER="${DISCOVERY_INSTALL_USER:-discovery}"

  if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    validate_installer_user_name "$DISCOVERY_INSTALL_USER"
    return 0
  fi

  local input=""
  while true; do
    safe_read "Nome do usuario instalador (com sudo) [$DISCOVERY_INSTALL_USER]: " input || return $?
    if is_wizard_back_input "$input"; then
      return "${WIZARD_BACK_RC:-10}"
    fi
    input="${input:-$DISCOVERY_INSTALL_USER}"
    input="${input#"${input%%[![:space:]]*}"}"
    input="${input%"${input##*[![:space:]]}"}"
    if is_valid_installer_user_name "$input"; then
      DISCOVERY_INSTALL_USER="$input"
      return 0
    fi
    echo "Nome invalido ou reservado: use minusculas, digitos, '_' e '-' (nao use root nem contas de servico). Tente novamente (ou digite 'voltar')." >&2
  done
}

# Senha do usuario instalador — obrigatoria, porque e a senha do sudo dele.
#   - Enter em branco: gera uma senha forte e mostra uma unica vez (nunca aborta).
#   - Senha informada: pede confirmacao e repete se estiver curta ou divergente.
prompt_installer_user_password() {
  if [[ -n "${DISCOVERY_INSTALL_USER_PASSWORD:-}" && "${WIZARD_REPROMPT:-0}" -eq 0 ]]; then
    validate_installer_user_password "$DISCOVERY_INSTALL_USER_PASSWORD"
    DISCOVERY_INSTALL_USER_PASSWORD_AUTO="${DISCOVERY_INSTALL_USER_PASSWORD_AUTO:-0}"
    return 0
  fi

  if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ -n "${DISCOVERY_INSTALL_USER_PASSWORD:-}" ]]; then
      validate_installer_user_password "$DISCOVERY_INSTALL_USER_PASSWORD"
      DISCOVERY_INSTALL_USER_PASSWORD_AUTO="${DISCOVERY_INSTALL_USER_PASSWORD_AUTO:-0}"
      return 0
    fi
    fail "Variavel obrigatoria ausente para modo nao interativo: DISCOVERY_INSTALL_USER_PASSWORD"
  fi

  local input="" confirm=""
  while true; do
    read -r -s -p "Senha do usuario instalador (obrigatoria; Enter = gerar senha forte): " input
    printf '\n'
    if is_wizard_back_input "$input"; then
      return "${WIZARD_BACK_RC:-10}"
    fi

    if [[ -z "$input" ]]; then
      local generated
      generated="$(generate_random_password 24)"
      DISCOVERY_INSTALL_USER_PASSWORD="$generated"
      DISCOVERY_INSTALL_USER_PASSWORD_AUTO=1
      echo
      echo "Senha gerada para o usuario '${DISCOVERY_INSTALL_USER}':"
      echo "  ${generated}"
      echo "Anote agora: ela e a senha do sudo desse usuario e nao sera mostrada novamente."
      echo
      return 0
    fi

    if (( ${#input} < 8 )); then
      echo "Senha muito curta (minimo 8 caracteres). Tente novamente." >&2
      continue
    fi
    if (( ${#input} > 128 )); then
      echo "Senha muito longa (maximo 128 caracteres). Tente novamente." >&2
      continue
    fi
    if [[ "$input" == *:* || "$input" =~ [[:cntrl:]] ]]; then
      echo "Senha invalida: nao use ':' nem caracteres de controle. Tente novamente." >&2
      continue
    fi

    read -r -s -p "Confirme a senha do usuario instalador: " confirm
    printf '\n'
    if is_wizard_back_input "$confirm"; then
      return "${WIZARD_BACK_RC:-10}"
    fi
    if [[ "$input" != "$confirm" ]]; then
      echo "As senhas nao conferem. Tente novamente." >&2
      continue
    fi

    DISCOVERY_INSTALL_USER_PASSWORD="$input"
    DISCOVERY_INSTALL_USER_PASSWORD_AUTO=0
    return 0
  done
}

_is_non_full_installer_mode() {
  if [[ "${UPDATE_STACK_ONLY:-0}" -eq 1 || "${UPDATE_NATS_CONFIG_ONLY:-0}" -eq 1 || "${MAINTENANCE_MODE:-0}" -eq 1 ]]; then
    return 0
  fi
  local mode="${INSTALL_MODE:-${DISCOVERY_INSTALL_MODE:-}}"
  mode="$(printf '%s' "$mode" | tr '[:upper:]' '[:lower:]')"
  case "$mode" in
    update|update-stack|rebuild|upgrade|nats|nats-only|update-nats|maintenance|advanced|manutencao)
      return 0 ;;
  esac
  if declare -F is_discovery_installed >/dev/null 2>&1 && is_discovery_installed; then
    return 0
  fi
  return 1
}

_setup_temp_sudoers_dropin() {
  local user_name="$1"
  local dropin_file="$2"
  local old_umask
  old_umask="$(umask)"
  umask 077
  printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$user_name" > "$dropin_file"
  umask "$old_umask"
  chown root:root "$dropin_file"
  chmod 440 "$dropin_file"
  if command -v visudo >/dev/null 2>&1; then
    if ! visudo -cf "$dropin_file" >/dev/null 2>&1; then
      rm -f "$dropin_file" 2>/dev/null || true
      fail "Falha na validacao do sudoers temporario para '$user_name'."
    fi
  fi
}

ensure_installer_user_from_root() {
  local user_name="$1"
  local user_password="${2:-}"

  require_cmd useradd
  require_cmd usermod

  if ! getent group sudo >/dev/null 2>&1; then
    fail "Grupo sudo nao encontrado. O instalador espera Debian/Ubuntu com sudo."
  fi

  if id -u "$user_name" >/dev/null 2>&1; then
    if [[ -n "$user_password" ]]; then
      require_cmd chpasswd
      log "Usuario instalador '$user_name' ja existe; atualizando senha e garantindo o grupo sudo."
      printf '%s:%s\n' "$user_name" "$user_password" | chpasswd
    else
      log "Usuario instalador '$user_name' ja existe; preservando senha atual."
    fi
  else
    require_cmd chpasswd
    log "Criando usuario instalador '$user_name'."
    useradd --create-home --shell /bin/bash "$user_name"
    printf '%s:%s\n' "$user_name" "$user_password" | chpasswd
  fi

  if ! id -nG "$user_name" 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
    usermod -aG sudo "$user_name"
  fi
}

# O sudo reseta o ambiente ao trocar de usuario. Grava todas as variaveis
# relevantes do instalador em um arquivo temporario 0600 (suporta valores
# multilinhas e nao expoe segredos em /proc/*/cmdline).
write_root_bootstrap_env_file() {
  local out_file="$1"
  local var
  : > "$out_file"
  while IFS= read -r var; do
    case "$var" in
      DISCOVERY_ROOT_BOOTSTRAPPED|DISCOVERY_INSTALL_USER|DISCOVERY_INSTALL_USER_PASSWORD|DISCOVERY_INSTALL_USER_PASSWORD_AUTO|DISCOVERY_SUDO_ASKPASS_PASSWORD|DISCOVERY_BOOTSTRAP_ENV_FILE)
        continue ;;
      DISCOVERY_*|ACCESS_MODE|INTERNAL_API_HOST|EXTERNAL_API_HOST|GITHUB_PAT|GITHUB_TOKEN|POSTGRES_*|NATS_*|TLS_CERT_PROVIDER|ZEROSSL_*|LETSENCRYPT_*|CLOUDFLARE_TUNNEL_TOKEN|OPENAPI_*|TURNSTILE_*|REMOTE_SESSION_*|REMOTE_ACCESS_*|REMOTE_DEBUG_*|AGENT_MTLS_STRICT|NON_INTERACTIVE|NO_COLOR|PUSH_*)
        declare -p "$var" >> "$out_file" 2>/dev/null || true
        ;;
    esac
  done < <(compgen -v)
}

bootstrap_root_execution() {
  local reuse_existing_without_password=0
  local default_user="${DISCOVERY_INSTALL_USER:-discovery}"

  # Em servidores ja instalados ou modos update/nats/maintenance, se o usuario
  # instalador ja existir NAO pedimos senha e NAO rodamos chpasswd (evita
  # sobrescrever senha conhecida e travar acesso SSH/sudo).
  if [[ "${DISCOVERY_ROTATE_INSTALL_USER_PASSWORD:-0}" != "1" ]] \
     && _is_non_full_installer_mode \
     && is_valid_installer_user_name "$default_user" \
     && id -u "$default_user" >/dev/null 2>&1; then
    DISCOVERY_INSTALL_USER="$default_user"
    reuse_existing_without_password=1
  fi

  if [[ "$reuse_existing_without_password" -eq 1 ]]; then
    warn "Executando como root em servidor/modo existente: reutilizando '$DISCOVERY_INSTALL_USER' sem alterar senha."
    ensure_installer_user_from_root "$DISCOVERY_INSTALL_USER" ""
  else
    wizard_header "Usuario instalador (com sudo)" ""
    echo "Este usuario executa o instalador e as operacoes via sudo."
    echo "Se ja existir, sera reutilizado."
    echo
    warn "O instalador foi executado como root."
    warn "Para evitar uma instalacao presa ao root, sera criado ou usado um usuario comum com sudo para continuar."
    if [[ "${DISCOVERY_ROTATE_INSTALL_USER_PASSWORD:-0}" == "1" ]]; then
      warn "DISCOVERY_ROTATE_INSTALL_USER_PASSWORD=1: a senha de usuario existente sera ATUALIZADA."
    fi
    echo

    # Em automacao (--non-interactive) o usuario instalador e opt-in: sem a senha
    # definida, seguimos como root para nao quebrar scripts existentes.
    if [[ "${NON_INTERACTIVE:-0}" -eq 1 && -z "${DISCOVERY_INSTALL_USER_PASSWORD:-}" ]]; then
      warn "Modo --non-interactive sem DISCOVERY_INSTALL_USER_PASSWORD: seguindo como root (instalacao presa ao root). Defina a variavel para usar um usuario instalador."
      return 0
    fi

    if [[ "${NON_INTERACTIVE:-0}" -eq 0 ]]; then
      echo "Dica: digite 'voltar' (ou '<') para retornar a etapa anterior."
      echo
    fi

    local root_step=1 rc=0
    while (( root_step <= 2 )); do
      rc=0
      if (( root_step == 1 )); then
        prompt_installer_user_name || rc=$?
        if (( rc == ${WIZARD_BACK_RC:-10} )); then
          if [[ "${DISCOVERY_FROM_BOOTSTRAP:-0}" == "1" ]]; then
            exit "${WIZARD_BACK_RC:-10}"
          fi
          echo "Voce ja esta na primeira etapa (pressione Ctrl+C para cancelar)." >&2
          continue
        elif (( rc != 0 )); then
          return "$rc"
        fi
        # Se o usuario informado ja existe em instalacao existente (e nao pediu
        # rotacao), preserva a senha atual sem pedir nem rodar chpasswd.
        if [[ "${DISCOVERY_ROTATE_INSTALL_USER_PASSWORD:-0}" != "1" ]] \
           && _is_non_full_installer_mode \
           && id -u "$DISCOVERY_INSTALL_USER" >/dev/null 2>&1; then
          reuse_existing_without_password=1
          break
        fi
        root_step=2
      else
        prompt_installer_user_password || rc=$?
        if (( rc == ${WIZARD_BACK_RC:-10} )); then
          DISCOVERY_INSTALL_USER_PASSWORD=""
          root_step=1
          continue
        elif (( rc != 0 )); then
          return "$rc"
        fi
        root_step=3
      fi
    done

    if [[ "$reuse_existing_without_password" -eq 1 ]]; then
      warn "Usuario '$DISCOVERY_INSTALL_USER' ja existe; preservando senha atual."
      ensure_installer_user_from_root "$DISCOVERY_INSTALL_USER" ""
    else
      ensure_installer_user_from_root "$DISCOVERY_INSTALL_USER" "$DISCOVERY_INSTALL_USER_PASSWORD"
    fi
  fi

  # O instalador (e os libs que ele carrega) precisa ser legivel pelo usuario.
  if ! sudo -u "$DISCOVERY_INSTALL_USER" test -r "$SCRIPT_PATH"; then
    fail "O usuario '$DISCOVERY_INSTALL_USER' nao consegue ler '$SCRIPT_PATH'. Execute pelo bootstrap (ele libera o checkout temporario) ou torne o checkout legivel (chmod -R a+rX)."
  fi

  local old_umask; old_umask="$(umask)"
  umask 077
  local askpass_file="" env_export_file="" temp_config_file="" temp_sudoers_file=""
  env_export_file="$(mktemp /tmp/discovery-install-bootstrap-env.XXXXXX)"
  umask "$old_umask"

  cleanup_root_bootstrap_files() {
    rm -f "${askpass_file:-}" "${env_export_file:-}" "${temp_config_file:-}" "${temp_sudoers_file:-}" 2>/dev/null || true
  }
  trap cleanup_root_bootstrap_files EXIT INT TERM HUP

  if [[ "$reuse_existing_without_password" -eq 1 ]]; then
    if [[ ! -d /etc/sudoers.d ]]; then
      fail "Diretorio /etc/sudoers.d ausente; informe DISCOVERY_ROTATE_INSTALL_USER_PASSWORD=1 ou execute como '$DISCOVERY_INSTALL_USER'."
    fi
    temp_sudoers_file="/etc/sudoers.d/99-discovery-installer-tmp-$$"
    _setup_temp_sudoers_dropin "$DISCOVERY_INSTALL_USER" "$temp_sudoers_file"
  else
    umask 077
    askpass_file="$(mktemp /tmp/discovery-install-sudo-askpass.XXXXXX)"
    umask "$old_umask"
    # Embute a senha no script askpass 0700 (nunca exposta em /proc/*/cmdline)
    # usando escape POSIX-safe em aspas simples (compativel com dash /bin/sh).
    local pw_escaped="${DISCOVERY_INSTALL_USER_PASSWORD//\'/\'\\\'\'}"
    {
      printf '#!/usr/bin/env sh\n'
      printf "printf '%%s\\n' '%s'\n" "$pw_escaped"
    } > "$askpass_file"
    chown "$DISCOVERY_INSTALL_USER:$DISCOVERY_INSTALL_USER" "$askpass_file"
    chmod 700 "$askpass_file"
  fi

  write_root_bootstrap_env_file "$env_export_file"
  chown "$DISCOVERY_INSTALL_USER:$DISCOVERY_INSTALL_USER" "$env_export_file"
  chmod 600 "$env_export_file"

  local -a child_args=("${ORIGINAL_ARGS[@]}")
  if [[ -n "${CONFIG_FILE:-}" ]] && ! sudo -u "$DISCOVERY_INSTALL_USER" test -r "$CONFIG_FILE"; then
    umask 077
    temp_config_file="$(mktemp /tmp/discovery-install-config.XXXXXX)"
    umask "$old_umask"
    cp "$CONFIG_FILE" "$temp_config_file"
    chown "$DISCOVERY_INSTALL_USER:$DISCOVERY_INSTALL_USER" "$temp_config_file"
    chmod 600 "$temp_config_file"
    local i
    for (( i=0; i < ${#child_args[@]}; i++ )); do
      if [[ "${child_args[$i]}" == "--config" ]] && (( i + 1 < ${#child_args[@]} )); then
        child_args[$((i + 1))]="$temp_config_file"
        break
      fi
    done
  fi

  local -a child_cmd=(
    env
    DISCOVERY_ROOT_BOOTSTRAPPED=1
    DISCOVERY_INSTALL_USER="$DISCOVERY_INSTALL_USER"
    DISCOVERY_INSTALL_USER_PASSWORD_AUTO="${DISCOVERY_INSTALL_USER_PASSWORD_AUTO:-0}"
    DISCOVERY_BOOTSTRAP_ENV_FILE="$env_export_file"
    TERM="${TERM:-xterm-256color}"
  )
  [[ -n "${COLORTERM:-}" ]] && child_cmd+=(COLORTERM="${COLORTERM}")
  [[ -n "${DISCOVERY_COLOR_MODE:-}" ]] && child_cmd+=(DISCOVERY_COLOR_MODE="${DISCOVERY_COLOR_MODE}")
  [[ -n "${LANG:-}" ]] && child_cmd+=(LANG="${LANG}")
  [[ -n "${LC_ALL:-}" ]] && child_cmd+=(LC_ALL="${LC_ALL}")
  if [[ -n "$askpass_file" ]]; then
    child_cmd+=(SUDO_ASKPASS="$askpass_file")
  fi
  child_cmd+=(bash "$SCRIPT_PATH" "${child_args[@]}")

  log "Reexecutando instalador como '$DISCOVERY_INSTALL_USER'."
  cd /tmp 2>/dev/null || true
  set +e
  sudo -u "$DISCOVERY_INSTALL_USER" -H "${child_cmd[@]}"
  local exit_code=$?
  set -e

  cleanup_root_bootstrap_files
  trap - EXIT INT TERM
  exit "$exit_code"
}
