#!/usr/bin/env bash
#
# Runner de testes standalone — NÃO requer bats. Usa as mesmas funções do
# pqz (sourced). Para a suíte completa/CI, prefira bats:
#   bats tests/pequizero.bats
#
# Uso: ./tests/run_tests.sh
#
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$SCRIPT_DIR/pqz"

PASS=0 FAIL=0
ok()   { echo "  ok   - $1"; PASS=$((PASS+1)); }
no()   { echo "  FAIL - $1"; FAIL=$((FAIL+1)); }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
BASE_DIR="$TMP"

echo "build_command (usa S_PATH como cd)"
LOCAL_VARS=()
S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(srv) S_BUILD=("") S_PROFILE=("") S_JVM=("") S_WAIT=(true)
out="$(build_command 0)"
check "cd usa o caminho da API"        '[[ "$out" == *"cd \"/ws/p\""* ]]'
check "clean install do módulo -pl -am" '[[ "$out" == *"mvn -pl srv -am clean install -DskipTests"* ]]'
check "run com -pl do módulo"          '[[ "$out" == *"mvn -pl srv spring-boot:run"* ]]'

S_BUILD=("core,a"); out="$(build_command 0)"
check "clean install c/ build_modules" '[[ "$out" == *"mvn -pl core,a -am clean install"* ]]'

S_BUILD=(""); S_MOD=(""); out="$(build_command 0)"
check "projeto todo: clean install"    '[[ "$out" == *"mvn clean install -DskipTests"* ]]'
S_MOD=(srv); out="$(SKIP_CLEAN=1 build_command 0)"
check "SKIP_CLEAN=1 pula o clean"      '[[ "$out" == *"mvn -pl srv -am install -DskipTests"* && "$out" != *clean* ]]'
S_MOD=(srv)

S_BUILD=(""); S_PROFILE=("local"); out="$(build_command 0)"
check "adiciona profile"               '[[ "$out" == *"profiles=local"* ]]'

echo "segurança (P0.1 / vazamento)"
S_PROFILE=(""); S_JVM=('-Dx=$(touch '"$TMP"'/pwned)'); rm -f "$TMP/pwned"
out="$(build_command 0)"
check "injeção \$(...) NÃO executa"     '[ ! -f "$TMP/pwned" ]'
check "\$(...) fica literal"            '[[ "$out" == *"\$(touch"* ]]'

# TOKEN e fl são consumidos dentro dos asserts (avaliados por eval no 'check').
LOCAL_VARS=(TOKEN)
# shellcheck disable=SC2034
TOKEN="segredo123"
S_JVM=('-Dt=$TOKEN'); S_NAME=(s)
out="$(build_command 0)"
check "valor não vaza no comando"       '[[ "$out" != *"segredo123"* ]]'
# shellcheck disable=SC2034
fl="$(service_env_flags 0)"
check "env flag injeta a variável"      '[[ "$fl" == *"TOKEN=segredo123"* ]]'

echo "load_services (formato + migração)"
BASE_DIR="/ws"
CONF_FILE="$TMP/c.conf"
printf 'ok|p|m|true\n' > "$CONF_FILE"          # 4 campos: inválido
( load_services ) 2>/dev/null
check "rejeita nº de campos inválido"   '[ $? -ne 0 ]'
printf 'ok|/ws/p|p|m||||true\n' > "$CONF_FILE"; load_services 2>/dev/null
check "aceita 8 campos (novo)"          '[ "${#S_NAME[@]}" -eq 1 ] && [ "${S_PATH[0]}" = "/ws/p" ]'
printf 'old|p|m||||true\n' > "$CONF_FILE"; load_services 2>/dev/null
check "migra 7 campos -> path=BASE/proj" '[ "${S_PATH[0]}" = "/ws/p" ]'
check "migração regrava 8 campos no conf" 'grep -q "old|/ws/p|p|" "$CONF_FILE"'
printf 'x|/ws/p|p|m||||talvez\n' > "$CONF_FILE"; load_services 2>/dev/null
check "wait inválido -> false"          '[ "${S_WAIT[0]}" = "false" ]'

