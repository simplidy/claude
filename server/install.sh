#!/usr/bin/env bash
# Instalador do agente do Simplidy para servidor Linux (Debian/Ubuntu e derivados com systemd).
#
#   curl -fsSL https://raw.githubusercontent.com/simplidy/claude/main/server/install.sh | bash
#
# O que faz:
#   1. instala o Node.js (18+) e o Claude Code, se faltarem;
#   2. pede o login do Claude com a SUA conta (o Simplidy nunca vê essa credencial);
#   3. pede o token do Simplidy (leitura e escrita) e confere com o Simplidy;
#   4. conecta o MCP do Simplidy ao Claude Code;
#   5. cria o serviço "simplidy-agent", que vigia a fila e chama o Claude quando chega conversa.
# Rodar de novo atualiza o agente e troca o token, sem perder nada.
# Para rodar com outro usuário (recomendado num servidor que já tem outras coisas), como root:
#   useradd -m simplidy && curl -fsSL .../server/install.sh | SUDO_USER=simplidy bash
set -euo pipefail

REPO_RAW="${SIMPLIDY_REPO_RAW:-https://raw.githubusercontent.com/simplidy/claude/main}"
API="${SIMPLIDY_URL:-https://api.simplidy.com}"
SERVICE=simplidy-agent

say() { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mErro:\033[0m %s\n' "$*" >&2; exit 1; }
ask() { local prompt="$1" var; read -r -p "$prompt" var </dev/tty; printf '%s' "$var"; }
ask_secret() { local prompt="$1" var; read -r -s -p "$prompt" var </dev/tty; echo >&2; printf '%s' "$var"; }

[ "$(uname -s)" = "Linux" ] || die "este instalador é para servidor Linux."
command -v systemctl >/dev/null || die "precisa de systemd (Ubuntu, Debian e a maioria das VPS têm)."
[ -r /dev/tty ] || die "rode num terminal (o instalador faz perguntas)."

# Quem vai rodar o agente: a pessoa que chamou (mesmo com sudo).
RUN_USER="${SUDO_USER:-$(id -un)}"
RUN_HOME="$(getent passwd "$RUN_USER" | cut -d: -f6)"
[ -n "$RUN_HOME" ] || die "não achei a pasta do usuário $RUN_USER."
if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; command -v sudo >/dev/null || die "precisa de sudo."; fi
as_user() { if [ "$(id -un)" = "$RUN_USER" ]; then "$@"; else sudo -u "$RUN_USER" -H "$@"; fi; }

say "Simplidy: agente de atendimento com o Claude Code (usuário: $RUN_USER)"

# 1. Node.js 18+
node_ok() { command -v node >/dev/null && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 18 ]; }
if ! node_ok; then
    say "Instalando o Node.js"
    command -v apt-get >/dev/null || die "instale o Node.js 18 ou mais novo e rode de novo."
    $SUDO apt-get update -qq
    $SUDO apt-get install -y -qq nodejs >/dev/null || true
    if ! node_ok; then
        $SUDO apt-get install -y -qq ca-certificates curl gnupg >/dev/null
        curl -fsSL https://deb.nodesource.com/setup_22.x | $SUDO bash - >/dev/null
        $SUDO apt-get install -y -qq nodejs >/dev/null
    fi
    node_ok || die "não consegui instalar o Node.js 18+."
fi
NODE_BIN="$(command -v node)"

# 2. Claude Code (instalador oficial da Anthropic) e login com a conta do dono do servidor
CLAUDE_BIN="$(as_user bash -lc 'command -v claude' 2>/dev/null || true)"
[ -n "$CLAUDE_BIN" ] || CLAUDE_BIN="$RUN_HOME/.local/bin/claude"
if [ ! -x "$CLAUDE_BIN" ]; then
    say "Instalando o Claude Code (instalador oficial da Anthropic)"
    as_user bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
    [ -x "$CLAUDE_BIN" ] || CLAUDE_BIN="$(as_user bash -lc 'command -v claude' 2>/dev/null || true)"
    [ -x "$CLAUDE_BIN" ] || die "o Claude Code não ficou disponível. Veja https://code.claude.com/docs"
fi

claude_ready() { as_user "$CLAUDE_BIN" -p "Responda só: ok" --output-format json --max-turns 1 </dev/null 2>/dev/null | grep -q '"is_error":false'; }
if ! claude_ready; then
    say "Login no Claude"
    echo "Agora abre o Claude Code. Digite /login, entre com a SUA conta do Claude (Pro, Max, Team ou Enterprise)"
    echo "e, quando terminar, saia com /exit. O Simplidy não vê nem guarda esse login."
    ask "Aperte Enter para abrir o Claude Code... " >/dev/null
    as_user "$CLAUDE_BIN" </dev/tty >/dev/tty 2>&1 || true
    claude_ready || die "o Claude Code ainda não está logado. Rode o instalador de novo e faça o /login."
fi

# 3. Token do Simplidy
say "Token do Simplidy"
echo "Crie em Simplidy > Configurações > API e MCP: leitura e escrita, com um nome como \"Claude no servidor\"."
echo "As respostas aparecem no chat com esse nome."
TOKEN="$(ask_secret 'Cole o token (não aparece na tela): ')"
[ -n "$TOKEN" ] || die "token vazio."
STATUS="$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Accept: application/json' "$API/v1/channel/queue" || true)"
[ "$STATUS" = "200" ] || die "o Simplidy recusou o token (resposta $STATUS). Confira se é de leitura e escrita e se não expirou."

# 4. MCP do Simplidy no Claude Code (escopo do usuário)
say "Conectando o MCP do Simplidy ao Claude Code"
as_user "$CLAUDE_BIN" mcp remove simplidy --scope user >/dev/null 2>&1 || true
as_user "$CLAUDE_BIN" mcp add --scope user --transport http simplidy "$API/mcp" --header "Authorization: Bearer $TOKEN" >/dev/null

# 5. Pasta de trabalho (opcional: o repositório do seu sistema, para a IA conhecer as regras do negócio)
STATE_DIR="$RUN_HOME/.simplidy-agent"
as_user mkdir -p "$STATE_DIR"
echo
echo "Opcional: pasta com o código do seu sistema (só leitura, para a IA entender as regras do negócio)."
WORKDIR="$(ask "Caminho da pasta (Enter para pular): ")"
if [ -n "$WORKDIR" ]; then
    [ -d "$WORKDIR" ] || die "a pasta $WORKDIR não existe."
else
    WORKDIR="$STATE_DIR"
fi

# 6. Agente e serviço
say "Instalando o agente"
TMP="$(mktemp)"
curl -fsSL "$REPO_RAW/server/agent.mjs" -o "$TMP" || die "não consegui baixar o agente."
$SUDO install -o "$RUN_USER" -m 0644 "$TMP" "$STATE_DIR/agent.mjs"
rm -f "$TMP"

ENV_FILE="$STATE_DIR/env"
umask 077
cat >"$TMP.env" <<EOF
SIMPLIDY_TOKEN=$TOKEN
SIMPLIDY_URL=$API
SIMPLIDY_WORKDIR=$WORKDIR
SIMPLIDY_STATE_DIR=$STATE_DIR
CLAUDE_BIN=$CLAUDE_BIN
PATH=$(dirname "$CLAUDE_BIN"):$(dirname "$NODE_BIN"):/usr/local/bin:/usr/bin:/bin
HOME=$RUN_HOME
EOF
$SUDO install -o "$RUN_USER" -m 0600 "$TMP.env" "$ENV_FILE"
rm -f "$TMP.env"

$SUDO tee /etc/systemd/system/$SERVICE.service >/dev/null <<EOF
[Unit]
Description=Simplidy: atendimento do WhatsApp com o Claude Code
After=network-online.target
Wants=network-online.target

[Service]
User=$RUN_USER
WorkingDirectory=$STATE_DIR
EnvironmentFile=$ENV_FILE
ExecStart=$NODE_BIN $STATE_DIR/agent.mjs
Restart=always
RestartSec=10
MemoryMax=2G
Nice=10

[Install]
WantedBy=multi-user.target
EOF
$SUDO systemctl daemon-reload
$SUDO systemctl enable --now $SERVICE >/dev/null 2>&1
$SUDO systemctl restart $SERVICE

sleep 3
if $SUDO systemctl is-active --quiet $SERVICE; then
    say "Pronto! O agente está rodando."
    echo "No Simplidy, em Configurações > Claude no automático, aparece \"Atendendo\" em alguns segundos."
    echo
    echo "Ver o que ele está fazendo:  sudo journalctl -u $SERVICE -f"
    echo "Parar / iniciar:              sudo systemctl stop $SERVICE  /  sudo systemctl start $SERVICE"
    echo "Trocar o token ou atualizar:  rode este instalador de novo"
else
    warn "o serviço não subiu. Veja: sudo journalctl -u $SERVICE -n 50"
    exit 1
fi
