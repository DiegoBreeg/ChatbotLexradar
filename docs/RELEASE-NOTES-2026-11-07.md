# Versão consolidada — 07/11/2026

A central integra sincronização de contatos do LexRadar, revisão de destinatários, modelos com variáveis e remessas com fila persistente. O atendimento inclui contas individuais, atribuição de conversas, histórico paginado e mídias.

## Ajustes finais

- Teste para número próprio com modelo, contato de origem e atendente na mesma área; o destinatário permanece o número informado para receber o teste.
- Validação estrita de variáveis, tipo do modelo e campos necessários antes de enviar.
- Identificação das linhas por número, atualização automática de conexão e exclusão com preservação de histórico e bloqueio de operações em andamento.
- Troca do próprio usuário e senha, exigindo a senha atual e encerrando sessões da conta.
- Limpeza confirmada do histórico por período e linha; conversas totalmente vazias saem do Atendimento.
- Revisão do histórico para descartar conteúdo antigo em memória, inclusive respostas atrasadas de páginas anteriores à limpeza.
- Preservação de remessas, estatísticas, bloqueios, idempotência e proteção contra reaparecimento de mensagens apagadas.

## Conferência

Execute npm test e npm run check com Node.js 22.13 ou superior. O ambiente Linux também valida os procedimentos de implantação compatíveis. Os testes usam dados sintéticos; validar recebimento e comportamento em operação continua sendo uma etapa de cada instalação.

Credenciais, bancos, códigos de ativação, pacotes de cliente, backups, evidências com dados reais e inventário privado de produção não são publicados neste repositório.
