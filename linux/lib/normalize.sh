# Discovery RMM installer – normalization functions
# Requires: common.sh (fail, resolve_fido2_server_domain, normalize_host_without_scheme)

normalize_access_mode() {
  ACCESS_MODE="${ACCESS_MODE:-internal}"
  ACCESS_MODE="$(printf '%s' "$ACCESS_MODE" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$ACCESS_MODE" in
    1|internal) ACCESS_MODE="internal" ;;
    2|external) ACCESS_MODE="external" ;;
    3|hybrid)   ACCESS_MODE="hybrid"   ;;
    *) fail "ACCESS_MODE invalido: $ACCESS_MODE (use 1/2/3 ou internal/external/hybrid)" ;;
  esac
}

normalize_openapi_enabled() {
  local normalized
  normalized="$(printf '%s' "${OPENAPI_ENABLED:-0}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    1|true|yes|y|sim|s)       OPENAPI_ENABLED=1 ;;
    0|false|no|n|nao|"")      OPENAPI_ENABLED=0 ;;
    *) fail "OPENAPI_ENABLED invalido: ${OPENAPI_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac
}

normalize_openapi_scalar_enabled() {
  local normalized
  normalized="$(trim_lower "${OPENAPI_SCALAR_ENABLED:-${OPENAPI_ENABLED:-0}}")"
  case "$normalized" in
    1|true|yes|y|sim|s)       OPENAPI_SCALAR_ENABLED=1 ;;
    0|false|no|n|nao|"")      OPENAPI_SCALAR_ENABLED=0 ;;
    *) fail "OPENAPI_SCALAR_ENABLED invalido: ${OPENAPI_SCALAR_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac
}

normalize_turnstile_enabled() {
  local normalized
  normalized="$(printf '%s' "${TURNSTILE_ENABLED:-0}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    1|true|yes|y|sim|s)       TURNSTILE_ENABLED="1" ;;
    0|false|no|n|nao|"")      TURNSTILE_ENABLED="0" ;;
    *) fail "TURNSTILE_ENABLED invalido: ${TURNSTILE_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac
}

normalize_turnstile_settings() {
  normalize_turnstile_enabled

  TURNSTILE_SITE_KEY="$(printf '%s' "${TURNSTILE_SITE_KEY:-}" | tr -d '[:space:]')"
  TURNSTILE_SECRET_KEY="$(printf '%s' "${TURNSTILE_SECRET_KEY:-}" | tr -d '[:space:]')"
  TURNSTILE_ALLOWED_HOSTNAMES="$(printf '%s' "${TURNSTILE_ALLOWED_HOSTNAMES:-}" | tr -d '\r\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

  if [[ "$TURNSTILE_ENABLED" == "1" ]]; then
    [[ -n "$TURNSTILE_SITE_KEY" ]] || fail "TURNSTILE_SITE_KEY obrigatoria quando TURNSTILE_ENABLED=1."
    [[ -n "$TURNSTILE_SECRET_KEY" ]] || fail "TURNSTILE_SECRET_KEY obrigatoria quando TURNSTILE_ENABLED=1."
  fi
}

# O painel da Cloudflare entrega o token embutido em um comando. Extrai o token
# de um texto colado: comando com `--token <valor>`, comando com o token solto,
# ou o proprio token. Nao executa nada do texto colado.
extract_cloudflare_tunnel_token() {
  local raw="${1:-}"
  local token=""

  # 1) Formato explicito `--token <valor>` (com ou sem quotes).
  if [[ "$raw" =~ --token[=\ ]+\"?([A-Za-z0-9._=-]+)\"? ]]; then
    token="${BASH_REMATCH[1]}"
  fi

  # 2) Fallback: primeiro token no formato do Cloudflare (comeca com "eyJ").
  if [[ -z "$token" ]]; then
    token="$(printf '%s' "$raw" | grep -oE 'eyJ[A-Za-z0-9_.-]{20,}=*' | head -n 1 || true)"
  fi

  # 3) Ultimo recurso: primeira palavra nao vazia (token puro colado).
  if [[ -z "$token" ]]; then
    token="$(printf '%s' "$raw" | tr -s '[:space:]' '\n' | grep -v '^$' | head -n 1 || true)"
  fi

  token="${token%\"}"; token="${token#\"}"
  token="${token%\'}"; token="${token#\'}"
  printf '%s' "$token"
}

is_valid_cloudflare_tunnel_token() {
  local token="${1:-}"
  [[ "$token" =~ ^eyJ[A-Za-z0-9_.-]{20,}=*$ ]]
}

# Normaliza/revalida CLOUDFLARE_TUNNEL_TOKEN (aceita o comando colado do painel).
normalize_cloudflare_tunnel_token() {
  local raw="${CLOUDFLARE_TUNNEL_TOKEN:-}"
  CLOUDFLARE_TUNNEL_TOKEN="$(extract_cloudflare_tunnel_token "$raw")"
  if ! is_valid_cloudflare_tunnel_token "$CLOUDFLARE_TUNNEL_TOKEN"; then
    fail "CLOUDFLARE_TUNNEL_TOKEN invalido. Informe o token (comeca com 'eyJ') ou o comando do cloudflared que o contem."
  fi
}

normalize_zerossl_auto_renew_enabled() {
  local normalized
  normalized="$(printf '%s' "${ZEROSSL_AUTO_RENEW_ENABLED:-1}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    1|true|yes|y|sim|s)       ZEROSSL_AUTO_RENEW_ENABLED=1 ;;
    0|false|no|n|nao|"")      ZEROSSL_AUTO_RENEW_ENABLED=0 ;;
    *) fail "ZEROSSL_AUTO_RENEW_ENABLED invalido: ${ZEROSSL_AUTO_RENEW_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac
}

