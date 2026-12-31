#!/usr/bin/env bash
# Testes offline das melhorias, suporte ARM64, otimizacoes e navegacao
# interativa (voltar/re-prompt) dos scripts em linux/.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINUX_DIR="$(cd "$HERE/.." && pwd)"
FAILED=0

ok()  { printf "  ok    | %s\n" "$*"; }
bad() { printf "  FALHA | %s\n" "$*"; FAILED=1; }
expect_eq() { [[ "$1" == "$2" ]] && ok "$3 (= $1)" || bad "$3: esperado [$2], obtido [$1]"; }

TEST_TMP="$(mktemp -d)"
cleanup() { rm -rf "$TEST_TMP"; }
trap cleanup EXIT

echo "== 1. Validacao de sintaxe (bash -n) em todos os .sh =="
while IFS= read -r sh_file; do
  if bash -n "$sh_file" 2>"$TEST_TMP/syntax.err"; then
    ok "sintaxe OK: ${sh_file#"$LINUX_DIR"/}"
  else
    bad "erro de sintaxe em ${sh_file#"$LINUX_DIR"/}: $(cat "$TEST_TMP/syntax.err")"
  fi
done < <(find "$LINUX_DIR" -type f -name '*.sh' | sort)

# Isola PATH para testes offline com stubs
BIN="$TEST_TMP/bin"
SHIM="$TEST_TMP/shim"
mkdir -p "$BIN" "$SHIM"
for tool in bash sh env grep sed awk cut tr head tail sort uniq wc cat printf \
            mktemp mkdir cmp rm mv cp chmod chown install touch find ls dirname basename \
            uname dpkg apt-get apt-cache tee true false sleep seq date readlink; do
  for dir in /usr/bin /bin /usr/sbin /sbin; do
    if [[ -x "$dir/$tool" ]]; then ln -sf "$dir/$tool" "$SHIM/$tool"; break; fi
  done
done
export TEST_TMP BIN
export PATH="$BIN:$SHIM"

# Carrega common.sh
source "$LINUX_DIR/lib/common.sh"

echo "== 2. Mapeamento de arquitetura ARM64/x64 =="
expect_eq "$(map_arch_to_dotnet_runtime amd64)"   "linux-x64"   "amd64 -> linux-x64"
expect_eq "$(map_arch_to_dotnet_runtime x86_64)"  "linux-x64"   "x86_64 -> linux-x64"
expect_eq "$(map_arch_to_dotnet_runtime arm64)"   "linux-arm64" "arm64 -> linux-arm64"
expect_eq "$(map_arch_to_dotnet_runtime aarch64)" "linux-arm64" "aarch64 -> linux-arm64"

expect_eq "$(map_arch_to_dotnet_install_arch amd64)"   "x64"   "dotnet-install amd64 -> x64"
expect_eq "$(map_arch_to_dotnet_install_arch x86_64)"  "x64"   "dotnet-install x86_64 -> x64"
expect_eq "$(map_arch_to_dotnet_install_arch arm64)"   "arm64" "dotnet-install arm64 -> arm64"
expect_eq "$(map_arch_to_dotnet_install_arch aarch64)" "arm64" "dotnet-install aarch64 -> arm64"
expect_eq "$(map_arch_to_dotnet_install_arch armv7l)"  "arm"   "dotnet-install armv7l -> arm"

echo "== 3. load_env_keys_if_unset (leitura em lote e preservacao) =="
cat > "$TEST_TMP/test.env" <<'ENVEOF'
# comentario
KEY_A=valor_a
KEY_B=valor_b_com=igual
KEY_CR=valor_cr
ENVEOF
sed -i 's/valor_cr/valor_cr\r/' "$TEST_TMP/test.env"

sudo() { "$@"; }
KEY_A="ja_definida"
KEY_B=""
KEY_CR=""
load_env_keys_if_unset "$TEST_TMP/test.env" KEY_A KEY_B KEY_CR KEY_MISSING
expect_eq "$KEY_A" "ja_definida" "preserva variavel ja definida"
expect_eq "$KEY_B" "valor_b_com=igual" "preserva '=' no valor"
expect_eq "$KEY_CR" "valor_cr" "remove CR do final da linha"
expect_eq "${KEY_MISSING:-}" "" "chave ausente permanece vazia"

echo "== 4. ensure_dotnet_sdk em ARM64 (fallback dotnet-install.sh com --architecture arm64) =="
cat > "$BIN/uname" <<'STUB'
#!/bin/bash
echo "aarch64"
STUB
cat > "$BIN/dpkg" <<'STUB'
#!/bin/bash
if [[ "$1" == "--print-architecture" ]]; then echo "arm64"; exit 0; fi
exit 0
STUB
cat > "$BIN/apt-cache" <<'STUB'
#!/bin/bash
exit 1
STUB
cat > "$BIN/curl" <<'STUB'
#!/bin/bash
out=""
prev=""
for a in "$@"; do
  if [[ "$prev" == "-o" ]]; then out="$a"; fi
  prev="$a"