echo "remove_one_service"
CONF_FILE="$TMP/r.conf"
printf 'a|/ws/a|a|m||||true\nb|/ws/b|b|m||||true\nc|/ws/c|c|m||||true\n' > "$CONF_FILE"
load_services 2>/dev/null
remove_one_service 1 <<<'s' >/dev/null    # remove o do meio (b), confirmando
check "remove do meio (sobra a,c)"      '[ "${S_NAME[*]}" = "a c" ]'
check "arrays alinhados após remover"   '[ "${S_PATH[*]}" = "/ws/a /ws/c" ]'
check "conf regravado sem o removido"   '! grep -q "^b|" "$CONF_FILE"'
remove_one_service 0 <<<'n' >/dev/null    # cancela
check "cancelar (N) mantém"             '[ "${#S_NAME[@]}" -eq 2 ]'

echo "edit_one_service (sem tty: cada linha é o valor final; vazia = limpa)"
CONF_FILE="$TMP/e.conf"
printf 'a|/ws/a|a|srv|core|local|-Dx=1|true\nb|/ws/b|b|m||||true\n' > "$CONF_FILE"
load_services 2>/dev/null
edit_one_service 0 >/dev/null 2>&1 <<'EOF'
a-novo
/ws/novo
srv
core


false
s
EOF
check "renomeia o serviço"              '[ "${S_NAME[0]}" = "a-novo" ]'
check "muda o path"                     '[ "${S_PATH[0]}" = "/ws/novo" ]'
check "apaga profile e jvm_args"        '[ -z "${S_PROFILE[0]}" ] && [ -z "${S_JVM[0]}" ]'
check "conf regravado com os novos valores" 'grep -q "^a-novo|/ws/novo|a|srv|core|||false$" "$CONF_FILE"'
edit_one_service 0 >/dev/null 2>&1 <<'EOF'
b
a2
/ws/novo
srv
core


false
s
EOF
check "nome duplicado é rejeitado"      '[ "${S_NAME[0]}" = "a2" ]'
edit_one_service 0 >/dev/null 2>&1 <<'EOF'
a2
/ws/novo
srv
core
tem|pipe

false
EOF
check "campo com '|' não é gravado"     '[ -z "${S_PROFILE[0]}" ]'

echo "scan_executable_modules (módulo aninhado)"
WS="$TMP/ws"
mkdir -p "$WS/proj/apps/web"
printf '<project><packaging>pom</packaging></project>\n' > "$WS/proj/pom.xml"
printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
  > "$WS/proj/apps/web/pom.xml"
BASE_DIR="$WS"
S_NAME=() S_PATH=() S_MOD=()
scan_executable_modules
check "detecta módulo aninhado"         '[ "${#SCAN_MOD[@]}" -eq 1 ] && [ "${SCAN_MOD[0]}" = "apps/web" ]'
check "path é a raiz do projeto"        '[ "${SCAN_PATH[0]:-}" = "$WS/proj" ]'

echo "service_key (dedup normalizada)"
check "barra final == sem barra"        '[ "$(service_key "/ws/a//" srv)" = "$(service_key /ws/a srv)" ]'
check "módulo com barras/espaço iguala" '[ "$(service_key /ws/a "/apps/web/")" = "$(service_key /ws/a "apps/ web")" ]'
check "módulo '.' == raiz (vazio)"      '[ "$(service_key /ws/a .)" = "$(service_key /ws/a "")" ]'
mkdir -p "$TMP/sl/real"; ln -sfn "$TMP/sl/real" "$TMP/sl/link"
check "symlink == caminho real"         '[ "$(service_key "$TMP/sl/link" srv)" = "$(service_key "$TMP/sl/real" srv)" ]'

# Já cadastrado, mas escrito de outra forma: não deve reaparecer como novo.
S_NAME=(web) S_PATH=("$WS/proj/") S_MOD=("apps/web/")
scan_executable_modules
check "cadastrado c/ barra final não reaparece" '[ "${#SCAN_MOD[@]}" -eq 0 ]'

ln -sfn "$WS/proj" "$WS/proj-link"
S_NAME=(web) S_PATH=("$WS/proj-link") S_MOD=("apps/web")
scan_executable_modules
check "cadastrado via symlink não reaparece"    '[ "${#SCAN_MOD[@]}" -eq 0 ]'
rm -f "$WS/proj-link"

echo "scan_executable_modules (pasta 'scripts' no primeiro nível)"
WS2="$TMP/ws-scripts"
mkdir -p "$WS2/scripts" "$WS2/sem-pom"
printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
  > "$WS2/scripts/pom.xml"
