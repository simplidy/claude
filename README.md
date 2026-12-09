# Simplidy para o Claude Code

Atenda o WhatsApp oficial do [Simplidy](https://simplidy.com) pelo Claude Code, no seu computador:
o Claude usa as ferramentas do CRM (MCP) e um **canal** acorda a sessão sozinho quando chega mensagem.

## Instalar

No Claude Code (2.1.275 ou mais novo):

```
/plugin install simplidy --marketplace MicaiasOliveira/simplidy-claude
```

Em versões mais antigas:

```
/plugin marketplace add MicaiasOliveira/simplidy-claude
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
