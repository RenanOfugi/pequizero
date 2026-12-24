#!/usr/bin/env bats
#
# Testes do pqz. Requer bats-core (https://github.com/bats-core/bats-core).
#   Instalar:  sudo apt install bats   (ou)  brew install bats-core
#   Rodar:     bats tests/pequizero.bats
#
# O script é "sourced" (graças ao guard `if [[ BASH_SOURCE == $0 ]]` no final),
# então as funções ficam disponíveis sem executar o menu. mvn/tmux/java não são
# chamados aqui — testamos apenas as funções puras (parsing, montagem, validação).

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../pqz"
  source "$SCRIPT"
  BASE_DIR="$BATS_TEST_TMPDIR"
  LOCAL_VARS=()
}

# --- build_command --------------------------------------------------------

@test "build_command: build do módulo (-pl -am clean install) quando build_modules vazio" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(srv) S_BUILD=("") S_PROFILE=("") S_JVM=("")
  run build_command 0
  [[ "$output" == *'cd "/ws/p"'* ]]
  [[ "$output" == *"mvn -pl srv -am clean install -DskipTests"* ]]
  [[ "$output" == *"mvn -pl srv spring-boot:run"* ]]
}

@test "build_command: build full quando modulo e build_modules vazios" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=("") S_BUILD=("") S_PROFILE=("") S_JVM=("")
  run build_command 0
  [[ "$output" == *"mvn clean install -DskipTests"* ]]
}

@test "build_command: usa -pl no install quando build_modules definido" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(a) S_BUILD=("core,security,a") S_PROFILE=("") S_JVM=("")
  run build_command 0
  [[ "$output" == *"mvn -pl core,security,a -am clean install"* ]]
}

@test "build_command: SKIP_CLEAN=1 volta ao build incremental (sem clean)" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(srv) S_BUILD=("") S_PROFILE=("") S_JVM=("")
  SKIP_CLEAN=1 run build_command 0
  [[ "$output" == *"mvn -pl srv -am install -DskipTests"* ]]
  [[ "$output" != *"clean"* ]]
}

@test "build_command: adiciona profile quando definido" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(a) S_BUILD=("") S_PROFILE=("local") S_JVM=("")
  run build_command 0
  [[ "$output" == *"-Dspring-boot.run.profiles=local"* ]]
}

@test "build_command: REGRESSÃO P0.1 — \$(...) no jvm_args NÃO é executado" {
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(a) S_BUILD=("") S_PROFILE=("") S_WAIT=(true)
  S_JVM=('-Dx=$(touch '"$BATS_TEST_TMPDIR"'/pwned)')
  run build_command 0
  [ ! -f "$BATS_TEST_TMPDIR/pwned" ]            # nada foi executado
  [[ "$output" == *'$(touch'* ]]                # ficou literal
}

@test "build_command: valor de variável NÃO vaza no comando" {
  LOCAL_VARS=(TOKEN)
  TOKEN="segredo123"
  S_PATH=(/ws/p) S_PROJ=(p) S_MOD=(a) S_BUILD=("") S_PROFILE=("") S_JVM=('-Dt=$TOKEN')
  run build_command 0
  [[ "$output" != *"segredo123"* ]]             # valor não aparece
  [[ "$output" == *'-Dt=$TOKEN'* ]]             # referência literal
}

# --- service_env_flags ----------------------------------------------------

@test "service_env_flags: injeta variável referenciada que está definida" {
  LOCAL_VARS=(TOKEN) ; TOKEN="abc"
  S_NAME=(s) S_JVM=('-Dt=$TOKEN')
  run service_env_flags 0
  [[ "$output" == *"-e"* ]]
  [[ "$output" == *"TOKEN=abc"* ]]
}

@test "service_env_flags: ignora variável não referenciada" {
  LOCAL_VARS=(TOKEN OUTRA) ; TOKEN="abc" OUTRA="x"
  S_NAME=(s) S_JVM=('-Dt=$TOKEN')
  run service_env_flags 0
  [[ "$output" != *"OUTRA"* ]]
}