normalize_letsencrypt_auto_renew_enabled() {
  local normalized
  normalized="$(printf '%s' "${LETSENCRYPT_AUTO_RENEW_ENABLED:-1}" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized" in
    1|true|yes|y|sim|s)       LETSENCRYPT_AUTO_RENEW_ENABLED=1 ;;
    0|false|no|n|nao|"")      LETSENCRYPT_AUTO_RENEW_ENABLED=0 ;;
    *) fail "LETSENCRYPT_AUTO_RENEW_ENABLED invalido: ${LETSENCRYPT_AUTO_RENEW_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac
}

sanitize_nats_callout_subject() {
  local raw="${1:-}"
  # Remove barras invertidas espurias antes de '$' (ex.: \\$SYS.REQ.USER.AUTH -> $SYS.REQ.USER.AUTH).
  # systemd EnvironmentFile nao expande '$', mas interpreta '\\' como '\' literal.
  printf '%s' "$raw" | sed -E 's/\\+\$/$/g'
}

normalize_nats_settings() {
  NATS_BIND_HOST="${NATS_BIND_HOST:-0.0.0.0}"
  NATS_MONITOR_HOST="${NATS_MONITOR_HOST:-127.0.0.1}"
  NATS_AUTH_USER="${NATS_AUTH_USER:-${NATS_USER:-}}"
  NATS_AUTH_PASSWORD="${NATS_AUTH_PASSWORD:-${NATS_PASSWORD:-}}"
  NATS_AUTH_CALLOUT_SUBJECT="$(sanitize_nats_callout_subject "${NATS_AUTH_CALLOUT_SUBJECT:-\$SYS.REQ.USER.AUTH}")"
  NATS_AUTH_CALLOUT_ENABLED="${NATS_AUTH_CALLOUT_ENABLED:-1}"

  # Aceita y/n (padrao dos prompts de wizard) alem de 1/0/true/false.
  local normalized_callout
  normalized_callout="$(printf '%s' "$NATS_AUTH_CALLOUT_ENABLED" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized_callout" in
    1|true|yes|y|sim|s) NATS_AUTH_CALLOUT_ENABLED="1" ;;
    0|false|no|n|nao)   NATS_AUTH_CALLOUT_ENABLED="0" ;;
    *) fail "NATS_AUTH_CALLOUT_ENABLED invalido: ${NATS_AUTH_CALLOUT_ENABLED}. Use y/n (ou 1/0)." ;;
  esac

  NATS_WS_PORT="${NATS_WS_PORT:-8081}"
  NATS_WS_HOST="${NATS_WS_HOST:-127.0.0.1}"
  NATS_WS_TLS_ENABLED="${NATS_WS_TLS_ENABLED:-false}"
  NATS_JS_ENABLED="${NATS_JS_ENABLED:-1}"
  NATS_JS_STORE_DIR="${NATS_JS_STORE_DIR:-${DISCOVERY_OPS_DIR:-/opt/discovery-ops}/nats/jetstream}"
  NATS_JS_MAX_MEMORY_STORE="${NATS_JS_MAX_MEMORY_STORE:-64M}"
  NATS_JS_MAX_FILE_STORE="${NATS_JS_MAX_FILE_STORE:-1024M}"
  NATS_JS_FANOUT_STREAM_NAME="${NATS_JS_FANOUT_STREAM_NAME:-DISCOVERY_FANOUT_COMMANDS}"
  NATS_JS_FANOUT_STREAM_SUBJECTS="${NATS_JS_FANOUT_STREAM_SUBJECTS:-tenant.*.site.*.agents.command,tenant.*.agents.command}"
  NATS_JS_FANOUT_STREAM_MAX_AGE="${NATS_JS_FANOUT_STREAM_MAX_AGE:-24h}"
  NATS_JS_FANOUT_STREAM_MAX_BYTES="${NATS_JS_FANOUT_STREAM_MAX_BYTES:-33554432}"
  NATS_JS_FANOUT_STREAM_DUPE_WINDOW="${NATS_JS_FANOUT_STREAM_DUPE_WINDOW:-2m}"

  local normalized_js_enabled
  normalized_js_enabled="$(printf '%s' "$NATS_JS_ENABLED" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized_js_enabled" in
    1|true|yes|y|sim|s) NATS_JS_ENABLED="1" ;;
    0|false|no|n|nao) NATS_JS_ENABLED="0" ;;
    *) fail "NATS_JS_ENABLED invalido: ${NATS_JS_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac

  # O fan-out depende do JetStream: se o operador nao definir
  # NATS_JS_FANOUT_STREAM_ENABLED, ele segue o NATS_JS_ENABLED. Antes o default
  # era sempre 1 e, num host com JetStream desabilitado (ex.: nats-server.conf
  # antiga/sem bloco "jetstream"), o wizard falhava no final com
  # "NATS_JS_FANOUT_STREAM_ENABLED=1 exige NATS_JS_ENABLED=1".
  NATS_JS_FANOUT_STREAM_ENABLED="${NATS_JS_FANOUT_STREAM_ENABLED:-$NATS_JS_ENABLED}"

  local normalized_stream_enabled
  normalized_stream_enabled="$(printf '%s' "$NATS_JS_FANOUT_STREAM_ENABLED" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  case "$normalized_stream_enabled" in
    1|true|yes|y|sim|s) NATS_JS_FANOUT_STREAM_ENABLED="1" ;;
    0|false|no|n|nao) NATS_JS_FANOUT_STREAM_ENABLED="0" ;;
    *) fail "NATS_JS_FANOUT_STREAM_ENABLED invalido: ${NATS_JS_FANOUT_STREAM_ENABLED}. Use 1/0 (ou sim/nao)." ;;
  esac

  NATS_JS_MAX_MEMORY_STORE="$(printf '%s' "$NATS_JS_MAX_MEMORY_STORE" | tr '[:lower:]' '[:upper:]')"
  NATS_JS_MAX_FILE_STORE="$(printf '%s' "$NATS_JS_MAX_FILE_STORE" | tr '[:lower:]' '[:upper:]')"

  [[ "$NATS_JS_STORE_DIR" = /* ]] || fail "NATS_JS_STORE_DIR deve ser caminho absoluto: ${NATS_JS_STORE_DIR}"
  [[ "$NATS_JS_FANOUT_STREAM_MAX_BYTES" =~ ^[0-9]+$ ]] || fail "NATS_JS_FANOUT_STREAM_MAX_BYTES deve ser inteiro em bytes: ${NATS_JS_FANOUT_STREAM_MAX_BYTES}"

  if [[ "$NATS_JS_FANOUT_STREAM_ENABLED" == "1" && "$NATS_JS_ENABLED" != "1" ]]; then
    fail "NATS_JS_FANOUT_STREAM_ENABLED=1 exige NATS_JS_ENABLED=1 (defina NATS_JS_ENABLED=1 ou NATS_JS_FANOUT_STREAM_ENABLED=0)"
  fi

  if [[ "$NATS_JS_ENABLED" != "1" ]]; then
    warn "NATS JetStream desabilitado (NATS_JS_ENABLED=0): o stream de fan-out nao sera criado e comandos fan-out nao terao replay."
  fi

  if [[ "$NATS_AUTH_CALLOUT_ENABLED" != "0" && -z "${NATS_AUTH_CALLOUT_ISSUER:-}" ]]; then
    NATS_AUTH_CALLOUT_ISSUER=""
  fi
}

normalize_tls_certificate_provider() {
  local provider
  provider="$(printf '%s' "${TLS_CERT_PROVIDER:-self-signed}" | tr '[:upper:]' '[:lower:]')"
  case "$provider" in
    self-signed|selfsigned|local) TLS_CERT_PROVIDER="self-signed" ;;
    zerossl|zerossl-acme|acme)    TLS_CERT_PROVIDER="zerossl-acme" ;;
    letsencrypt|lets-encrypt|le|letsencrypt-acme) TLS_CERT_PROVIDER="letsencrypt-acme" ;;
    *) fail "TLS_CERT_PROVIDER invalido: $provider (use self-signed, zerossl-acme ou letsencrypt-acme)" ;;
  esac

  if [[ "$TLS_CERT_PROVIDER" == "zerossl-acme" ]]; then
    ZEROSSL_CERT_DOMAIN="$(normalize_host_without_scheme "${ZEROSSL_CERT_DOMAIN:-$(resolve_fido2_server_domain)}")"
    ZEROSSL_CERT_ALT_DOMAINS="${ZEROSSL_CERT_ALT_DOMAINS:-}"
    ZEROSSL_DNS_RESOLVERS="${ZEROSSL_DNS_RESOLVERS:-1.1.1.1,8.8.8.8}"
    ZEROSSL_DNS_PROPAGATION_TIMEOUT_SECONDS="${ZEROSSL_DNS_PROPAGATION_TIMEOUT_SECONDS:-600}"
    ZEROSSL_DNS_POLL_INTERVAL_SECONDS="${ZEROSSL_DNS_POLL_INTERVAL_SECONDS:-15}"
    ZEROSSL_RENEW_DAYS_BEFORE_EXPIRY="${ZEROSSL_RENEW_DAYS_BEFORE_EXPIRY:-30}"
    ZEROSSL_AUTO_RENEW_ENABLED="${ZEROSSL_AUTO_RENEW_ENABLED:-1}"
    normalize_zerossl_auto_renew_enabled
    ZEROSSL_DNS_AUTOMATION_HOOK="${ZEROSSL_DNS_AUTOMATION_HOOK:-}"
  fi

  if [[ "$TLS_CERT_PROVIDER" == "letsencrypt-acme" ]]; then
    LETSENCRYPT_CERT_DOMAIN="$(normalize_host_without_scheme "${LETSENCRYPT_CERT_DOMAIN:-$(resolve_fido2_server_domain)}")"
    LETSENCRYPT_CERT_ALT_DOMAINS="${LETSENCRYPT_CERT_ALT_DOMAINS:-}"
    LETSENCRYPT_DNS_RESOLVERS="${LETSENCRYPT_DNS_RESOLVERS:-1.1.1.1,8.8.8.8}"
    LETSENCRYPT_DNS_PROPAGATION_TIMEOUT_SECONDS="${LETSENCRYPT_DNS_PROPAGATION_TIMEOUT_SECONDS:-600}"
    LETSENCRYPT_DNS_POLL_INTERVAL_SECONDS="${LETSENCRYPT_DNS_POLL_INTERVAL_SECONDS:-15}"
    LETSENCRYPT_RENEW_DAYS_BEFORE_EXPIRY="${LETSENCRYPT_RENEW_DAYS_BEFORE_EXPIRY:-30}"
    LETSENCRYPT_AUTO_RENEW_ENABLED="${LETSENCRYPT_AUTO_RENEW_ENABLED:-1}"
    normalize_letsencrypt_auto_renew_enabled
    LETSENCRYPT_DNS_AUTOMATION_HOOK="${LETSENCRYPT_DNS_AUTOMATION_HOOK:-}"
  fi
}

validate_nats_security_inputs() {
  local effective_nats_password
  effective_nats_password="${NATS_AUTH_PASSWORD:-${NATS_PASSWORD:-}}"
  [[ -n "$effective_nats_password" ]] || fail "Senha NATS nao informada."

  if (( ${#effective_nats_password} < 12 )); then
    fail "NATS_PASSWORD precisa ter pelo menos 12 caracteres."
  fi

  # Charset da senha NATS: a senha entra em heredoc do nats-server.conf e na
  # CLI — caracteres como aspas, $, backtick ou espaco quebram/injetam config.
  if [[ ! "$effective_nats_password" =~ ^[A-Za-z0-9._+!@#%^*-]{12,128}$ ]]; then
    fail "NATS_PASSWORD invalida: use 12-128 caracteres de [A-Za-z0-9._+!@#%^*-] (sem aspas, espacos, \$ ou backtick)."
  fi

  # Usuario NATS entra no conf do servidor entre aspas.
  local effective_nats_user="${NATS_AUTH_USER:-${NATS_USER:-}}"
  if [[ -n "$effective_nats_user" && ! "$effective_nats_user" =~ ^[A-Za-z0-9._-]{1,64}$ ]]; then
    fail "NATS_USER invalido: use 1-64 caracteres de [A-Za-z0-9._-]."
  fi
}

validate_security_inputs() {
  # Senha Postgres: obrigatoria, comprimento minimo + rejeicao de placeholders e caracteres perigosos.
  [[ -n "${POSTGRES_PASSWORD:-}" ]] || fail "POSTGRES_PASSWORD nao informada."
  if (( ${#POSTGRES_PASSWORD} < 12 )); then
    fail "POSTGRES_PASSWORD precisa ter pelo menos 12 caracteres."
  fi
  if [[ "$POSTGRES_PASSWORD" == *";"* || "$POSTGRES_PASSWORD" == *"'"* || "$POSTGRES_PASSWORD" == *"\""* || "$POSTGRES_PASSWORD" =~ [[:space:]] ]]; then
    fail "POSTGRES_PASSWORD contem caracteres invalidos (nao use ';', aspas ou espacos)."
  fi
  local pw_lower
  pw_lower="$(trim_lower "$POSTGRES_PASSWORD")"
  local weak_password
  for weak_password in "troque-esta-senha" "changeme" "changeme123" "password" "password1" "password123" "123456" "12345678" "admin123" "discovery" "discovery123"; do
    if [[ "$pw_lower" == "$weak_password" ]]; then
      fail "POSTGRES_PASSWORD usa um valor de exemplo/placeholder; defina uma senha forte e unica."
    fi
  done

  validate_nats_security_inputs

  # Identificadores PostgreSQL entram interpolados em SQL — exigir identificador
  # valido elimina quebra/injecao via aspas/semicolon.
  if [[ -n "${POSTGRES_USER:-}" && ! "${POSTGRES_USER}" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]]; then
    fail "POSTGRES_USER invalido: use letras/digito/underscore (ate 64, iniciando por letra ou _)."
  fi
  if [[ -n "${POSTGRES_DB:-}" && ! "${POSTGRES_DB}" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]]; then
    fail "POSTGRES_DB invalido: use letras/digitos/underscore (ate 64, iniciando por letra ou _)."
  fi
}

normalize_site_realtime_settings() {
  DISCOVERY_SITE_REALTIME_PROVIDER="${DISCOVERY_SITE_REALTIME_PROVIDER:-both}"
  DISCOVERY_SITE_NATS_ENABLED="${DISCOVERY_SITE_NATS_ENABLED:-true}"
  # Modo de autenticacao do WebSocket NATS usado pelo portal.
  # O broker deste produto SEMPRE autentica via auth_callout (JWT): o usuario
  # estatico "discovery_nats" serve so para a propria API. O modo "auth_token"
  # legado nao existe aqui — sem jwt_credentials o navegador nao envia JWT, o
  # nats-server nao roteia para o callout e a conexao morre no timeout de 30s
  # do bloco authorization (bug observado em tupa.pstefano.com.br).
  DISCOVERY_SITE_NATS_AUTH_MODE="${DISCOVERY_SITE_NATS_AUTH_MODE:-jwt_credentials}"
  NATS_WS_PORT="${NATS_WS_PORT:-8081}"
  NATS_WS_HOST="${NATS_WS_HOST:-127.0.0.1}"
  NATS_WS_TLS_ENABLED="${NATS_WS_TLS_ENABLED:-false}"
  DISCOVERY_SITE_AGENT_OFFLINE_FALLBACK_MS="${DISCOVERY_SITE_AGENT_OFFLINE_FALLBACK_MS:-60000}"

  if [[ -z "${DISCOVERY_SITE_NATS_URL:-}" ]]; then
    local nats_public_host="${DISCOVERY_SITE_NATS_PUBLIC_HOST:-${Authentication__Fido2__ServerDomain:-}}"
    if [[ -z "$nats_public_host" && -n "${ACCESS_MODE:-}" ]]; then
      nats_public_host="$(resolve_fido2_server_domain)"
    fi
    if [[ -z "$nats_public_host" ]] && sudo test -f /etc/discovery-api/discovery.env; then
      nats_public_host="$(sudo awk -F= '/^Authentication__Fido2__ServerDomain=/{sub("^[^=]*=",""); print; exit}' /etc/discovery-api/discovery.env 2>/dev/null || true)"
    fi
    nats_public_host="$(normalize_host_without_scheme "$nats_public_host")"
    if [[ -n "$nats_public_host" ]]; then
      DISCOVERY_SITE_NATS_URL="wss://${nats_public_host}/nats/"
    else
      DISCOVERY_SITE_NATS_URL="/nats/"
    fi
  fi
}


# ── Object storage (arquivos/anexos) ───────────────────────────────────────

# Le valores ja persistidos para provedor S3 externo. O RustFS local foi
# descontinuado e nao e mais adotado/instalado automaticamente.
load_existing_object_storage_defaults() {
  local env_file="${DISCOVERY_ENV_FILE:-/etc/discovery-api/discovery.env}"
  load_env_keys_if_unset "$env_file" \
    DISCOVERY_OBJECT_STORAGE_MODE DISCOVERY_OBJECT_STORAGE_BUCKET \
    DISCOVERY_OBJECT_STORAGE_ENDPOINT DISCOVERY_OBJECT_STORAGE_REGION \
    DISCOVERY_OBJECT_STORAGE_ACCESS_KEY DISCOVERY_OBJECT_STORAGE_SECRET_KEY \
    DISCOVERY_OBJECT_STORAGE_USE_PATH_STYLE DISCOVERY_OBJECT_STORAGE_SSL_VERIFY \
    DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS
}

normalize_object_storage_settings() {
  # Endpoint PUBLICO persistido como loopback e inutil para agentes/navegadores.
  case "$(printf '%s' "${DISCOVERY_OBJECT_STORAGE_ENDPOINT:-}" | tr '[:upper:]' '[:lower:]')" in
    *localhost*|*127.0.0.1*|*0.0.0.0*|*\[::1\]*) DISCOVERY_OBJECT_STORAGE_ENDPOINT="" ;;
  esac

  local raw_mode="${DISCOVERY_OBJECT_STORAGE_MODE:-skip}"
  raw_mode="$(printf '%s' "$raw_mode" | tr '[:upper:]' '[:lower:]')"
  case "$raw_mode" in
    1|local|rustfs)
      DISCOVERY_OBJECT_STORAGE_MODE="rustfs"
      warn "Modo legado 'rustfs' detectado: object storage local foi descontinuado. Os dados em /opt/rustfs/data nao serao tocados; migre para um provedor S3 externo pela interface web."
      return 0 ;;
    2|external|s3)  DISCOVERY_OBJECT_STORAGE_MODE="external" ;;
    3|skip|none|"") DISCOVERY_OBJECT_STORAGE_MODE="skip" ;;
    *) fail "DISCOVERY_OBJECT_STORAGE_MODE invalido: $raw_mode (use external ou skip)" ;;
  esac

  DISCOVERY_OBJECT_STORAGE_BUCKET="${DISCOVERY_OBJECT_STORAGE_BUCKET:-discovery-files}"
  DISCOVERY_OBJECT_STORAGE_REGION="${DISCOVERY_OBJECT_STORAGE_REGION:-us-east-1}"
  DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS="${DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS:-24}"
  DISCOVERY_OBJECT_STORAGE_SSL_VERIFY="${DISCOVERY_OBJECT_STORAGE_SSL_VERIFY:-true}"
  DISCOVERY_OBJECT_STORAGE_USE_PATH_STYLE="${DISCOVERY_OBJECT_STORAGE_USE_PATH_STYLE:-true}"

  if [[ "$DISCOVERY_OBJECT_STORAGE_MODE" == "skip" ]]; then
    return 0
  fi

  [[ "$DISCOVERY_OBJECT_STORAGE_BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] \
    || fail "DISCOVERY_OBJECT_STORAGE_BUCKET invalido: $DISCOVERY_OBJECT_STORAGE_BUCKET (minusculas, digitos, ponto e hifen; 3-63)"
  [[ "$DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS" =~ ^[0-9]+$ ]] \
    || fail "DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS invalido: $DISCOVERY_OBJECT_STORAGE_URL_TTL_HOURS"

  if [[ -n "${DISCOVERY_OBJECT_STORAGE_ENDPOINT:-}" ]]; then
    [[ "$DISCOVERY_OBJECT_STORAGE_ENDPOINT" =~ ^(https?://)?[A-Za-z0-9.-]+(:[0-9]{2,5})?$ ]] \
      || fail "DISCOVERY_OBJECT_STORAGE_ENDPOINT deve ser host[:porta] ou http(s)://host[:porta], sem path: $DISCOVERY_OBJECT_STORAGE_ENDPOINT"
  fi

  if [[ "$DISCOVERY_OBJECT_STORAGE_MODE" == "external" ]]; then
    [[ -n "${DISCOVERY_OBJECT_STORAGE_ENDPOINT:-}" ]] || fail "Informe DISCOVERY_OBJECT_STORAGE_ENDPOINT para o provedor externo."
    [[ -n "${DISCOVERY_OBJECT_STORAGE_ACCESS_KEY:-}" ]] || fail "Informe DISCOVERY_OBJECT_STORAGE_ACCESS_KEY para o provedor externo."
    [[ -n "${DISCOVERY_OBJECT_STORAGE_SECRET_KEY:-}" ]] || fail "Informe DISCOVERY_OBJECT_STORAGE_SECRET_KEY para o provedor externo."
  fi
}
is_valid_install_branch_syntax() {
  local raw_branch="${1:-}"
  [[ "$raw_branch" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || return 1
  [[ "$raw_branch" != *..* ]] || return 1
  return 0
}

normalize_install_branch_input() {
  local raw_branch="$1"
  local normalized_branch
  normalized_branch="$(printf '%s' "$raw_branch" | tr '[:upper:]' '[:lower:]')"
  case "$normalized_branch" in
    lts|release|beta|dev) printf '%s' "$normalized_branch"; return ;;
  esac
  # Sem '-' inicial (injecao de flag em `git clone -b`) e sem '..' (traversal).
  is_valid_install_branch_syntax "$raw_branch" || fail "Branch invalida: $raw_branch"
  printf '%s' "$raw_branch"
}

select_install_branch() {
  local requested_branch="${DISCOVERY_GIT_BRANCH:-}"
  if [[ -z "$requested_branch" && -n "${DISCOVERY_RELEASE_CHANNEL:-}" ]]; then
    requested_branch="$DISCOVERY_RELEASE_CHANNEL"
  fi

  if [[ -n "$requested_branch" && "${WIZARD_REPROMPT:-0}" -eq 0 ]]; then
    DISCOVERY_GIT_BRANCH="$(normalize_install_branch_input "$requested_branch")"
    return
  fi

  if [[ "$NON_INTERACTIVE" -eq 1 ]]; then
    if [[ -n "$requested_branch" ]]; then
      DISCOVERY_GIT_BRANCH="$(normalize_install_branch_input "$requested_branch")"
    else
      DISCOVERY_GIT_BRANCH="release"
    fi
    return
  fi

  local default_idx="2" default_label="release"
  if [[ -n "$requested_branch" ]]; then
    case "$(printf '%s' "$requested_branch" | tr '[:upper:]' '[:lower:]')" in
      lts)     default_idx="1"; default_label="lts" ;;
      release) default_idx="2"; default_label="release" ;;
      beta)    default_idx="3"; default_label="beta" ;;
      dev)     default_idx="4"; default_label="dev" ;;
      *)       default_idx="5"; default_label="$requested_branch" ;;
    esac
  fi

  while true; do
    wizard_header "Canal/branch de instalacao" "$(wizard_step_label "2/10" "2/10")"
    echo "Selecione o canal/branch que sera clonado."
    echo "Isso define a versao da API instalada."
    echo " 1) lts     - suporte longo prazo"
    echo " 2) release - canal estavel"
    echo " 3) beta    - novidades em teste"
    echo " 4) dev     - desenvolvimento"
    echo " 5) custom  - informar branch manualmente"
    echo "----------------------------------------"
    echo "Dica: digite o numero ou o nome (ex: release)."
    echo "Padrao: [${default_idx}] ${default_label} (pressione Enter)."

    local selected_option
    read -r -p "Opcao [${default_idx}]: " selected_option
    selected_option="${selected_option:-$default_idx}"
    selected_option="$(printf '%s' "$selected_option" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

    if is_wizard_back_input "$selected_option"; then
      return "${WIZARD_BACK_RC:-10}"
    fi

    case "$(printf '%s' "$selected_option" | tr '[:upper:]' '[:lower:]')" in
      1|lts)             DISCOVERY_GIT_BRANCH="lts";     return 0 ;;
      2|release)         DISCOVERY_GIT_BRANCH="release"; return 0 ;;
      3|beta)            DISCOVERY_GIT_BRANCH="beta";    return 0 ;;
      4|dev)             DISCOVERY_GIT_BRANCH="dev";     return 0 ;;
      5|custom)
        local custom_branch
        local custom_default=""
        [[ "$default_idx" == "5" ]] && custom_default="$requested_branch"
        if [[ -n "$custom_default" ]]; then
          read -r -p "Informe a branch custom [$custom_default]: " custom_branch
          custom_branch="${custom_branch:-$custom_default}"
        else
          read -r -p "Informe a branch custom: " custom_branch
        fi
        custom_branch="$(printf '%s' "$custom_branch" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        if is_wizard_back_input "$custom_branch"; then
          return "${WIZARD_BACK_RC:-10}"
        fi
        [[ -n "$custom_branch" ]] || { echo "Branch custom nao informada. Tente novamente." >&2; continue; }
        if ! is_valid_install_branch_syntax "$custom_branch"; then
          echo "Branch invalida: '$custom_branch'. Use letras, digitos, '.', '_', '/' ou '-' (sem '..' e sem iniciar com '-')." >&2
          continue
        fi
        DISCOVERY_GIT_BRANCH="$(normalize_install_branch_input "$custom_branch")"
        return 0 ;;
      *)
        if is_valid_install_branch_syntax "$selected_option"; then
          DISCOVERY_GIT_BRANCH="$(normalize_install_branch_input "$selected_option")"
          return 0
        fi
        echo "Opcao invalida: $selected_option. Use 1-5 ou o nome da branch (lts/release/beta/dev)." >&2 ;;
    esac
  done
}

select_operation_mode() {
  if [[ "${UPDATE_NATS_CONFIG_ONLY:-0}" -eq 1 || "${UPDATE_STACK_ONLY:-0}" -eq 1 || "${MAINTENANCE_MODE:-0}" -eq 1 ]]; then return; fi

  local requested_mode="${INSTALL_MODE:-}"
  if [[ -z "$requested_mode" && -n "${DISCOVERY_INSTALL_MODE:-}" ]]; then
    requested_mode="$DISCOVERY_INSTALL_MODE"
  fi

  if [[ -n "$requested_mode" ]]; then
    requested_mode="$(printf '%s' "$requested_mode" | tr '[:upper:]' '[:lower:]')"
    case "$requested_mode" in
      full|install|complete)
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=0
        return ;;
      nats|nats-only|update-nats)
        UPDATE_NATS_CONFIG_ONLY=1
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=0
        return ;;
      update|update-stack|rebuild|upgrade)
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=1
        MAINTENANCE_MODE=0
        return ;;
      maintenance|advanced|manutencao)
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=1
        return ;;
      *) fail "Modo invalido: $requested_mode (use full, nats, update, upgrade ou maintenance)" ;;
    esac
  fi

  if [[ "$NON_INTERACTIVE" -eq 1 ]]; then return; fi

  local installed=0
  is_discovery_installed && installed=1

  local default_option="1"
  [[ "$installed" -eq 1 ]] && default_option="3"

  local menu_notice=""
  while true; do
    wizard_header "Modo de Operacao" ""
    render_server_status_panel
    echo "Escolha o que sera executado neste momento:"
    if [[ "$installed" -eq 1 ]]; then
      printf '  %s1)%s Instalacao completa (API + portal web + Postgres + NATS + servicos) %s[ja instalado]%s\n' "$UI_BOLD" "$UI_RESET" "$UI_YELLOW" "$UI_RESET"
    else
      printf '  %s1)%s Instalacao completa (API + portal web + Postgres + NATS + servicos)\n' "$UI_BOLD" "$UI_RESET"
    fi
    printf '  %s2)%s Atualizar somente configuracao do NATS (inclui issuer/auth_callout)\n' "$UI_BOLD" "$UI_RESET"
    printf '  %s3)%s Atualizar instalacao existente (repositorios + rebuild API/portal + restart servicos)\n' "$UI_BOLD" "$UI_RESET"
    printf '  %s4)%s Ver dados do servidor (instalacao atual, usuario, chaves e certificados)\n' "$UI_BOLD" "$UI_RESET"
    printf '  %s5)%s Manutencao avancada (admin, MFA, TLS, limpeza, storage, Turnstile)\n' "$UI_BOLD" "$UI_RESET"
    printf '  %s0)%s Sair\n' "$UI_DIM" "$UI_RESET"
    ui_divider
    if [[ -n "$menu_notice" ]]; then
      printf '%s%s%s\n' "$UI_YELLOW" "$menu_notice" "$UI_RESET"
      menu_notice=""
    fi

    local selected_option=""
    if ! safe_read "Opcao [${default_option}]: " selected_option; then
      echo
      log "Entrada encerrada (EOF). Saindo."
      exit 0
    fi
    selected_option="${selected_option:-$default_option}"
    selected_option="$(trim_lower "$selected_option")"
    case "$selected_option" in
      1|full|install|complete)
        if [[ "$installed" -eq 1 ]]; then
          printf '%sSistema ja instalado.%s Use a opcao 3 para atualizar ou a opcao 1 apenas se quiser reinstalar do zero.\n' "$UI_YELLOW" "$UI_RESET"
          local confirm=""
          if ! safe_read "Digite 'full' para confirmar a reinstalacao completa (Enter cancela): " confirm; then
            menu_notice="Reinstalacao cancelada."
            continue
          fi
          confirm="$(trim_lower "${confirm:-}")"
          case "$confirm" in
            full) ;;
            *) menu_notice="Reinstalacao cancelada."; continue ;;
          esac
        fi
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=0
        return ;;
      2|nats|nats-only|update-nats)
        UPDATE_NATS_CONFIG_ONLY=1
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=0
        return ;;
      3|update|update-stack|rebuild|upgrade)
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=1
        MAINTENANCE_MODE=0
        return ;;
      4|info|server|dados) print_server_installation_data ;;
      5|maintenance|advanced|manutencao)
        UPDATE_NATS_CONFIG_ONLY=0
        UPDATE_STACK_ONLY=0
        MAINTENANCE_MODE=1
        return ;;
      0|sair|exit|quit)
        exit 0 ;;
      *) menu_notice="Opcao invalida: '$selected_option'" ;;
    esac
  done
}

print_server_installation_data() {
  local env_file="${DISCOVERY_ENV_FILE:-/etc/discovery-api/discovery.env}"
  local can_read=0
  if [[ "${EUID}" -eq 0 && -f "$env_file" ]]; then
    can_read=1
  elif sudo test -f "$env_file" 2>/dev/null; then
    can_read=1
  fi

  if [[ "$can_read" -ne 1 ]]; then
    wizard_header "Dados do servidor/instalacao" "Info"
    echo "  Arquivo $env_file nao encontrado."
    ui_divider
    safe_read "Pressione Enter para voltar ao menu de modo de operacao..." _ || true
    return 0
  fi

  local -a page_titles=(
    "Geral & Operacao"
    "NATS & Realtime"
    "Seguranca, TLS & Auth"
    "Acesso Remoto & Debug"
    "Storage & Web Push"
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
    formatted="$(printf '  %s%-38s%s %s' "$UI_CYAN" "$key" "$UI_RESET" "$val")"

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
    if [[ "${EUID}" -eq 0 ]]; then
      cat "$env_file"
    else
      sudo cat "$env_file"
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
    if { [[ "${EUID}" -eq 0 && -f "$cert_path" ]] || sudo test -f "$cert_path" 2>/dev/null; }; then
      cert_st="$cert_path"
    else
      cert_st="${UI_DIM}ausente${UI_RESET}"
    fi
    p3+=("$(printf '  %s%-38s%s %s' "$UI_CYAN" "$cert_lbl" "$UI_RESET" "$cert_st")")
  done

  local total_pages="${#page_titles[@]}"
  local page_idx=1
  while true; do
    wizard_header "Dados do servidor (${page_idx}/${total_pages}) — ${page_titles[$((page_idx - 1))]}" "Info ${page_idx}/${total_pages}"
    local tabs=" " t
    for (( t = 1; t <= total_pages; t++ )); do
      if (( t == page_idx )); then
        tabs+="${UI_BOLD}${UI_CYAN}[${t}] ${page_titles[$((t - 1))]}${UI_RESET}  "
      else
        tabs+="${UI_DIM}${t}) ${page_titles[$((t - 1))]}${UI_RESET}  "
      fi
    done
    printf '%s\n' "$tabs"
    ui_divider

    local -a current_lines=()
    case "$page_idx" in
      1) current_lines=("${p1[@]+"${p1[@]}"}") ;;
      2) current_lines=("${p2[@]+"${p2[@]}"}") ;;
      3) current_lines=("${p3[@]+"${p3[@]}"}") ;;
      4) current_lines=("${p4[@]+"${p4[@]}"}") ;;
      5) current_lines=("${p5[@]+"${p5[@]}"}") ;;
    esac

    if (( ${#current_lines[@]} == 0 )); then
      printf '  %s(nenhuma chave nesta secao)%s\n' "$UI_DIM" "$UI_RESET"
    else
      local entry
      for entry in "${current_lines[@]}"; do
        printf '%s\n' "$entry"
      done
    fi

    ui_divider
    printf '  %s[n/Enter]%s Proxima  %s[a]%s Anterior  %s[1-%d]%s Secao  %s[0/v]%s Voltar ao menu\n' \
      "$UI_BOLD" "$UI_RESET" "$UI_BOLD" "$UI_RESET" "$UI_BOLD" "$total_pages" "$UI_RESET" "$UI_BOLD" "$UI_RESET"
    local nav=""
    safe_read "Navegacao [n]: " nav || return 0
    nav="$(trim_lower "${nav:-n}")"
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
