# Escopo técnico da expansão

O módulo complementa o LexRadar sem alterar sua aplicação ou base de origem. A interface organiza Dashboard, Remessas, Atendimento, Leads e Configurações.

- Sincronização do conector com leitura somente e importação em lotes.
- Modelos salvos com variáveis, validação de campos e prévia antes da ativação.
- Revisão de destinatários por origem e infração, aprovação e bloqueio.
- Remessas em rascunho, fila persistente, pausa e retomada sem repetir envios confirmados.
- Linhas identificadas por número, consulta automática de conexão, rodízio e contingência controlada.
- Atendimento com histórico paginado, texto, áudio, anexos e atribuição individual.
- Teste para número próprio com dados de um contato sem enviar para esse contato.
- Contas individuais e troca das próprias credenciais sem elevar permissões.
- Limpeza por período somente do histórico do painel, com prévia e confirmação.
- SQLite, idempotência, proteção contra repetição de webhooks, backup e retorno de versão.

Capacidade em carga real e recebimento final dependem da instalação, da conectividade e da validação operacional. A existência de testes automatizados não substitui essa conferência. Consulte [notas da versão](RELEASE-NOTES-2026-11-07.md) e [roteiro de homologação](ROTEIRO-HOMOLOGACAO-E-ENTREGA.md).