done
case "$*" in
  *packages-microsoft-prod.deb*) exit 22 ;;
  *dotnet-install.sh*)
    cat > "$out" <<'INSTALLER'
#!/bin/bash
echo "dotnet-install $*" >> "$TEST_TMP/dotnet_install.log"
exit 0
INSTALLER
    exit 0 ;;
esac
exit 0
STUB
cat > "$BIN/sudo" <<'STUB'
#!/bin/bash
case "$1" in
  env) shift; "$@" ;;
  mkdir|ln|tee|rm|test)
    if [[ "$1" == "mkdir" || "$1" == "ln" || "$1" == "rm" || "$1" == "tee" ]]; then
      exit 0
    fi
    "$@" ;;
  *dotnet-install.sh)
    "$@" ;;
  *) "$@" ;;
esac
STUB
chmod +x "$BIN/uname" "$BIN/dpkg" "$BIN/apt-cache" "$BIN/curl" "$BIN/sudo"

# Simula ausencia de dotnet antes, e presenca apos o fallback
cat > "$BIN/command_check" <<'STUB'
#!/bin/bash
exit 0
STUB
source "$LINUX_DIR/lib/install.sh"
# Redefine sudo apenas para interceptar chamadas ao sistema durante o teste de ensure_dotnet_sdk
sudo() {
  case "$1" in
    mkdir|ln|rm) return 0 ;;
    tee) cat >/dev/null; return 0 ;;
    test) return 1 ;;
    env) shift; "$@" ;;
    *) "$@" ;;
  esac
}
# Cria stub dotnet apos dotnet-install.sh rodar
cat > "$TEST_TMP/make_dotnet_stub.sh" <<'STUB'
#!/bin/bash
echo "dotnet-install $*" >> "$TEST_TMP/dotnet_install.log"
cat > "$TEST_TMP/bin/dotnet" <<'DNET'
#!/bin/bash
echo "10.0.100 [/usr/share/dotnet/sdk]"
DNET
chmod +x "$TEST_TMP/bin/dotnet"
STUB
cat > "$BIN/curl" <<'STUB'
#!/bin/bash
out=""
prev=""
for a in "$@"; do
  if [[ "$prev" == "-o" ]]; then out="$a"; fi
  prev="$a"
done
case "$*" in
  *packages-microsoft-prod.deb*) exit 22 ;;
  *dotnet-install.sh*)
    cp "$TEST_TMP/make_dotnet_stub.sh" "$out"
    exit 0 ;;
esac
exit 0
STUB
chmod +x "$BIN/curl"

rm -f "$BIN/dotnet" "$TEST_TMP/dotnet_install.log"
ensure_dotnet_sdk >/dev/null 2>&1
if [[ -f "$TEST_TMP/dotnet_install.log" ]] && grep -q -- "--architecture arm64" "$TEST_TMP/dotnet_install.log"; then
  ok "ensure_dotnet_sdk passou --architecture arm64 no fallback dotnet-install.sh"
else
  bad "ensure_dotnet_sdk nao passou --architecture arm64: $(cat "$TEST_TMP/dotnet_install.log" 2>/dev/null || echo vazio)"
fi

echo "== 5. Navegacao voltar/re-prompt no prompts.sh e normalize.sh =="
NON_INTERACTIVE=0
WIZARD_SHOW_BACK_HINT=1
source "$LINUX_DIR/lib/normalize.sh"
source "$LINUX_DIR/lib/prompts.sh"

# 5a. prompt_if_empty retorna WIZARD_BACK_RC (10) ao digitar voltar ou <
rc=0
TEST_VAR=""
WIZARD_REPROMPT=0
prompt_if_empty TEST_VAR "Campo teste" 0 "padrao" <<< "voltar" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "$WIZARD_BACK_RC" "prompt_if_empty 'voltar' retorna WIZARD_BACK_RC"

rc=0
prompt_if_empty TEST_VAR "Campo teste" 0 "padrao" <<< "<" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "$WIZARD_BACK_RC" "prompt_if_empty '<' retorna WIZARD_BACK_RC"

# 5b. WIZARD_REPROMPT=1 permite alterar valor ja preenchido e Enter mantem o atual
TEST_VAR="valor_antigo"
WIZARD_REPROMPT=1
prompt_if_empty TEST_VAR "Campo teste" 0 "padrao" <<< "valor_novo" >/dev/null 2>&1
expect_eq "$TEST_VAR" "valor_novo" "WIZARD_REPROMPT=1 atualiza valor existente"

WIZARD_REPROMPT=1
prompt_if_empty TEST_VAR "Campo teste" 0 "padrao" <<< "" >/dev/null 2>&1
expect_eq "$TEST_VAR" "valor_novo" "WIZARD_REPROMPT=1 com Enter mantem valor atual"
WIZARD_REPROMPT=0