printf 'nao sou maven\n' > "$WS2/sem-pom/algum-script.sh"
BASE_DIR="$WS2"
S_NAME=() S_PATH=() S_MOD=()
scan_executable_modules
check "projeto maven chamado 'scripts' é detectado" \
  '[ "${#SCAN_MOD[@]}" -eq 1 ] && [ "${SCAN_PROJ[0]:-}" = "scripts" ] && [ -z "${SCAN_MOD[0]}" ]'
check "pasta sem pom.xml é ignorada"    '[ "${SCAN_PATH[0]:-}" = "$WS2/scripts" ]'
BASE_DIR="$WS"

echo "registro em lote ([A] do menu [N])"
S_NAME=(web)
check "nome livre é mantido"            '[ "$(S_NAME=(outro); unique_service_name web proj)" = "web" ]'
check "colisão prefixa o projeto"       '[ "$(unique_service_name web proj)" = "proj-web" ]'
check "colisão com pendente prefixa"    '[ "$(S_NAME=(); unique_service_name web proj web)" = "proj-web" ]'
check "colisão dupla usa sufixo"        '[ "$(S_NAME=(web proj-web); unique_service_name web proj)" = "proj-web-2" ]'

CONF_FILE="$TMP/b.conf"
: > "$CONF_FILE"; load_services 2>/dev/null
SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=("srv" "")
add_modules_bulk 0 1 <<<'s' >/dev/null
check "registra todos os selecionados"  '[ "${#S_NAME[@]}" -eq 2 ]'
check "nome vem do módulo"              '[ "${S_NAME[0]}" = "srv" ]'
check "módulo na raiz usa o projeto"    '[ "${S_NAME[1]}" = "b" ]'
check "defaults: wait=true, sem profile" '[ "${S_WAIT[0]}" = "true" ] && [ -z "${S_PROFILE[0]}" ]'
check "conf gravado em 8 campos"        'grep -q "^srv|/ws/a|a|srv||||true$" "$CONF_FILE"'

: > "$CONF_FILE"; load_services 2>/dev/null
SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=(web web)
add_modules_bulk 0 1 <<<'s' >/dev/null
check "desambigua módulos homônimos"    '[ "${S_NAME[0]}" = "web" ] && [ "${S_NAME[1]}" = "b-web" ]'

: > "$CONF_FILE"; load_services 2>/dev/null
SCAN_PATH=(/ws/a) SCAN_PROJ=(a) SCAN_MOD=(srv)
add_modules_bulk 0 <<<'n' >/dev/null
check "cancelar (n) não grava nada"     '[ "${#S_NAME[@]}" -eq 0 ] && [ ! -s "$CONF_FILE" ]'

: > "$CONF_FILE"; load_services 2>/dev/null
SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=("we|b" srv)
add_modules_bulk 0 1 <<<'s' >/dev/null 2>&1
check "pula caminho com '|'"            '[ "${#S_NAME[@]}" -eq 1 ] && [ "${S_NAME[0]}" = "srv" ]'

echo "grupos (load/save + expand_selection)"
CONF_FILE="$TMP/g.conf"
printf 'a|/ws/a|a|m||||true\nb|/ws/b|b|m||||true\nc|/ws/c|c|m||||true\nd|/ws/d|d|m||||true\n' > "$CONF_FILE"
load_services 2>/dev/null
GROUPS_FILE="$TMP/groups.conf"

G_NAME=(g1) G_ITEMS=("c|a|b"); save_groups
check "save_groups grava nome|apis"     'grep -q "^g1|c|a|b$" "$GROUPS_FILE"'
G_NAME=() G_ITEMS=(); load_groups 2>/dev/null
check "load_groups relê o grupo"        '[ "${#G_NAME[@]}" -eq 1 ] && [ "${G_ITEMS[0]}" = "c|a|b" ]'

printf 'espacos |  c | a  \n#comentario\n\nsem_pipe\nvazio|  |\n' > "$GROUPS_FILE"
load_groups 2>/dev/null
check "load_groups apara espaços"       '[ "${G_NAME[0]}" = "espacos" ] && [ "${G_ITEMS[0]}" = "c|a" ]'
check "ignora linha sem '|' e vazia"    '[ "${#G_NAME[@]}" -eq 1 ]'

