# Decisoes e pendencias para homologacao

O [escopo consolidado de 04/11](ANALISE-ESCOPO-EXPANSAO-2026-11-04.md) substitui o adiamento do desenho da central registrado em outubro. Acompanhe código, publicação e testes reais no [estado de implementação](STATUS-EXPANSAO-2026-11-04.md).

## Decisoes ja aplicadas

- Projeto separado em `D:\BotLexradar`; nenhum arquivo do LexRadar 1.7.0 foi alterado.
- Ponte local somente de saída e leitura, sem CPF. O conector beta.5 sincroniza placa e datas disponíveis; AIT foi acrescentado ao código do extrator, mas ainda não ao conector instalado. Valor da multa sem origem normalizada identificada.
- Estado inicial sem disparos (`DISPATCH_ENABLED=false`).
- Todo lead exige aprovacao explicita e motivo registravel.
- Uma mensagem por telefone normalizado/campanha, mesmo com contatos repetidos; usa inicialmente o primeiro celular normalizado.
- Job marcado `sending` antes da chamada externa. Interrupcao nesse ponto exige reconciliacao manual para impedir duplicidade.
- Campanha permite principal com contingências ou rodízio entre linhas de disparo. Failover manual por padrão; automático apenas quando configurado. Linhas de atendimento e suporte não participam do disparo.
- Modelos, filtros por arquivo/lote e configurações ficam na VPS. Alterar textos não exige novo instalador. Campanhas já preparadas preservam o texto revisado.
- VPS e HTTPS definidos, backups diários e monitoramento local ativos; restauração isolada aprovada. Teste real de envio e aceite ainda pendentes.
- O pedido de novembro organiza a central em cinco áreas com indicadores, remessas, leads e configurações. Resposta pela mesma linha de origem continua sendo o fluxo principal; transferência para número dedicado não é obrigatória. Atendimento permanece desabilitado até o teste acordado.
- Temperatura depende de critérios comerciais aprovados: o motor configurável começa desligado e sem regras. Sem critério aplicável, o lead permanece Não classificado.
- A limpeza disponível para simulação é do histórico do painel, preservando remessas e estatísticas; a execução começa bloqueada enquanto seu alcance não estiver confirmado. Não equivale a apagar mensagens do WhatsApp.

## Decisoes necessarias antes de producao

1. Homologação real de envio, QR Code e webhooks na VPS definida, com Evolution API v2.3.7.
2. Gatilho de campanha: manual por lote, automatico por classificacao ou agenda.
3. Base legal/evidencia de autorizacao, texto de descadastro e lista de supressao.
4. Limites por chip/dia, janela de horario, delays minimo/maximo e feriados.
5. Regra para multiplos telefones do mesmo lead.
6. Templates oficiais e tratamento de respostas/transferencia humana.
7. Retencao de leads, mensagens, eventos e backups.
8. Estrategia de restauracao, monitoramento e responsavel por incidentes.

## Alerta de fornecedor

A Evolution API e uma integracao paralela sujeita a mudancas de contrato e risco de bloqueio. Rodizio e delay sao controles operacionais, nao mecanismos de garantia nem autorizacao para contornar regras da plataforma. A versao deve ser fixada somente depois do teste real de QR, envio e webhook na VPS escolhida.