# 5c. Entrada invalida nao aborta (faz loop ate receber valor valido)
TEST_REPO=""
prompt_repo_url TEST_REPO "Repo" "" <<< $'url-invalida\nhttps://github.com/org/repo.git' >/dev/null 2>&1
expect_eq "$TEST_REPO" "https://github.com/org/repo.git" "prompt_repo_url repete apos URL invalida sem abortar"

# 5d. select_install_branch suporta voltar e branch custom invalida sem abortar
DISCOVERY_GIT_BRANCH=""
rc=0
select_install_branch <<< "voltar" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "$WIZARD_BACK_RC" "select_install_branch 'voltar' retorna WIZARD_BACK_RC"

DISCOVERY_GIT_BRANCH=""
select_install_branch <<< $'5\n-invalida\nfeature/arm64' >/dev/null 2>&1
expect_eq "$DISCOVERY_GIT_BRANCH" "feature/arm64" "select_install_branch repete apos branch custom invalida"

# 5e. confirm_installation suporta (v) voltar e (e) editar etapa especifica
print_selected_configuration_summary() { echo "resumo mock"; }
print_prerequisite_plan_summary() { echo "prereqs mock"; }

rc=0
confirm_installation <<< "v" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "$WIZARD_BACK_RC" "confirm_installation 'v' retorna WIZARD_BACK_RC"

rc=0
confirm_installation <<< $'e\n4' >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "20" "confirm_installation 'e' + '4' retorna 20"
expect_eq "$WIZARD_JUMP_STEP" "4" "confirm_installation define WIZARD_JUMP_STEP=4"

rc=0
confirm_installation <<< "s" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "0" "confirm_installation 's' retorna 0"

echo "== 6. Bootstrap: choose_branch_interactive retorna 10 ao digitar voltar =="
BOOTSTRAP_HELPERS="$TEST_TMP/bootstrap_funcs.sh"
sed -n '/^BOOTSTRAP_BACK_RC=/,/^choose_operation_mode_interactive()/p' "$LINUX_DIR/bootstrap_install_discovery.sh" \
  | sed '$d' > "$BOOTSTRAP_HELPERS"
# Stubs minimos para carregar helpers do bootstrap
bootstrap_header() { :; }
bootstrap_divider() { :; }
BS_RESET="" BS_BOLD="" BS_DIM="" BS_RED="" BS_GREEN="" BS_YELLOW="" BS_CYAN=""
fail() { echo "FAIL: $*" >&2; return 1; }
source "$BOOTSTRAP_HELPERS"

rc=0
out_branch="$(choose_branch_interactive "full" <<< "voltar" 2>/dev/null)" || rc=$?
expect_eq "$rc" "10" "bootstrap choose_branch_interactive 'voltar' retorna 10"

echo "== 7. Usuario instalador e Escopo do update suportam voltar (< / voltar / 0) =="
source "$LINUX_DIR/lib/installer_user.sh"
source "$LINUX_DIR/lib/modes.sh"

NON_INTERACTIVE=0
rc=0
prompt_installer_user_name <<< "<" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_installer_user_name '<' retorna 10"

rc=0
prompt_installer_user_name <<< "voltar" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_installer_user_name 'voltar' retorna 10"

DISCOVERY_INSTALL_USER_PASSWORD=""
rc=0
prompt_installer_user_password <<< "<" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_installer_user_password '<' retorna 10"

rc=0
prompt_update_scope <<< "<" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_update_scope '<' retorna 10"

rc=0
prompt_update_scope <<< "voltar" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_update_scope 'voltar' retorna 10"

rc=0
prompt_update_scope <<< "0" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "prompt_update_scope '0' retorna 10"

# apply_stack_update_only deve retornar 10 imediatamente antes de chamar apply_system_updates
SYSTEM_UPDATES_CALLED=0
apply_system_updates() { SYSTEM_UPDATES_CALLED=1; }
ensure_nats_jetstream_store_access() { return 0; }
rc=0
apply_stack_update_only <<< "voltar" >/dev/null 2>&1 || rc=$?
expect_eq "$rc" "10" "apply_stack_update_only 'voltar' retorna 10"
expect_eq "$SYSTEM_UPDATES_CALLED" "0" "apply_stack_update_only nao executa apt-get upgrade ao voltar"

echo "== 8. Sanitizacao de Nats__AuthCallout__Subject =="
source "$LINUX_DIR/lib/deploy.sh"

expect_eq "$(sanitize_nats_callout_subject '$SYS.REQ.USER.AUTH')" '$SYS.REQ.USER.AUTH' "sanitize mantem subject limpo"
expect_eq "$(sanitize_nats_callout_subject '\$SYS.REQ.USER.AUTH')" '$SYS.REQ.USER.AUTH' "sanitize remove barra simples antes de $"
expect_eq "$(sanitize_nats_callout_subject '\\$SYS.REQ.USER.AUTH')" '$SYS.REQ.USER.AUTH' "sanitize remove barra dupla antes de $"