G_NAME=(ordem) G_ITEMS=("c|a|b")
check "expand: grupo respeita a ordem"  'expand_selection "g1" && [ "${SEL_IDX[*]}" = "2 0 1" ]'
check "expand: grupo + números soltos"  'expand_selection "g1 4" && [ "${SEL_IDX[*]}" = "2 0 1 3" ]'
check "expand: número antes do grupo"   'expand_selection "4 g1" && [ "${SEL_IDX[*]}" = "3 2 0 1" ]'
check "expand: não repete o que já veio" 'expand_selection "3 g1" && [ "${SEL_IDX[*]}" = "2 0 1" ]'
check "expand: gN inexistente avisa"    '! expand_selection "g9" 2>/dev/null; [ "$SEL_WARNED" -eq 1 ]'
check "expand: token lixo é ignorado"   'expand_selection "x 2" 2>/dev/null && [ "${SEL_IDX[*]}" = "1" ] && [ "$SEL_WARNED" -eq 1 ]'
check "expand: só números segue igual"  'expand_selection "2 1" && [ "${SEL_IDX[*]}" = "1 0" ]'

G_NAME=(g1) G_ITEMS=("c|a|b")
check "group_numbers p/ pré-preencher"  '[ "$(group_numbers 0)" = "3 1 2" ]'
check "group_count conta as APIs"       '[ "$(group_count 0)" = "3" ]'

G_NAME=(g1 g2) G_ITEMS=("c|a|b" "a"); save_groups
groups_rename_service a a-novo >/dev/null
check "rename propaga para os grupos"   '[ "${G_ITEMS[0]}" = "c|a-novo|b" ] && [ "${G_ITEMS[1]}" = "a-novo" ]'
check "rename regrava o groups.conf"    'grep -q "^g1|c|a-novo|b$" "$GROUPS_FILE"'

G_NAME=(g1 g2) G_ITEMS=("c|a|b" "a"); save_groups
groups_drop_service a >/dev/null 2>&1
check "remove tira a API dos grupos"    '[ "${G_ITEMS[0]}" = "c|b" ]'
check "grupo que esvaziou é descartado" '[ "${#G_NAME[@]}" -eq 1 ] && [ "${G_NAME[0]}" = "g1" ]'

G_NAME=(g1) G_ITEMS=("c|sumiu|b")
check "API órfã no grupo é pulada"      'expand_selection "g1" 2>/dev/null && [ "${SEL_IDX[*]}" = "2 1" ] && [ "$SEL_WARNED" -eq 1 ]'
check "group_summary marca a órfã"      '[[ "$(group_summary 0 0)" == *"sumiu(?)"* ]]'

echo "trim"
check "trim apara pontas"               '[ "$(trim "  a b  ")" = "a b" ]'

echo "resolve_path (portável, sem readlink -f)"
mkdir -p "$TMP/rp/real/sub" "$TMP/rp/links"
: > "$TMP/rp/real/sub/pqz"
ln -sfn "../real/sub/pqz" "$TMP/rp/links/rel"
ln -sfn "$TMP/rp/links/rel" "$TMP/rp/links/chain"
ln -sfn "$TMP/rp/real" "$TMP/rp/dirlink"
# shellcheck disable=SC2034
real_pqz="$(cd -P "$TMP/rp/real/sub" && pwd -P)/pqz"
check "arquivo regular devolve caminho real" '[ "$(resolve_path "$TMP/rp/real/sub/pqz")" = "$real_pqz" ]'
check "symlink relativo resolve até o alvo"  '[ "$(resolve_path "$TMP/rp/links/rel")" = "$real_pqz" ]'
check "symlinks encadeados resolvem"         '[ "$(resolve_path "$TMP/rp/links/chain")" = "$real_pqz" ]'
check "arquivo dentro de dir symlink resolve" '[ "$(resolve_path "$TMP/rp/dirlink/sub/pqz")" = "$real_pqz" ]'

echo "resolve_conf_dir (onde ficam os .conf)"
# Cada caso monta um SCRIPT_DIR falso e reexecuta a resolução.
resolve_in() {  # $1 = SCRIPT_DIR falso, $2 = XDG_CONFIG_HOME falso
  ( SCRIPT_DIR="$1" XDG_CONFIG_HOME="$2"
    CONF_DIR="$SCRIPT_DIR"
    CONF_FILE="$CONF_DIR/services.conf"
    LOCAL_CONF="$CONF_DIR/services.local.conf"
    GROUPS_FILE="$CONF_DIR/groups.conf"
    resolve_conf_dir
    echo "$CONF_DIR" )
}

