# Simplidy para o Claude Code

Atenda o WhatsApp oficial do [Simplidy](https://simplidy.com) pelo Claude Code, no seu computador:
o Claude usa as ferramentas do CRM (MCP) e um **canal** acorda a sessão sozinho quando chega mensagem.

## Instalar

No Claude Code (2.1.275 ou mais novo):

```
/plugin install simplidy --marketplace simplidy/claude
```

Em versões mais antigas:

```
/plugin marketplace add simplidy/claude
/plugin install simplidy@simplidy
```

Na instalação, cole um token do Simplidy de **leitura e escrita** (Simplidy > Configurações > API e MCP).
O Claude Code guarda o token no cofre de senhas do sistema.

Precisa do [Node.js](https://nodejs.org) 18 ou mais novo (o canal é um script pequeno, sem dependências).

## Atender

Abra a sessão com o canal ligado, na pasta do seu projeto:

```
claude --dangerously-load-development-channels plugin:simplidy@simplidy
```

Na primeira vez o Claude Code pede uma confirmação (canais de fora da lista oficial ainda estão em prévia).
Com `--remote-control` junto, você acompanha a mesma sessão pelo app do Claude no celular.

Enquanto a sessão estiver aberta, o canal consulta o Simplidy a cada ~15 s. Quando chega conversa nova,
a sessão acorda e atende; sem mensagem nova, o modelo não roda. Fechou a sessão, o canal fecha junto.
Sem internet ou com o notebook dormindo, ele volta sozinho quando a conexão voltar.

Com o notebook desligado, o Simplidy pode acordar uma rotina do Claude na nuvem como reserva
(Simplidy > Configurações > Claude no automático).

## O que roda no seu computador

- `simplidy`: o servidor MCP do Simplidy (`https://api.simplidy.com/mcp`), com o seu token.
- `canal` ([channel/server.mjs](plugins/simplidy/channel/server.mjs)): consulta `GET /v1/channel/queue`,
  que devolve **só ids** de conversas esperando resposta. O texto dos clientes nunca passa pelo canal:
  a sessão lê pelas ferramentas do Simplidy, tratando como dado.

## Privacidade

[Política de Privacidade do Simplidy](https://app.simplidy.com/privacy). As mensagens que o Claude lê passam
pela sua conta do Claude; veja as opções de privacidade dela.

## English

Claude Code plugin for [Simplidy](https://simplidy.com), a WhatsApp Business CRM: MCP tools plus a channel
that wakes your local session when a customer writes. Install with the commands above, paste a read/write
Simplidy token, then run `claude --dangerously-load-development-channels plugin:simplidy@simplidy`.
Requires Node.js 18+.

## Servidor Linux 24 h (opcional)

Para atender sem depender do computador ligado, rode o agente numa VPS sua (Ubuntu ou Debian, 1 GB de RAM basta). Ele usa o Claude Code logado com a **sua** conta e vigia a fila do Simplidy; volta sozinho depois de reinício ou queda de internet.

```bash
curl -fsSL https://raw.githubusercontent.com/simplidy/claude/main/server/install.sh | bash
```

O instalador instala o Node.js e o Claude Code, pede o `/login` do Claude, o token do Simplidy (leitura e escrita) e cria o serviço `simplidy-agent`. O Simplidy nunca vê o seu login do Claude nem acessa o servidor.

- Acompanhar: `sudo journalctl -u simplidy-agent -f`
- Parar ou iniciar: `sudo systemctl stop simplidy-agent` / `sudo systemctl start simplidy-agent`
- Trocar o token ou atualizar: rode o instalador de novo.

O agente só libera ao Claude as ferramentas do Simplidy e a leitura de arquivos (sem terminal, edição nem internet).

### Banco do seu sistema (só leitura, opcional)

O instalador pergunta se a IA pode consultar o banco do seu sistema (PostgreSQL ou MySQL/MariaDB). Com isso ela confere a situação real da conta de quem escreveu (plano, configuração, agendamentos) antes de sugerir a resposta.

- Crie no banco um **usuário que só pode ler** (SELECT). Nunca use o usuário principal do sistema.
- Cole a conexão quando pedir (`postgres://usuario:senha@host:5432/banco` ou `mysql://...`). Ela não aparece na tela e fica só no servidor, num arquivo que o Claude não pode abrir.
- Cada consulta roda numa transação só leitura, um comando por vez, com limite de 5 s e de 200 linhas.

### Sites que a IA pode abrir (opcional)

O instalador pergunta os domínios do seu sistema (ex.: `meusistema.com.br`). A IA pode abrir páginas só desses domínios e dos subdomínios deles, por exemplo para ver o link de agendamento como o cliente vê. O resto da internet fica bloqueado, para ninguém usar um link para tirar dados do banco.

### Pelo celular

O instalador também cria o serviço `simplidy-remote` (Remote Control do Claude Code). No app do Claude (aba Code) ou em claude.ai/code aparece o ambiente **"Simplidy · nome-do-servidor"**: abra uma sessão para ver o que está acontecendo ou dar regras ao atendimento automático ("a partir de agora, ..."). As regras ficam em `~/.simplidy-agent/instrucoes.md` e valem a partir da próxima rodada. Essas sessões têm as ferramentas do Simplidy e leitura do código, sem terminal.