NATS_USER="u"
NATS_PASSWORD="p"
NATS_AUTH_USER=""
NATS_AUTH_PASSWORD=""
NATS_AUTH_CALLOUT_ENABLED="1"
NATS_AUTH_CALLOUT_SUBJECT='\\$SYS.REQ.USER.AUTH'
normalize_nats_settings
expect_eq "$NATS_AUTH_CALLOUT_SUBJECT" '$SYS.REQ.USER.AUTH' "normalize_nats_settings sanitiza subject"

CALLOUT_ENV="$TEST_TMP/discovery_callout.env"
cat > "$CALLOUT_ENV" <<'ENVEOF'
OTHER=keep
Nats__AuthCallout__Subject=\\$SYS.REQ.USER.AUTH
ENVEOF
sanitize_nats_callout_subject_in_env "$CALLOUT_ENV"
expect_eq "$(grep '^Nats__AuthCallout__Subject=' "$CALLOUT_ENV" | cut -d= -f2-)" '$SYS.REQ.USER.AUTH' "sanitize_nats_callout_subject_in_env corrige arquivo"
expect_eq "$(grep '^OTHER=' "$CALLOUT_ENV" | cut -d= -f2-)" 'keep' "sanitize_nats_callout_subject_in_env preserva outras linhas"

if grep -q 'escaped_callout_subject' "$LINUX_DIR/lib/deploy.sh"; then
  bad "deploy.sh ainda contem escaped_callout_subject"
else
  ok "deploy.sh nao contem mais escaped_callout_subject"
fi

echo "== 7. init_ui_colors respeita NO_COLOR=1 =="
NO_COLOR=1 init_ui_colors
expect_eq "${UI_RED}${UI_GREEN}${UI_BOLD}" "" "NO_COLOR=1 limpa codigos ANSI"

echo "== 8. upsert_env_keys seguro contra &, |, \\ e = =="
UPSERT_ENV="$TEST_TMP/upsert.env"
cat > "$UPSERT_ENV" <<'ENVEOF'
KEEP_ME=original
TARGET_KEY=old_value
ENVEOF
sudo() { "$@"; }
install() { cp "${@: -2:1}" "${@: -1}"; }
upsert_env_keys "$UPSERT_ENV" "TARGET_KEY=a&b|c\\d=e" "NEW_KEY=x&y/z"
unset -f install
expect_eq "$(grep '^KEEP_ME=' "$UPSERT_ENV" | cut -d= -f2-)" "original" "upsert_env_keys preserva chave existente"
expect_eq "$(grep '^TARGET_KEY=' "$UPSERT_ENV" | cut -d= -f2-)" 'a&b|c\d=e' "upsert_env_keys preserva metacaracteres &|\\="
expect_eq "$(grep '^NEW_KEY=' "$UPSERT_ENV" | cut -d= -f2-)" "x&y/z" "upsert_env_keys insere nova chave"

echo "== 9. check_disk_space valida diretorio pai em fresh install =="
check_disk_space "$TEST_TMP/nao_existe_ainda/sub/dir" 1 && ok "check_disk_space resolve diretorio pai existente" || bad "check_disk_space falhou em subdiretorio inexistente"

echo "== 10. update_object_storage_environment_file sob set -euo pipefail =="
OBJ_ENV="$TEST_TMP/obj_storage.env"
cat > "$OBJ_ENV" <<'ENVEOF'
ASPNETCORE_ENVIRONMENT=Production
ConnectionStrings__DefaultConnection=Host=127.0.0.1
ENVEOF
(
  set -euo pipefail
  export DISCOVERY_ENV_FILE="$OBJ_ENV"
  export DISCOVERY_OBJECT_STORAGE_MODE="external"
  export DISCOVERY_OBJECT_STORAGE_ENDPOINT="s3.example.com"
  export DISCOVERY_OBJECT_STORAGE_BUCKET="my-bucket"
  export DISCOVERY_OBJECT_STORAGE_ACCESS_KEY="ak"
  export DISCOVERY_OBJECT_STORAGE_SECRET_KEY="sk"
  update_object_storage_environment_file >/dev/null 2>&1
) && ok "update_object_storage_environment_file executou sem unbound variable" || bad "update_object_storage_environment_file falhou sob set -euo pipefail"
expect_eq "$(grep '^ASPNETCORE_ENVIRONMENT=' "$OBJ_ENV" | cut -d= -f2-)" "Production" "update_object_storage_environment_file preserva env existente"
if grep -q 'TURNSTILE_' "$OBJ_ENV"; then
  bad "update_object_storage_environment_file ainda grava bloco Turnstile"