mkdir -p "$TMP/clone" "$TMP/clone/.git" "$TMP/bin" "$TMP/legado" "$TMP/xdg"
: > "$TMP/clone/README.md"
: > "$TMP/legado/services.conf"

check "clone (.git) mantém config ao lado"  '[ "$(resolve_in "$TMP/clone" "$TMP/xdg")" = "$TMP/clone" ]'
check "instalado no PATH vai para o XDG"    '[ "$(resolve_in "$TMP/bin" "$TMP/xdg")" = "$TMP/xdg/pequizero" ]'
check "config antiga ao lado é respeitada"  '[ "$(resolve_in "$TMP/legado" "$TMP/xdg")" = "$TMP/legado" ]'
check "resolve_conf_dir não cria diretório" '[ ! -d "$TMP/xdg/pequizero" ]'

echo "is_repo_install"
check "detecta .git"                    '( SCRIPT_DIR="$TMP/clone"; is_repo_install )'
check "detecta README+tests sem .git"   '( rm -rf "$TMP/clone/.git"; mkdir -p "$TMP/clone/tests"; SCRIPT_DIR="$TMP/clone"; is_repo_install )'
check "README solto não é repositório"  '( : > "$TMP/bin/README.md"; SCRIPT_DIR="$TMP/bin"; ! is_repo_install )'
check "não confunde diretório do PATH"  '( SCRIPT_DIR="$TMP/bin"; ! is_repo_install )'

echo "tmux_version_code (piso do -e por versão)"
vcode() { eval "tmux() { echo \"$1\"; }"; tmux_version_code; }
check "3.2a -> 302"                     '[ "$(vcode "tmux 3.2a")" = "302" ]'
check "3.0a -> 300"                     '[ "$(vcode "tmux 3.0a")" = "300" ]'
check "2.7 -> 207"                      '[ "$(vcode "tmux 2.7")" = "207" ]'
check "next-3.4 -> 304"                 '[ "$(vcode "tmux next-3.4")" = "304" ]'
check "3.10 > 3.2 (ordena numérico)"    '[ "$(vcode "tmux 3.10")" -gt "$(vcode "tmux 3.2")" ]'
check "saída ilegível -> 0 (não bloqueia)" '[ "$(vcode "lixo")" = "0" ]'
unset -f tmux

echo "portão do tmux -e (só cobra quando o serviço injeta variáveis)"
mkdir -p "$TMP/svc"
S_NAME=(svc) S_PATH=("$TMP/svc") S_PROJ=(p) S_MOD=("") S_BUILD=("") S_PROFILE=("") S_WAIT=(false)
S_JVM=('-Dtoken=$SEGREDO'); LOCAL_VARS=(SEGREDO)
# consumida por service_env_flags via nome, não por referência direta
# shellcheck disable=SC2034
SEGREDO="xyz"
gate() {  # $1 = versão do tmux, $2 = 0 se a sessão já existe
  eval "tmux() { case \"\$1\" in -V) echo \"$1\";; has-session) return $2;; *) return 0;; esac; }"
  start_service 0 >/dev/null 2>&1
}
check "3.0a + variável + sessão nova barra"   '! gate "tmux 3.0a" 1'
check "3.0a + variável + sessão existente ok" 'gate "tmux 3.0a" 0'
check "3.2a + variável + sessão nova ok"      'gate "tmux 3.2a" 1'
S_JVM=("")
check "2.7 sem variáveis passa (não usa -e)"  'gate "tmux 2.7" 1'
unset -f tmux gate

echo "integridade do download (--update)"
# O mesmo par de checagens que o self_update aplica antes de instalar.
head -30 "$SCRIPT_DIR/pqz" > "$TMP/truncado.sh"
check "sintaxe válida mas truncado é barrado" \
  'bash -n "$TMP/truncado.sh" 2>/dev/null && ! grep -q "^  main \"\$@\"$" "$TMP/truncado.sh"'
check "script completo passa nas duas"  \
  'bash -n "$SCRIPT_DIR/pqz" && grep -q "^  main \"\$@\"$" "$SCRIPT_DIR/pqz"'

echo ""
echo "Resultado: $PASS ok, $FAIL falhas."
[ "$FAIL" -eq 0 ]