# --- load_services (parsing + validação) ----------------------------------

@test "load_services: rejeita linha com nº de campos inválido" {
  CONF_FILE="$BATS_TEST_TMPDIR/c.conf"
  printf 'ok|p|true\n' > "$CONF_FILE"   # 3 campos
  run load_services
  [ "$status" -ne 0 ]
  [[ "$output" == *"campos (esperado 7 ou 8)"* ]]
}

@test "load_services: aceita 8 campos (novo formato com path)" {
  CONF_FILE="$BATS_TEST_TMPDIR/c.conf"
  printf 'ok|/ws/p|p|m||||true\n' > "$CONF_FILE"
  load_services
  [ "${#S_NAME[@]}" -eq 1 ]
  [ "${S_NAME[0]}" = "ok" ]
  [ "${S_PATH[0]}" = "/ws/p" ]
  [ "${S_WAIT[0]}" = "true" ]
}

@test "load_services: MIGRA 7 campos -> path = BASE_DIR/projeto" {
  BASE_DIR="/ws"
  CONF_FILE="$BATS_TEST_TMPDIR/c.conf"
  printf 'old|p|m||||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  [ "${S_PATH[0]}" = "/ws/p" ]
  grep -q 'old|/ws/p|p|' "$CONF_FILE"     # conf regravado em 8 campos
}

@test "load_services: wait inválido vira false com aviso" {
  CONF_FILE="$BATS_TEST_TMPDIR/c.conf"
  printf 'ok|/ws/p|p|m||||talvez\n' > "$CONF_FILE"
  load_services 2>/dev/null
  [ "${S_WAIT[0]}" = "false" ]
}

@test "load_services: ignora comentários e linhas em branco" {
  CONF_FILE="$BATS_TEST_TMPDIR/c.conf"
  printf '# comentário\n\nok|/ws/p|p|m||||true\n' > "$CONF_FILE"
  load_services
  [ "${#S_NAME[@]}" -eq 1 ]
}

# --- remove_one_service ---------------------------------------------------

@test "remove_one_service: remove do meio e realinha os arrays" {
  CONF_FILE="$BATS_TEST_TMPDIR/r.conf"
  printf 'a|/ws/a|a|m||||true\nb|/ws/b|b|m||||true\nc|/ws/c|c|m||||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  remove_one_service 1 <<<'s' >/dev/null      # remove 'b', confirma
  [ "${S_NAME[*]}" = "a c" ]
  [ "${S_PATH[*]}" = "/ws/a /ws/c" ]
  run grep -c '^b|' "$CONF_FILE"
  [ "$output" -eq 0 ]
}

@test "remove_one_service: cancelar (N) mantém o serviço" {
  CONF_FILE="$BATS_TEST_TMPDIR/r.conf"
  printf 'a|/ws/a|a|m||||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  remove_one_service 0 <<<'n' >/dev/null
  [ "${#S_NAME[@]}" -eq 1 ]
}

# --- edit_one_service -------------------------------------------------------
# Sem tty o 'read -e -i' não pré-preenche: cada linha do heredoc é o valor
# final do campo (linha vazia = campo limpo).

@test "edit_one_service: renomeia, muda path e apaga profile/jvm_args" {
  CONF_FILE="$BATS_TEST_TMPDIR/e.conf"
  printf 'a|/ws/a|a|srv|core|local|-Dx=1|true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  edit_one_service 0 >/dev/null 2>&1 <<'EOF'
a-novo
/ws/novo
srv
core


false
s
EOF
  [ "${S_NAME[0]}" = "a-novo" ]
  [ "${S_PATH[0]}" = "/ws/novo" ]
  [ -z "${S_PROFILE[0]}" ]
  [ -z "${S_JVM[0]}" ]
  [ "${S_WAIT[0]}" = "false" ]
  grep -q '^a-novo|/ws/novo|a|srv|core|||false$' "$CONF_FILE"
}