else
  ok "update_object_storage_environment_file sem bloco Turnstile"
fi
if grep -qE '^RUSTFS_|^ObjectStorage__InternalEndpoint|^DISCOVERY_OBJECT_STORAGE_INTERNAL' "$OBJ_ENV"; then
  bad "update_object_storage_environment_file ainda grava chaves RustFS/internas"
else
  ok "update_object_storage_environment_file sem chaves RustFS/internas"
fi

echo "== 11. is_valid_installer_user_name rejeita contas de servico =="
source "$LINUX_DIR/lib/installer_user.sh"
is_valid_installer_user_name "discovery-api" && bad "deveria rejeitar discovery-api" || ok "rejeita discovery-api"
is_valid_installer_user_name "postgres" && bad "deveria rejeitar postgres" || ok "rejeita postgres"
is_valid_installer_user_name "discovery" && ok "aceita usuario comum discovery" || bad "deveria aceitar discovery"

echo "== 12. select_operation_mode aceita 'full' na confirmacao de reinstalacao =="
is_discovery_installed() { return 0; }
render_server_status_panel() { return 0; }
NON_INTERACTIVE=0
INSTALL_MODE=""
DISCOVERY_INSTALL_MODE=""
UPDATE_NATS_CONFIG_ONLY=0
UPDATE_STACK_ONLY=0
MAINTENANCE_MODE=0
select_operation_mode <<< $'1\nnao\n3\n' >/dev/null 2>&1
expect_eq "${UPDATE_NATS_CONFIG_ONLY}:${UPDATE_STACK_ONLY}:${MAINTENANCE_MODE}" "0:1:0" "select_operation_mode cancela '1' sem 'full' e aceita '3'"
UPDATE_NATS_CONFIG_ONLY=0
UPDATE_STACK_ONLY=0
MAINTENANCE_MODE=0
select_operation_mode <<< $'1\nfull\n' >/dev/null 2>&1
expect_eq "${UPDATE_NATS_CONFIG_ONLY}:${UPDATE_STACK_ONLY}:${MAINTENANCE_MODE}" "0:0:0" "select_operation_mode aceita 'full' para reinstalacao"

echo "== 13. askpass POSIX /bin/sh preserva caracteres especiais =="
ASKPASS_TEST_FILE="$TEST_TMP/askpass_test.sh"
ASKPASS_TEST_PW="S3nh@'Com\$Espaco!\\e\"Aspas"
pw_escaped="${ASKPASS_TEST_PW//\'/\'\\\'\'}"
{
  printf '#!/usr/bin/env sh\n'
  printf "printf '%%s\\n' '%s'\n" "$pw_escaped"
} > "$ASKPASS_TEST_FILE"
chmod 700 "$ASKPASS_TEST_FILE"
ASKPASS_OUT="$(sh "$ASKPASS_TEST_FILE")"
expect_eq "$ASKPASS_OUT" "$ASKPASS_TEST_PW" "askpass POSIX /bin/sh preserva senha com caracteres especiais"

echo "== 14. ensure_pdf_chromium (Snap rejeitado, Debian .deb, Playwright fallback e discovery.env) =="
# 14a. is_non_snap_chromium_binary aceita binario nativo e wrapper Debian, rejeita wrapper Snap
NATIVE_CHROME="$TEST_TMP/fake-chromium-native"
printf '#!/bin/sh\nexec /usr/lib/chromium/chromium "$@"\n' > "$NATIVE_CHROME"
chmod +x "$NATIVE_CHROME"
is_non_snap_chromium_binary "$NATIVE_CHROME" && ok "is_non_snap_chromium_binary aceita wrapper nativo Debian" || bad "deveria aceitar wrapper nativo Debian"

SNAP_CHROME="$TEST_TMP/fake-chromium-snap"
printf '#!/bin/sh\nexec /snap/bin/chromium "$@"\n' > "$SNAP_CHROME"
chmod +x "$SNAP_CHROME"
is_non_snap_chromium_binary "$SNAP_CHROME" && bad "deveria rejeitar wrapper Snap" || ok "is_non_snap_chromium_binary rejeita wrapper Snap"

# 14b. update_reporting_pdf_environment_file persiste e limpa Reporting__PdfChromiumExecutablePath
PDF_ENV="$TEST_TMP/pdf_reporting.env"
cat > "$PDF_ENV" <<'ENVEOF'
ASPNETCORE_ENVIRONMENT=Production
OTHER_KEY=keep
ENVEOF
sudo() { "$@"; }
install() { cp "${@: -2:1}" "${@: -1}"; }
DISCOVERY_ENV_FILE="$PDF_ENV" update_reporting_pdf_environment_file "/usr/bin/chromium" >/dev/null 2>&1
expect_eq "$(grep '^Reporting__PdfChromiumExecutablePath=' "$PDF_ENV" | cut -d= -f2-)" "/usr/bin/chromium" "update_reporting_pdf_environment_file grava caminho Chromium"
expect_eq "$(grep '^OTHER_KEY=' "$PDF_ENV" | cut -d= -f2-)" "keep" "update_reporting_pdf_environment_file preserva outras chaves"

