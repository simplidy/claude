#!/usr/bin/env bash
# Comando "simplidy" do servidor: atalhos para acompanhar e controlar o agente de atendimento.
# Instalado pelo instalador em /usr/local/bin/simplidy. Rode "simplidy help" para ver as opções.

set -u

CONF_DIR=/etc/simplidy-agent
CLI_ENV="$CONF_DIR/cli.env"
SERVICE=simplidy-agent
REMOTE=simplidy-remote
TMUX_SESSION=atendimento
INSTALLER="https://raw.githubusercontent.com/simplidy/claude/main/server/install.sh"

bold() { printf '\033[1m%s\033[0m' "$*"; }
ok() { printf '  \033[1;32m✓\033[0m %s\n' "$*"; }
bad() { printf '  \033[1;31m✗\033[0m %s\n' "$*"; }
info() { printf '  \033[1;33m•\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mErro:\033[0m %s\n' "$*" >&2; exit 1; }

[ -r "$CLI_ENV" ] || die "o agente do Simplidy não está instalado neste servidor (falta $CLI_ENV). Instale com o comando da tela do Simplidy."
# shellcheck disable=SC1090
. "$CLI_ENV"
: "${RUN_USER:?}" "${RUN_HOME:?}" "${STATE_DIR:?}" "${WORKDIR:?}" "${CLAUDE_BIN:?}" "${SIMPLIDY_URL:=https://api.simplidy.com}"

if [ "$(id -u)" -eq 0 ]; then SUDO=""; else SUDO="sudo"; fi
# Roda como o usuário do agente (o login do Claude e a sessão do tmux são dele).
as_agent() { if [ "$(id -un)" = "$RUN_USER" ]; then "$@"; else sudo -u "$RUN_USER" -H "$@"; fi; }

agent_version() { sed -n "s/^const VERSION = '\(.*\)';/\1/p" "$STATE_DIR/agent.mjs" 2>/dev/null | head -1; }
claude_logged_in() { as_agent "$CLAUDE_BIN" auth status 2>/dev/null | grep -q '"loggedIn": *true'; }
session_open() { as_agent tmux has-session -t "$TMUX_SESSION" 2>/dev/null; }

usage() {
    cat <<EOF
$(bold "Simplidy") · agente de atendimento do WhatsApp com o Claude Code$( [ -n "$(agent_version)" ] && printf ' (v%s)' "$(agent_version)")

$(bold "Uso:") simplidy <comando>

$(bold "Acompanhar")
  status        Mostra se o agente está atendendo, o login do Claude e os últimos registros
  attach        Entra na sessão do atendimento ao vivo (para sair sem parar: Ctrl+B e depois D)
  logs          Mostra o que o agente está fazendo, ao vivo (Ctrl+C para sair)
  doctor        Confere tudo (serviços, login do Claude, token, internet) e diz o que corrigir

$(bold "Controlar")
  restart       Reinicia o agente e o acesso pelo celular
  stop          Para o atendimento automático
  start         Liga o atendimento automático de novo

$(bold "Configurar")
  rules         Mostra as regras do atendimento (use "simplidy rules edit" para editar)
  claude        Abre uma sessão do Claude aqui, com as mesmas permissões das sessões pelo celular
  login         Faz o login do Claude de novo (quando ele cair) e reinicia o agente
  update        Atualiza o agente rodando o instalador de novo (Enter mantém as respostas atuais)
  uninstall     Remove o agente deste servidor

$(bold "Outros")
  version       Mostra a versão do agente
  help          Mostra esta ajuda

Pelo celular: app do Claude, aba Code, sessão "Simplidy · atendimento".
EOF
}

cmd_status() {
    printf '%s %s\n\n' "$(bold "Simplidy")" "$(hostname)"
    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then ok "Atendimento automático ligado (v$(agent_version))"; else bad "Atendimento automático parado (use: simplidy start)"; fi
    if claude_logged_in; then ok "Claude logado"; else bad "Claude sem login (use: simplidy login)"; fi
    if session_open; then ok "Sessão \"$TMUX_SESSION\" aberta (use: simplidy attach)"; else info "Sessão do atendimento fechada: abre sozinha quando chegar conversa"; fi
    if systemctl is-active --quiet "$REMOTE" 2>/dev/null; then ok "Acesso pelo celular ligado"; else info "Acesso pelo celular desligado"; fi
    printf '\n%s\n' "$(bold "Últimos registros")"
    $SUDO journalctl -u "$SERVICE" -n 5 --no-pager -o cat 2>/dev/null | sed 's/^/  /' || info "sem registros"
}

