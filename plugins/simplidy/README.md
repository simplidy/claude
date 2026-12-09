# Simplidy

Atenda o WhatsApp oficial do Simplidy pelo Claude Code. O plugin traz as ferramentas do CRM (servidor MCP
do Simplidy, com o seu token) e um canal que acorda a sessão aberta no seu computador quando chega
mensagem de cliente. O canal consulta o Simplidy a cada ~15 s e só manda ids de conversa para a sessão;
o texto dos clientes é lido pelas ferramentas do Simplidy.

Instalar: `/plugin install simplidy --marketplace MicaiasOliveira/simplidy-claude`

Configuração: um token do Simplidy de leitura e escrita (Simplidy > Configurações > API e MCP) e Node.js 18+.
Para atender: `claude --dangerously-load-development-channels plugin:simplidy@simplidy`.

Mais detalhes no [README do repositório](https://github.com/MicaiasOliveira/simplidy-claude#readme).
Privacidade: https://app.simplidy.com/privacy