DISCOVERY_ENV_FILE="$PDF_ENV" update_reporting_pdf_environment_file "" >/dev/null 2>&1
if grep -q '^Reporting__PdfChromiumExecutablePath=' "$PDF_ENV"; then
  bad "update_reporting_pdf_environment_file deveria remover chave quando vazio"
else
  ok "update_reporting_pdf_environment_file remove chave quando vazio (Playwright gerenciado)"
fi

# 14c. ensure_pdf_chromium em host Ubuntu (sem .deb chromium) usa Playwright CLI --only-shell
PW_API_CURRENT="$TEST_TMP/api-current"
mkdir -p "$PW_API_CURRENT/.playwright/node/linux-arm64" "$PW_API_CURRENT/.playwright/package"
cat > "$PW_API_CURRENT/.playwright/node/linux-arm64/node" <<'NODE_STUB'
#!/bin/bash
echo "pw_node $*" >> "$TEST_TMP/pw_calls.log"
if [[ "$*" == *"install-deps --dry-run"* ]]; then
  echo "Missing system dependencies (1): libnss3"
fi
exit 0
NODE_STUB
chmod +x "$PW_API_CURRENT/.playwright/node/linux-arm64/node"
touch "$PW_API_CURRENT/.playwright/package/cli.js"

rm -f "$TEST_TMP/pw_calls.log"
(
  sudo() {
    if [[ "$1" == "-u" ]]; then shift 2; fi
    "$@"
  }
  install() { cp "${@: -2:1}" "${@: -1}"; }
  ensure_service_user_home() { return 0; }
  detect_system_chromium_binary() { return 1; }
  install_native_system_chromium() { return 1; }
  DISCOVERY_API_CURRENT="$PW_API_CURRENT"
  DISCOVERY_ENV_FILE="$PDF_ENV"
  DISCOVERY_INSTALL_PDF_CHROMIUM="1"
  REPORTING_PDF_CHROMIUM_EXECUTABLE_PATH="$SNAP_CHROME"
  ensure_pdf_chromium >/dev/null 2>&1
)
if grep -q 'install-deps chromium' "$TEST_TMP/pw_calls.log" \
   && grep -q 'install chromium --only-shell --no-progress' "$TEST_TMP/pw_calls.log"; then
  ok "ensure_pdf_chromium rejeitou Snap e instalou deps + chromium --only-shell via Playwright"
else
  bad "ensure_pdf_chromium nao chamou Playwright corretamente: $(cat "$TEST_TMP/pw_calls.log" 2>/dev/null || echo vazio)"
fi

# 14d. opt-out DISCOVERY_INSTALL_PDF_CHROMIUM=0 nao executa nenhuma instalacao
rm -f "$TEST_TMP/pw_calls.log"
(
  DISCOVERY_INSTALL_PDF_CHROMIUM="0"
  ensure_pdf_chromium >/dev/null 2>&1
)
if [[ ! -f "$TEST_TMP/pw_calls.log" ]]; then
  ok "ensure_pdf_chromium respeita DISCOVERY_INSTALL_PDF_CHROMIUM=0"
else
  bad "ensure_pdf_chromium ignorou DISCOVERY_INSTALL_PDF_CHROMIUM=0"
fi
unset -f install

echo "== 15. Sourcing completo na ordem do instalador + declare -F criticos =="
(
  # shellcheck disable=SC1090
  for mod in common.sh i18n.sh normalize.sh install.sh services.sh certs.sh prompts.sh installer_user.sh deploy.sh modes.sh; do
    source "$LINUX_DIR/lib/$mod"
  done
  for fn in remove_selfupdate_automation cleanup_all run_update_stage print_update_summary \
            render_discovery_logo_lines is_valid_install_branch_syntax _is_non_full_installer_mode \
            init_installer_log_file tui_viewport_start tui_viewport_stop validate_nats_security_inputs \
            t normalize_installer_lang load_installer_lang_catalog init_installer_language; do
    declare -F "$fn" >/dev/null 2>&1 || exit 1
  done
) && ok "todas as funcoes criticas existem apos sourcing em ordem" || bad "funcao critica ausente apos sourcing em ordem"