@test "edit_one_service: rejeita nome duplicado e re-pergunta" {
  CONF_FILE="$BATS_TEST_TMPDIR/e.conf"
  printf 'a|/ws/a|a|m||||true\nb|/ws/b|b|m||||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  edit_one_service 0 >/dev/null 2>&1 <<'EOF'
b
a2
/ws/a
m


x
true
s
EOF
  [ "${S_NAME[0]}" = "a2" ]
  [ "${S_JVM[0]}" = "x" ]
}

@test "edit_one_service: campo com '|' não é gravado" {
  CONF_FILE="$BATS_TEST_TMPDIR/e.conf"
  printf 'a|/ws/a|a|m||local||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  edit_one_service 0 >/dev/null 2>&1 <<'EOF'
a
/ws/a
m

tem|pipe

true
EOF
  [ "${S_PROFILE[0]}" = "local" ]
}

# --- scan_executable_modules ------------------------------------------------

@test "scan: detecta módulo aninhado com -pl relativo" {
  local ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/proj/apps/web"
  printf '<project><packaging>pom</packaging></project>\n' > "$ws/proj/pom.xml"
  printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
    > "$ws/proj/apps/web/pom.xml"
  BASE_DIR="$ws"
  S_NAME=() S_PATH=() S_MOD=()
  scan_executable_modules
  [ "${#SCAN_MOD[@]}" -eq 1 ]
  [ "${SCAN_MOD[0]}" = "apps/web" ]
  [ "${SCAN_PATH[0]}" = "$ws/proj" ]
}

@test "service_key: barra final e barras duplicadas dão a mesma chave" {
  run service_key "/ws/a//" "srv"
  local a="$output"
  run service_key "/ws/a" "srv"
  [ "$output" = "$a" ]
}

@test "service_key: módulo com barra sobrando ou espaço normaliza igual" {
  run service_key "/ws/a" "/apps/web/"
  local a="$output"
  run service_key "/ws/a" "apps/ web"
  [ "$output" = "$a" ]
}

@test "service_key: módulo raiz como '.' equivale a vazio" {
  run service_key "/ws/a" "."
  local a="$output"
  run service_key "/ws/a" ""
  [ "$output" = "$a" ]
}

@test "service_key: symlink e caminho real dão a mesma chave" {
  local ws="$BATS_TEST_TMPDIR/sl"
  mkdir -p "$ws/real"
  ln -s "$ws/real" "$ws/link"
  run service_key "$ws/link" "srv"
  local a="$output"
  run service_key "$ws/real" "srv"
  [ "$output" = "$a" ]
}

@test "scan: cadastrado com barra final não reaparece como novo" {
  local ws="$BATS_TEST_TMPDIR/ws2"
  mkdir -p "$ws/proj/apps/web"
  printf '<project><packaging>pom</packaging></project>\n' > "$ws/proj/pom.xml"
  printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
    > "$ws/proj/apps/web/pom.xml"
  BASE_DIR="$ws"
  S_NAME=(web) S_PATH=("$ws/proj/") S_MOD=("apps/web/")
  scan_executable_modules
  [ "${#SCAN_MOD[@]}" -eq 0 ]
}

@test "scan: cadastrado via symlink não reaparece como novo" {
  local ws="$BATS_TEST_TMPDIR/ws3"
  mkdir -p "$ws/proj/apps/web"
  printf '<project><packaging>pom</packaging></project>\n' > "$ws/proj/pom.xml"
  printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
    > "$ws/proj/apps/web/pom.xml"
  ln -s "$ws/proj" "$ws/proj-link"
  BASE_DIR="$ws"
  S_NAME=(web) S_PATH=("$ws/proj-link") S_MOD=("apps/web")
  scan_executable_modules
  [ "${#SCAN_MOD[@]}" -eq 0 ]
}