cmd_attach() {
    if ! session_open; then
        info "A sessão do atendimento ainda não está aberta: ela abre quando chega a próxima conversa."
        info "Para abrir agora: simplidy restart (espere uns 20 segundos e rode simplidy attach de novo)."
        exit 1
    fi
    echo "Entrando na sessão do atendimento. Para sair sem parar o atendimento: Ctrl+B e depois D."
    sleep 1
    as_agent tmux attach -t "$TMUX_SESSION"
}

cmd_service() {
    case "$1" in
        restart) $SUDO systemctl restart "$SERVICE" "$REMOTE" && ok "Agente reiniciado." ;;
        stop) $SUDO systemctl stop "$SERVICE" && ok "Atendimento automático parado. Para ligar de novo: simplidy start" ;;
        start) $SUDO systemctl start "$SERVICE" "$REMOTE" && ok "Atendimento automático ligado." ;;
    esac
}

cmd_rules() {
    local file="$STATE_DIR/instrucoes.md"
    if [ "${1:-}" = "edit" ]; then
        as_agent "${EDITOR:-nano}" "$file"
        ok "Regras salvas: valem a partir da próxima conversa."
        return
    fi
    if [ -s "$file" ]; then
        printf '%s\n\n' "$(bold "Regras do atendimento") ($file)"
        cat "$file"
        printf '\n'
    else
        info "Nenhuma regra ainda."
    fi
    echo "Para editar: simplidy rules edit. Ou pelo celular, numa sessão do Claude: \"a partir de agora, ...\""
}

cmd_claude() {
    echo "Sessão do Claude com as ferramentas do Simplidy e leitura do código (sem terminal). /exit para sair."
    cd "$WORKDIR" 2>/dev/null || cd "$RUN_HOME"
    as_agent "$CLAUDE_BIN" --permission-mode dontAsk --settings "$CONF_DIR/remote-settings.json"
}

cmd_login() {
    echo "Entre com a sua conta do Claude: abra o link que vai aparecer, autorize e cole o código aqui."
    as_agent "$CLAUDE_BIN" auth login --claudeai || true
    if claude_logged_in; then
        $SUDO systemctl restart "$SERVICE" "$REMOTE"
        ok "Claude logado e agente reiniciado."
    else
        die "o login não deu certo. Rode simplidy login de novo."
    fi
}

cmd_update() {
    echo "Atualizando: o instalador faz as mesmas perguntas; Enter mantém as respostas atuais."
    curl -fsSL "$INSTALLER" | $SUDO env SUDO_USER="$RUN_USER" bash -s -- "$@"
}