echo "== 16. run_update_stage (ok, --allow-fail, fail) e print_update_summary =="
UPDATE_STAGE_RESULTS=()
UPDATE_STAGE_INDEX=0
UPDATE_STAGE_TOTAL=3
TUI_VIEWPORT_ACTIVE=0
run_update_stage "s1" "Etapa OK" true >/dev/null 2>&1
expect_eq "$?" "0" "run_update_stage retorna 0 em sucesso"
run_update_stage "s2" "Etapa Aviso" --allow-fail false >/dev/null 2>&1
expect_eq "$?" "0" "run_update_stage retorna 0 com --allow-fail"
run_update_stage "s3" "Etapa Erro" false >/dev/null 2>&1
expect_eq "$?" "1" "run_update_stage propaga erro sem --allow-fail"
expect_eq "${#UPDATE_STAGE_RESULTS[@]}" "3" "run_update_stage registra as 3 etapas"
SUMMARY_OUT="$(print_update_summary "all" 1)"
if [[ "$SUMMARY_OUT" == *"[OK]"* && "$SUMMARY_OUT" == *"[AVISO]"* && "$SUMMARY_OUT" == *"[ERRO]"* ]]; then
  ok "print_update_summary exibe [OK], [AVISO] e [ERRO]"
else
  bad "print_update_summary nao exibiu todos os status: $SUMMARY_OUT"
fi

echo "== 17. render_discovery_logo_lines (10 linhas, sem ANSI em mode=none) =="
UI_COLOR_MODE="none"
UI_RESET=""
render_discovery_logo_lines
expect_eq "${#DISCOVERY_LOGO_LINES[@]}" "10" "logo possui 10 linhas"
if printf '%s\n' "${DISCOVERY_LOGO_LINES[@]}" | grep -q $'\033'; then
  bad "logo nao deve emitir ANSI em UI_COLOR_MODE=none"
else
  ok "logo sem ANSI em UI_COLOR_MODE=none"
fi

echo "== 18. Paridade bootstrap vs common/normalize (validacao de branch e voltar) =="
PARITY_OK=1
for sample in "release" "dev" "feature/arm64" "-invalida" "../traversal" "ok_1.0" ""; do
  bs_rc=0; lb_rc=0
  (
    eval "$(sed -n '/^is_valid_branch_syntax()/,/^}/p' "$LINUX_DIR/bootstrap_install_discovery.sh")"
    is_valid_branch_syntax "$sample"
  ) || bs_rc=$?
  is_valid_install_branch_syntax "$sample" || lb_rc=$?
  if [[ "$bs_rc" != "$lb_rc" ]]; then
    bad "divergencia de sintaxe de branch para '$sample': bootstrap=$bs_rc lib=$lb_rc"
    PARITY_OK=0
  fi
done
[[ "$PARITY_OK" -eq 1 ]] && ok "paridade is_valid_branch_syntax OK"

echo "== 19. resolve_apply_system_updates_value respeita discovery.env e default 0 no update =="
UPDATE_ENV="$TEST_TMP/update_os.env"
echo "DISCOVERY_APPLY_SYSTEM_UPDATES=1" > "$UPDATE_ENV"
expect_eq "$(LOG_CONTEXT=update DISCOVERY_APPLY_SYSTEM_UPDATES='' DISCOVERY_ENV_FILE="$UPDATE_ENV" resolve_apply_system_updates_value)" "1" "modo update respeita DISCOVERY_APPLY_SYSTEM_UPDATES=1 gravado no discovery.env"
echo "DISCOVERY_APPLY_SYSTEM_UPDATES=0" > "$UPDATE_ENV"
expect_eq "$(LOG_CONTEXT=update DISCOVERY_APPLY_SYSTEM_UPDATES='' DISCOVERY_ENV_FILE="$UPDATE_ENV" resolve_apply_system_updates_value)" "0" "modo update respeita DISCOVERY_APPLY_SYSTEM_UPDATES=0 gravado no discovery.env"
expect_eq "$(LOG_CONTEXT=update DISCOVERY_APPLY_SYSTEM_UPDATES='' DISCOVERY_ENV_FILE="$TEST_TMP/nao_existe.env" resolve_apply_system_updates_value)" "0" "modo update sem discovery.env desabilita apt upgrade por padrao"

echo "== 20. ensure_installer_user_from_root nao chama chpasswd sem senha =="
cat > "$BIN/useradd" <<'STUB'
#!/bin/bash
exit 0
STUB
cat > "$BIN/usermod" <<'STUB'
#!/bin/bash
echo "usermod $*" >> "$TEST_TMP/user_ops.log"
exit 0
STUB
cat > "$BIN/chpasswd" <<'STUB'
#!/bin/bash
echo "chpasswd" >> "$TEST_TMP/user_ops.log"
exit 0
STUB
cat > "$BIN/getent" <<'STUB'
#!/bin/bash
echo "sudo:x:27:discovery"
exit 0
STUB
cat > "$BIN/id" <<'STUB'
#!/bin/bash
if [[ "$1" == "-u" ]]; then echo 1001; exit 0; fi
if [[ "$1" == "-nG" ]]; then echo "discovery sudo"; exit 0; fi
exit 0
STUB
chmod +x "$BIN/useradd" "$BIN/usermod" "$BIN/chpasswd" "$BIN/getent" "$BIN/id"
rm -f "$TEST_TMP/user_ops.log"
ensure_installer_user_from_root "discovery" "" >/dev/null 2>&1
if [[ -f "$TEST_TMP/user_ops.log" ]] && grep -q "chpasswd" "$TEST_TMP/user_ops.log"; then
  bad "ensure_installer_user_from_root chamou chpasswd indevidamente"