@test "scan: projeto de primeiro nível chamado 'scripts' é detectado" {
  local ws="$BATS_TEST_TMPDIR/ws4"
  mkdir -p "$ws/scripts"
  printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
    > "$ws/scripts/pom.xml"
  BASE_DIR="$ws"
  S_NAME=() S_PATH=() S_MOD=()
  scan_executable_modules
  [ "${#SCAN_MOD[@]}" -eq 1 ]
  [ "${SCAN_PROJ[0]}" = "scripts" ]
  [ "${SCAN_MOD[0]}" = "" ]
  [ "${SCAN_PATH[0]}" = "$ws/scripts" ]
}

@test "scan: pasta de primeiro nível sem pom.xml é ignorada" {
  local ws="$BATS_TEST_TMPDIR/ws5"
  mkdir -p "$ws/scripts" "$ws/proj"
  printf 'nao sou maven\n' > "$ws/scripts/algum-script.sh"
  printf '<project><build><plugins><plugin><artifactId>spring-boot-maven-plugin</artifactId></plugin></plugins></build></project>\n' \
    > "$ws/proj/pom.xml"
  BASE_DIR="$ws"
  S_NAME=() S_PATH=() S_MOD=()
  scan_executable_modules
  [ "${#SCAN_MOD[@]}" -eq 1 ]
  [ "${SCAN_PROJ[0]}" = "proj" ]
}

# --- registro em lote ([A] do menu [N]) -------------------------------------

@test "unique_service_name: mantém o nome quando está livre" {
  S_NAME=(outro)
  run unique_service_name "web" "proj"
  [ "$output" = "web" ]
}

@test "unique_service_name: colidindo com cadastrado, prefixa o projeto" {
  S_NAME=(web)
  run unique_service_name "web" "proj"
  [ "$output" = "proj-web" ]
}

@test "unique_service_name: colidindo com nome pendente, prefixa o projeto" {
  S_NAME=()
  run unique_service_name "web" "proj" "web" "api"
  [ "$output" = "proj-web" ]
}

@test "unique_service_name: colisão dupla vira sufixo numérico" {
  S_NAME=(web proj-web)
  run unique_service_name "web" "proj"
  [ "$output" = "proj-web-2" ]
}

@test "add_modules_bulk: registra todos os detectados com os defaults" {
  CONF_FILE="$BATS_TEST_TMPDIR/b.conf"
  : > "$CONF_FILE"
  load_services 2>/dev/null
  SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=("srv" "")
  add_modules_bulk 0 1 <<<'s' >/dev/null

  [ "${#S_NAME[@]}" -eq 2 ]
  [ "${S_NAME[0]}" = "srv" ]        # nome do módulo
  [ "${S_NAME[1]}" = "b" ]          # módulo na raiz -> nome do projeto
  [ "${S_WAIT[0]}" = "true" ]
  [ -z "${S_PROFILE[0]}" ]
  grep -q '^srv|/ws/a|a|srv||||true$' "$CONF_FILE"
  grep -q '^b|/ws/b|b|||||true$' "$CONF_FILE"
}

@test "add_modules_bulk: desambigua módulos de mesmo nome em projetos diferentes" {
  CONF_FILE="$BATS_TEST_TMPDIR/b.conf"
  : > "$CONF_FILE"
  load_services 2>/dev/null
  SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=(web web)
  add_modules_bulk 0 1 <<<'s' >/dev/null
  [ "${S_NAME[0]}" = "web" ]
  [ "${S_NAME[1]}" = "b-web" ]
}

@test "add_modules_bulk: não colide com serviço já cadastrado" {
  CONF_FILE="$BATS_TEST_TMPDIR/b.conf"
  printf 'web|/ws/x|x|web||||true\n' > "$CONF_FILE"
  load_services 2>/dev/null
  SCAN_PATH=(/ws/a) SCAN_PROJ=(a) SCAN_MOD=(web)
  add_modules_bulk 0 <<<'s' >/dev/null
  [ "${#S_NAME[@]}" -eq 2 ]
  [ "${S_NAME[1]}" = "a-web" ]
}