cmd_doctor() {
    local problems=0
    printf '%s\n\n' "$(bold "Conferindo o agente do Simplidy")"
    if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then ok "Serviço $SERVICE rodando"; else bad "Serviço $SERVICE parado. Corrija com: simplidy start"; problems=$((problems + 1)); fi
    if systemctl is-enabled --quiet "$SERVICE" 2>/dev/null; then ok "Liga sozinho depois de reiniciar o servidor"; else bad "Não liga sozinho no boot. Corrija com: sudo systemctl enable $SERVICE"; problems=$((problems + 1)); fi
    if [ -x "$CLAUDE_BIN" ]; then ok "Claude Code instalado ($(as_agent "$CLAUDE_BIN" --version 2>/dev/null | head -1))"; else bad "Claude Code não encontrado em $CLAUDE_BIN. Corrija com: simplidy update"; problems=$((problems + 1)); fi
    if claude_logged_in; then ok "Claude logado"; else bad "Claude sem login. Corrija com: simplidy login"; problems=$((problems + 1)); fi
    if command -v tmux >/dev/null; then ok "tmux instalado"; else bad "tmux não instalado. Corrija com: sudo apt-get install -y tmux"; problems=$((problems + 1)); fi

    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "$SIMPLIDY_URL/v1/" || true)"
    if [ -n "$code" ] && [ "$code" != "000" ]; then ok "Internet e Simplidy acessíveis"; else bad "Sem conexão com $SIMPLIDY_URL. Confira a internet do servidor"; problems=$((problems + 1)); fi

    local token
    token="$($SUDO sed -n 's/^SIMPLIDY_TOKEN=//p' "$CONF_DIR/agent.env" 2>/dev/null | head -1)"
    if [ -n "$token" ]; then
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 -H "Authorization: Bearer $token" -H 'Accept: application/json' "$SIMPLIDY_URL/v1/channel/queue" || true)"
        case "$code" in
            200) ok "Token do Simplidy aceito" ;;
            401 | 403) bad "O Simplidy recusou o token (removido ou revogado). Gere um comando novo em Simplidy > Claude no automático > Num servidor e cole aqui"; problems=$((problems + 1)) ;;
            402) bad "A assinatura do Simplidy está sem acesso. Confira em Simplidy > Assinatura"; problems=$((problems + 1)) ;;
            *) info "Não deu para conferir o token agora (resposta $code)" ;;
        esac
    else
        info "Não consegui ler o token (rode com sudo para conferir)"
    fi

    local mem disk
    mem="$(awk '/MemAvailable/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)"
    [ -n "$mem" ] && { if [ "$mem" -ge 300 ]; then ok "Memória livre: ${mem} MB"; else bad "Pouca memória livre (${mem} MB). Um servidor com 2 GB é o recomendado"; problems=$((problems + 1)); fi; }
    disk="$(df -Pm "$RUN_HOME" 2>/dev/null | awk 'NR==2 {print $4}')"
    [ -n "$disk" ] && { if [ "$disk" -ge 1024 ]; then ok "Disco livre: $((disk / 1024)) GB"; else bad "Pouco disco livre (${disk} MB)"; problems=$((problems + 1)); fi; }

    echo
    if [ "$problems" -eq 0 ]; then ok "Tudo certo."; else bad "$problems problema(s) acima. Depois de corrigir, rode simplidy doctor de novo."; exit 1; fi
}

cmd_uninstall() {
    echo "Isso remove o agente deste servidor: os serviços, o comando simplidy e a configuração."
    echo "O login do Claude e a pasta $STATE_DIR (regras e histórico) ficam; apague à mão se quiser."
    printf 'Para confirmar, digite remover: '
    local answer
    read -r answer </dev/tty
    [ "$answer" = "remover" ] || { echo "Cancelado."; exit 0; }
    $SUDO systemctl disable --now "$SERVICE" "$REMOTE" >/dev/null 2>&1 || true
    as_agent tmux kill-session -t "$TMUX_SESSION" >/dev/null 2>&1 || true
    as_agent "$CLAUDE_BIN" mcp remove simplidy --scope user >/dev/null 2>&1 || true
    $SUDO rm -f "/etc/systemd/system/$SERVICE.service" "/etc/systemd/system/$REMOTE.service"
    $SUDO systemctl daemon-reload
    $SUDO rm -rf "$CONF_DIR"
    $SUDO rm -f /usr/local/bin/simplidy
    ok "Agente removido. No Simplidy, em Claude no automático > Num servidor, clique em Remover para revogar o token."
}

case "${1:-help}" in
    help | -h | --help | -help | ajuda) usage ;;
    status) cmd_status ;;
    attach | ver) cmd_attach ;;
    logs | log) $SUDO journalctl -u "$SERVICE" -n 50 -f -o cat ;;
    restart | stop | start) cmd_service "$1" ;;
    rules | regras) shift; cmd_rules "${1:-}" ;;
    claude) cmd_claude ;;
    login) cmd_login ;;
    update | atualizar) shift; cmd_update "$@" ;;
    doctor) cmd_doctor ;;
    uninstall) cmd_uninstall ;;
    version | -v | --version) echo "simplidy-agent $(agent_version)" ;;
    *) printf 'Comando desconhecido: %s\n\n' "$1" >&2; usage >&2; exit 1 ;;
esac