else
  ok "ensure_installer_user_from_root preservou senha de usuario existente"
fi

echo "== 21. run_update_stage preserva variaveis globais mesmo com viewport/log ativos =="
TUI_VIEWPORT_ACTIVE=1
DISCOVERY_INSTALLER_LOG_FILE="$TEST_TMP/stage_var_test.log"
tui_viewport_render_header() { return 0; }
STAGE_MUTATED_VAR=""
_mutate_stage_var() { STAGE_MUTATED_VAR="persisted_in_parent"; }
UPDATE_STAGE_RESULTS=()
UPDATE_STAGE_INDEX=0
UPDATE_STAGE_TOTAL=1
run_update_stage "mut" "Testa preservacao de estado" _mutate_stage_var >/dev/null 2>&1
TUI_VIEWPORT_ACTIVE=0
expect_eq "$STAGE_MUTATED_VAR" "persisted_in_parent" "run_update_stage executa no shell atual (sem perda de estado por subshell)"

echo "== 22. Regex de mascaramento nao mascara *PATH mas mascara PAT/PRIVATE_KEY/API_KEY =="
MASK_RE='PASSWORD|PASSWD|SEED|TOKEN|SECRET|EAB|HMAC|SIGNINGKEY|CONNECTIONSTRINGS|PRIVATEKEY|PRIVATE_KEY|ACCESS_KEY|ACCESSKEY|API_KEY|APIKEY|(^|_)PAT($|_)'
[[ "AGENTPACKAGE__PROFILES__LINUX__BINARYPATH" =~ $MASK_RE ]] && bad "falso positivo em BINARYPATH" || ok "nao mascara BINARYPATH"
[[ "GITHUB_PAT" =~ $MASK_RE ]] && ok "mascara GITHUB_PAT" || bad "deveria mascarar GITHUB_PAT"
[[ "SSH_PRIVATE_KEY" =~ $MASK_RE ]] && ok "mascara SSH_PRIVATE_KEY" || bad "deveria mascarar SSH_PRIVATE_KEY"
[[ "EXTERNAL_API_KEY" =~ $MASK_RE ]] && ok "mascara EXTERNAL_API_KEY" || bad "deveria mascarar EXTERNAL_API_KEY"

echo "== 23. _strip_ansi remove sequencias SGR e modo privado DEC (?25h) =="
CLEAN_ANSI="$(printf '\033[36mhello\033[0m\033[?25h' | _strip_ansi)"
expect_eq "$CLEAN_ANSI" "hello" "_strip_ansi remove SGR e ?25h"

echo "== 24. i18n: normalize_installer_lang, catalogo pt-BR/en-US e paridade de chaves =="
# shellcheck source=../lib/i18n.sh
source "$LINUX_DIR/lib/i18n.sh"
expect_eq "$(normalize_installer_lang "en")" "en-US" "en -> en-US"
expect_eq "$(normalize_installer_lang "1")" "en-US" "1 -> en-US"
expect_eq "$(normalize_installer_lang "pt")" "pt-BR" "pt -> pt-BR"
expect_eq "$(normalize_installer_lang "2")" "pt-BR" "2 -> pt-BR"
expect_eq "$(normalize_installer_lang "invalid")" "" "invalid -> empty"

load_installer_lang_catalog "en-US"
expect_eq "$(t menu_mode_title)" "Operation Mode" "t() em en-US traduz menu_mode_title"
expect_eq "$(t menu_opt_3_locked dev)" "Update existing installation (locked branch: dev)" "t() em en-US formata placeholders"

load_installer_lang_catalog "pt-BR"
expect_eq "$(t menu_mode_title)" "Modo de Operacao" "t() em pt-BR traduz menu_mode_title"

PT_KEYS="$(grep -oE '\[[a-z0-9_]+\]=' "$LINUX_DIR/lib/i18n/pt-BR.sh" | sort)"
EN_KEYS="$(grep -oE '\[[a-z0-9_]+\]=' "$LINUX_DIR/lib/i18n/en-US.sh" | sort)"
if [[ "$PT_KEYS" == "$EN_KEYS" ]]; then
  ok "paridade 100% de chaves entre pt-BR.sh e en-US.sh"
else
  bad "divergencia de chaves entre pt-BR.sh e en-US.sh"
fi

echo
if [[ "$FAILED" -eq 0 ]]; then
  echo "TODOS OS TESTES DE MELHORIAS PASSARAM"
else
  echo "HOUVE FALHAS NOS TESTES"
  exit 1
fi