@test "add_modules_bulk: cancelar (n) não grava nada" {
  CONF_FILE="$BATS_TEST_TMPDIR/b.conf"
  : > "$CONF_FILE"
  load_services 2>/dev/null
  SCAN_PATH=(/ws/a) SCAN_PROJ=(a) SCAN_MOD=(srv)
  add_modules_bulk 0 <<<'n' >/dev/null
  [ "${#S_NAME[@]}" -eq 0 ]
  run grep -c . "$CONF_FILE"
  [ "$output" -eq 0 ]
}

@test "add_modules_bulk: pula módulo com '|' no caminho (quebraria o conf)" {
  CONF_FILE="$BATS_TEST_TMPDIR/b.conf"
  : > "$CONF_FILE"
  load_services 2>/dev/null
  SCAN_PATH=(/ws/a /ws/b) SCAN_PROJ=(a b) SCAN_MOD=('we|b' srv)
  add_modules_bulk 0 1 <<<'s' >/dev/null 2>&1
  [ "${#S_NAME[@]}" -eq 1 ]
  [ "${S_NAME[0]}" = "srv" ]
}

# --- grupos de APIs -------------------------------------------------------

# Cadastra 4 serviços (a, b, c, d) e um groups.conf isolado por teste.
setup_groups() {
  CONF_FILE="$BATS_TEST_TMPDIR/g.conf"
  GROUPS_FILE="$BATS_TEST_TMPDIR/groups.conf"
  printf 'a|/ws/a|a|m||||true\nb|/ws/b|b|m||||true\nc|/ws/c|c|m||||true\nd|/ws/d|d|m||||true\n' \
    > "$CONF_FILE"
  load_services 2>/dev/null
  G_NAME=() G_ITEMS=()
}

@test "save_groups/load_groups: ida e volta preservando a ordem" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a|b")
  save_groups
  grep -q '^painel|c|a|b$' "$GROUPS_FILE"
  G_NAME=() G_ITEMS=()
  load_groups 2>/dev/null
  [ "${#G_NAME[@]}" -eq 1 ]
  [ "${G_NAME[0]}" = "painel" ]
  [ "${G_ITEMS[0]}" = "c|a|b" ]
}

@test "load_groups: apara espaços e ignora comentário/linha inválida" {
  setup_groups
  printf 'espacos |  c | a  \n# comentario\n\nsem_pipe\nvazio|  |\n' > "$GROUPS_FILE"
  load_groups 2>/dev/null
  [ "${#G_NAME[@]}" -eq 1 ]
  [ "${G_NAME[0]}" = "espacos" ]
  [ "${G_ITEMS[0]}" = "c|a" ]
}

@test "expand_selection: gN expande na ordem gravada do grupo" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a|b")
  expand_selection "g1"
  [ "${SEL_IDX[*]}" = "2 0 1" ]
  [ "$SEL_WARNED" -eq 0 ]
}

@test "expand_selection: grupo e números soltos se misturam na ordem digitada" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a")
  expand_selection "g1 4"
  [ "${SEL_IDX[*]}" = "2 0 3" ]
  expand_selection "4 g1"
  [ "${SEL_IDX[*]}" = "3 2 0" ]
}

@test "expand_selection: não repete serviço já incluído" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a|b")
  expand_selection "3 g1 1"
  [ "${SEL_IDX[*]}" = "2 0 1" ]
}

@test "expand_selection: token inválido avisa e é ignorado" {
  setup_groups
  expand_selection "x 2" 2>/dev/null
  [ "${SEL_IDX[*]}" = "1" ]
  [ "$SEL_WARNED" -eq 1 ]
}

@test "expand_selection: gN inexistente não seleciona nada" {
  setup_groups
  run expand_selection "g9"
  [ "$status" -ne 0 ]
}

@test "expand_selection: API do grupo que saiu do conf é pulada com aviso" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|sumiu|b")
  expand_selection "g1" 2>/dev/null
  [ "${SEL_IDX[*]}" = "2 1" ]
  [ "$SEL_WARNED" -eq 1 ]
}

@test "group_numbers/group_count: números atuais para pré-preencher a edição" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a|b")
  run group_numbers 0
  [ "$output" = "3 1 2" ]
  run group_count 0
  [ "$output" = "3" ]
}

@test "group_summary: marca com (?) a API que não existe mais" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|sumiu")
  run group_summary 0 0
  [[ "$output" == *"sumiu(?)"* ]]
}

@test "edit_one_service: renomear serviço renomeia dentro dos grupos" {
  setup_groups
  G_NAME=(painel) G_ITEMS=("c|a|b")
  save_groups
  edit_one_service 0 >/dev/null 2>&1 <<'EOF'
a-novo
/ws/a
m



true
s
EOF
  [ "${G_ITEMS[0]}" = "c|a-novo|b" ]
  grep -q '^painel|c|a-novo|b$' "$GROUPS_FILE"
}

@test "remove_one_service: tira a API dos grupos e descarta grupo vazio" {
  setup_groups
  G_NAME=(painel so-a) G_ITEMS=("c|a|b" "a")
  save_groups
  remove_one_service 0 <<<'s' >/dev/null 2>&1
  [ "${#G_NAME[@]}" -eq 1 ]
  [ "${G_NAME[0]}" = "painel" ]
  [ "${G_ITEMS[0]}" = "c|b" ]
}

@test "create_group: grava nome + seleção na ordem digitada" {
  setup_groups
  create_group >/dev/null 2>&1 <<'EOF'
meu-grupo
3 1
EOF
  [ "${#G_NAME[@]}" -eq 1 ]
  [ "${G_NAME[0]}" = "meu-grupo" ]
  [ "${G_ITEMS[0]}" = "c|a" ]
}

@test "create_group: Enter no nome cancela sem gravar" {
  setup_groups
  create_group >/dev/null 2>&1 <<'EOF'

EOF
  [ "${#G_NAME[@]}" -eq 0 ]
  [ ! -f "$GROUPS_FILE" ]
}

@test "create_group: nome com '|' é rejeitado e pedido de novo" {
  setup_groups
  create_group >/dev/null 2>&1 <<'EOF'
com|pipe
valido
2
EOF
  [ "${G_NAME[0]}" = "valido" ]
  [ "${G_ITEMS[0]}" = "b" ]
}

@test "edit_one_group: troca nome e ordem" {
  setup_groups
  G_NAME=(antigo) G_ITEMS=("c|a")
  edit_one_group 0 >/dev/null 2>&1 <<'EOF'
novo
2 3 1
EOF
  [ "${G_NAME[0]}" = "novo" ]
  [ "${G_ITEMS[0]}" = "b|c|a" ]
}

@test "remove_one_group: só sai com confirmação" {
  setup_groups
  G_NAME=(um dois) G_ITEMS=("a" "b")
  remove_one_group 0 <<<'n' >/dev/null 2>&1
  [ "${#G_NAME[@]}" -eq 2 ]
  remove_one_group 0 <<<'s' >/dev/null 2>&1
  [ "${#G_NAME[@]}" -eq 1 ]
  [ "${G_NAME[0]}" = "dois" ]
}

@test "save_order_as_group: grava a ordem confirmada como grupo novo" {
  setup_groups
  save_order_as_group 2 0 >/dev/null 2>&1 <<'EOF'
do-confirma
EOF
  [ "${G_ITEMS[0]}" = "c|a" ]
  grep -q '^do-confirma|c|a$' "$GROUPS_FILE"
}

# --- trim -----------------------------------------------------------------

@test "trim: remove espaços nas pontas, preserva no meio" {
  run trim "  a b  "
  [ "$output" = "a b" ]
}

# --- resolve_path ---------------------------------------------------------

@test "resolve_path: resolve arquivo regular, symlink relativo, cadeia e dir symlink" {
  mkdir -p "$BATS_TEST_TMPDIR/rp/real/sub" "$BATS_TEST_TMPDIR/rp/links"
  : > "$BATS_TEST_TMPDIR/rp/real/sub/pqz"
  ln -s "../real/sub/pqz" "$BATS_TEST_TMPDIR/rp/links/rel"
  ln -s "$BATS_TEST_TMPDIR/rp/links/rel" "$BATS_TEST_TMPDIR/rp/links/chain"
  ln -s "$BATS_TEST_TMPDIR/rp/real" "$BATS_TEST_TMPDIR/rp/dirlink"
  local expected
  expected="$(cd -P "$BATS_TEST_TMPDIR/rp/real/sub" && pwd -P)/pqz"

  [ "$(resolve_path "$BATS_TEST_TMPDIR/rp/real/sub/pqz")" = "$expected" ]
  [ "$(resolve_path "$BATS_TEST_TMPDIR/rp/links/rel")" = "$expected" ]
  [ "$(resolve_path "$BATS_TEST_TMPDIR/rp/links/chain")" = "$expected" ]
  [ "$(resolve_path "$BATS_TEST_TMPDIR/rp/dirlink/sub/pqz")" = "$expected" ]
}

# --- resolve_conf_dir / is_repo_install -----------------------------------

# Reaponta a resolução para um SCRIPT_DIR falso e devolve o CONF_DIR escolhido.
resolve_in() {
  SCRIPT_DIR="$1"
  XDG_CONFIG_HOME="$2"
  CONF_DIR="$SCRIPT_DIR"
  CONF_FILE="$CONF_DIR/services.conf"
  LOCAL_CONF="$CONF_DIR/services.local.conf"
  GROUPS_FILE="$CONF_DIR/groups.conf"
  resolve_conf_dir
  echo "$CONF_DIR"
}

@test "resolve_conf_dir: clone (.git) mantém os .conf ao lado do script" {
  mkdir -p "$BATS_TEST_TMPDIR/clone/.git"
  run resolve_in "$BATS_TEST_TMPDIR/clone" "$BATS_TEST_TMPDIR/xdg"
  [ "$output" = "$BATS_TEST_TMPDIR/clone" ]
}

@test "resolve_conf_dir: instalado no PATH usa XDG_CONFIG_HOME" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  run resolve_in "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/xdg"
  [ "$output" = "$BATS_TEST_TMPDIR/xdg/pequizero" ]
}

@test "resolve_conf_dir: instalação antiga com .conf ao lado é preservada" {
  mkdir -p "$BATS_TEST_TMPDIR/legado"
  : > "$BATS_TEST_TMPDIR/legado/services.conf"
  run resolve_in "$BATS_TEST_TMPDIR/legado" "$BATS_TEST_TMPDIR/xdg"
  [ "$output" = "$BATS_TEST_TMPDIR/legado" ]
}

@test "resolve_conf_dir: não cria diretório (só ensure_conf_dir cria)" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  resolve_in "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/xdg" >/dev/null
  [ ! -d "$BATS_TEST_TMPDIR/xdg/pequizero" ]
  ensure_conf_dir
  [ -d "$BATS_TEST_TMPDIR/xdg/pequizero" ]
}

@test "is_repo_install: .git, ou README.md + tests/, indicam árvore do projeto" {
  mkdir -p "$BATS_TEST_TMPDIR/a/.git" "$BATS_TEST_TMPDIR/b/tests" \
           "$BATS_TEST_TMPDIR/c" "$BATS_TEST_TMPDIR/d"
  : > "$BATS_TEST_TMPDIR/b/README.md"
  : > "$BATS_TEST_TMPDIR/d/README.md"            # README solto, sem tests/
  SCRIPT_DIR="$BATS_TEST_TMPDIR/a"; is_repo_install
  SCRIPT_DIR="$BATS_TEST_TMPDIR/b"; is_repo_install
  SCRIPT_DIR="$BATS_TEST_TMPDIR/c"; ! is_repo_install
  SCRIPT_DIR="$BATS_TEST_TMPDIR/d"; ! is_repo_install
}

# --- tmux_version_code ----------------------------------------------------

@test "tmux_version_code: sufixo de letra e prefixo next- não confundem" {
  tmux() { echo "tmux 3.2a"; }
  [ "$(tmux_version_code)" = "302" ]
  tmux() { echo "tmux next-3.4"; }
  [ "$(tmux_version_code)" = "304" ]
  tmux() { echo "tmux 2.7"; }
  [ "$(tmux_version_code)" = "207" ]
}

@test "tmux_version_code: compara numérico (3.10 > 3.2) e degrada para 0" {
  tmux() { echo "tmux 3.10"; }
  local dez; dez="$(tmux_version_code)"
  tmux() { echo "tmux 3.2"; }
  [ "$dez" -gt "$(tmux_version_code)" ]
  tmux() { echo "coisa estranha"; }
  [ "$(tmux_version_code)" = "0" ]
}

# --- portão do tmux -e ----------------------------------------------------

# Encena start_service com um tmux falso: só o -V e o has-session importam.
setup_gate() {
  mkdir -p "$BATS_TEST_TMPDIR/svc"
  S_NAME=(svc) S_PATH=("$BATS_TEST_TMPDIR/svc") S_PROJ=(p) S_MOD=("")
  S_BUILD=("") S_PROFILE=("") S_WAIT=(false)
  S_JVM=('-Dtoken=$SEGREDO'); LOCAL_VARS=(SEGREDO); SEGREDO="xyz"
}
fake_tmux() {  # $1 = saída de 'tmux -V', $2 = status de 'has-session'
  eval "tmux() { case \"\$1\" in -V) echo \"$1\";; has-session) return $2;; *) return 0;; esac; }"
}

@test "start_service: variável nos jvm_args + sessão nova exige tmux 3.2" {
  setup_gate
  fake_tmux "tmux 3.0a" 1
  ! start_service 0 >/dev/null 2>&1
  fake_tmux "tmux 3.2a" 1
  start_service 0 >/dev/null 2>&1
}

@test "start_service: sessão já existente exige só tmux 3.0 (new-window -e)" {
  setup_gate
  fake_tmux "tmux 3.0a" 0
  start_service 0 >/dev/null 2>&1
  fake_tmux "tmux 2.7" 0
  ! start_service 0 >/dev/null 2>&1
}

@test "start_service: sem variáveis o -e não entra, tmux 2.x serve" {
  setup_gate
  S_JVM=("")
  fake_tmux "tmux 2.7" 1
  start_service 0 >/dev/null 2>&1
}

# --- integridade do download (--update) -----------------------------------

@test "--update: truncagem sintaticamente válida é detectada pelo fim do script" {
  head -30 "$SCRIPT" > "$BATS_TEST_TMPDIR/truncado.sh"
  bash -n "$BATS_TEST_TMPDIR/truncado.sh"                            # passa no -n
  ! grep -q '^  main "\$@"$' "$BATS_TEST_TMPDIR/truncado.sh"          # mas é barrado aqui
}

@test "--update: o script completo passa nas duas checagens" {
  bash -n "$SCRIPT"
  grep -q '^  main "\$@"$' "$SCRIPT"
}

@test "--version imprime a versão do script" {
  run bash "$SCRIPT" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "pequizero $VERSION" ]]
}

@test "--update recusa sobrescrever instalação via repositório" {
  run bash "$SCRIPT" --update
  [ "$status" -eq 1 ]
  [[ "$output" == *"git -C"* ]]
}
