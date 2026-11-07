# Homologação e entrega — LexRadar

Preparado em 04/11/2026 a partir do [checklist vigente](ANALISE-ESCOPO-EXPANSAO-2026-11-04.md). Este roteiro registra a conferência com a equipe; não constitui aceite nem autorização de envio. A situação técnica e suas evidências estão no [status da expansão](STATUS-EXPANSAO-2026-11-04.md).

O painel está publicado na VPS atual em [srv2131161.hstgr.cloud](https://srv2131161.hstgr.cloud/). Campanhas e atendimento permanecem com envios desligados. Os testes simulados não substituem as etapas reais abaixo.

## 1. Fechar as definições

| Definição | Decisão a registrar | Situação |
| --- | --- | --- |
| VPS definitiva | Receber endereço/acesso autorizado da nova VPS, definir endereço do painel e janela de migração, preservar o estado e validar no destino | Pendente; atual usada temporariamente |
| Modelos e dados | Textos finais; campos indispensáveis; origem de empresa, AIT e valor da multa quando usados | Pendente |
| Temperatura | Critérios de frio, morno e quente; quando aplicar e se a resposta altera a classificação | Pendente; motor desligado |
| Limpeza | Somente painel ou pedido distinto no WhatsApp; período e linhas; efeitos em remessas, estatísticas e backups | Pendente; somente simulação disponível |
| Períodos e botões | Períodos além de 7/30 dias; manter ou retirar retorno/comercial e qual seu fluxo | Pendente |
| Capacidade | Mais de 20 linhas cadastradas; quantidade simultânea e volume real a comprovar na infraestrutura definitiva | Pendente |
| Equipe | Pessoas, perfis e responsáveis pela operação/administração | Pendente |
| Histórico e anexos | Registro a partir da central ou necessidade de histórico anterior; formatos/tamanho esperados | Pendente de aceite; interface aceita até 6 MB |
| Resposta automática | Texto, gatilho, linhas e frequência, se for utilizada | Pendente; manter desligada |

Dados ausentes não serão inventados para concluir uma prévia. O beta.6 disponível para download acrescenta leitura local de AIT e sincronização em lotes; ainda não foi instalado ou ativado nos computadores do cliente. O beta.5 pode abrir o painel novo sem reinstalação. Uma mudança no extrator local precisa de atualização própria; salvar textos no painel continua sendo tarefa na VPS.

## 2. Autorizar e limitar o teste real

Preencher antes de habilitar qualquer modo de envio:

- [ ] Responsável que autoriza: ____________________.
- [ ] Destinatário(s) da própria equipe e confirmação de autorização: ____________________.
- [ ] Linha(s) remetente(s): ____________________.
- [ ] Horário e duração: ____________________.
- [ ] Texto aprovado, modelo/versão e quantidade máxima: ____________________.
- [ ] Mídias autorizadas e participantes para responder: ____________________.
- [ ] Conferir filas de **todas** as remessas e automações; nenhum outro destinatário pode ficar elegível fora do teste.
- [ ] Registrar estado anterior e backup verificado; combinar como interromper e retornar aos envios desligados.

O roteiro de [operação da VPS](OPERACAO-PRODUCAO.md) explica as variáveis e a recriação de somente o bot. Habilitar o worker pode processar outras filas elegíveis; selecionar uma remessa no navegador não limita o worker. A quantidade e as linhas devem corresponder à autorização concreta.

## 3. Conferir o fluxo completo

Em cada caso, anotar data, responsável, resultado e referência da evidência na tabela da seção 4. Usar dados reais autorizados quando o caso exige integração; falha ou resultado incerto deve permanecer visível.

| Caso | Ação | Resultado esperado |
| --- | --- | --- |
| H01 — acesso | Administrador abre pelo conector existente; atendente/gestor entram pelo HTTPS com contas próprias | Sem reinstalar para ver o painel; permissões correspondem ao perfil |
| H02 — navegação | Percorrer as cinco áreas, filtros e rascunhos, inclusive tela menor | Sem perder edição; sem acesso a ações de outro perfil; sem números fictícios |
| H03 — sincronização | Sincronizar uma instalação LexRadar autorizada e conferir arquivo/lote, identificador e contagens | Origem correta, sem duplicação nem alteração da base original |
| H04 — modelos | Salvar um modelo e gerar prévia de multa/recurso e processo | Texto/formatação preservados; nome/placa e datas corretos; dados ausentes impedem preparação |
| H05 — seleção | Filtrar arquivos/lotes distintos, selecionar página e depois todos do filtro | Quantidade global correta; nenhum contato de outro arquivo; nova importação exige revalidação |
| H06 — remessa | Escolher modelo, revisar/aprovar e preparar somente destinatários autorizados | Texto e versão congelados; nenhum envio antes da liberação |
| H07 — envio real | Liberar o teste limitado e conferir no aparelho destinatário | Uma mensagem por job; remetente, personalização e status corretos |
| H08 — resposta | Equipe responde ao remetente; abrir atendimento correspondente | Mesma conversa/linha; Respondeu nas consultas; leitura não conta como resposta |
| H09 — equipe | Assumir conversa com um usuário e tentar atender com outro | Reserva respeitada; liberar permite continuidade; sem resposta simultânea indevida |
| H10 — texto e áudio | Responder texto, gravar microfone por HTTPS, ouvir prévia e enviar áudio autorizado | Recebimento real pela mesma linha; reprodução no painel; permissão negada permite correção |
| H11 — arquivos | Enviar/receber formatos acordados e conferir acesso sem login | Arquivo íntegro; tamanho/formato validados; acesso sem autorização recusado |
| H12 — rodízio | Distribuir equipe autorizada entre as linhas do cenário combinado, incluindo duas voltas | Um contato por linha antes de repetir; intervalos, janela e limites compartilhados |
| H13 — pausa e falha | Pausar/retomar; simular indisponibilidade combinada e conferir resultados | Mesmos jobs/textos; sem repetição automática de envio incerto; outras filas elegíveis não bloqueadas |
| H14 — QR | Trocar/reconectar somente uma linha autorizada para o teste | Histórico preservado com remetente antigo; linha pausada até conferência explícita |
| H15 — progresso | Conferir remessa com pendências e conclusão; filtrar data/tipo/origem | Total integral; enviados, pendentes, falhas e incertos separados; origem identificável |
| H16 — métricas | Reconciliar Dashboard/Leads/Remessas com envios e respostas do teste | Contatos únicos distinguíveis de mensagens; temperatura coerente; sem duplicação de eventos |
| H17 — temperatura | Configurar apenas regras aprovadas e conferir casos positivos, negativos e conflitantes | Classificação automática rastreável; sem regra fica Não classificado; histórico preservado |
| H18 — limpeza | Aprovar alcance, simular e só então autorizar eventual exclusão concreta | Somente conteúdo/linhas/período aprovados; estatísticas e idempotência conforme alcance; mídia não reaparece |
| H19 — capacidade | Conectar quantidade acordada e acompanhar uso de CPU, memória, disco e latência | Capacidade comprovada registrada; não presumida pelo cadastro ou por simulação |
| H20 — continuidade | Reinício combinado e conferência de backup/restauração isolada | Mesmos registros, sessões/credenciais e ausência de reenvio; reboot completo só em janela acordada |
| H21 — administração | Responsável demonstra criar/revogar usuário e emitir/revogar ativação em terminal privado | Operação sem editar código nem depender da chave privada de desenvolvimento |

O cenário de mil destinatários e o de 24 linhas foram exercitados com dados/provedor simulados. Se fizerem parte do aceite real, combinar previamente destinatários, linhas e volume; este documento não autoriza mil mensagens. Troca de QR, exclusão, reinício e revogação também exigem identificar o alvo concreto da conferência.

## 4. Registrar execução e aceite

| Caso/definição | Data e responsável | Resultado e evidência | Pendência ou aceite |
| --- | --- | --- | --- |
| A preencher na conferência | — | — | Não executado |

Não registrar senhas, tokens, códigos de ativação ou conteúdo pessoal desnecessário nas evidências. Relatórios técnicos podem usar contagens e identificadores internos, com acesso restrito.

## 5. Entregar a operação

- [ ] Indicar responsável do cliente pela VPS e entregar seu acesso próprio conforme o contrato/acordo; não compartilhar a chave privada de desenvolvimento.
- [ ] Concluir e validar a migração para a nova VPS definitiva antes da liberação final; repetir saúde, acesso, sincronização, sessões, backup e teste autorizado no destino.
- [ ] Demonstrar criação de usuários pelo conector administrativo já ativado; atendentes usam navegador e conta individual.
- [ ] Entregar [guia do painel](GUIA-PAINEL-EXPANSAO.md), [ativação/revogação](CONNECTOR-ACTIVATION.md), [operação](OPERACAO-PRODUCAO.md) e [backup/recuperação](BACKUP-RESTORE.md).
- [ ] Registrar endereço atual, versão/pacote, backup verificado e procedimento de retorno. Se mudar o domínio no futuro, revisar também a origem dos conectores instalados.
- [ ] Definir destino externo protegido de backup e alertas, se contratado/solicitado; atualmente ambos permanecem na própria VPS.
- [ ] Identificar dados de teste, preservar dados do cliente e autorizar separadamente qualquer limpeza.
- [ ] Listar divergências abertas; não registrar aceite integral enquanto requisito acordado estiver sem comprovação.
- [ ] Registrar aceite e condições finais do bot original e da central/expansão, distinguindo entregas conforme o acordo.
- [ ] Liberar uso ampliado somente após o teste acompanhado e a decisão expressa do responsável.

Responsável pela VPS: ____________________. Administrador do painel: ____________________.

Data da entrega: ____________________. Aceite do cliente: ____________________.

Pendências aceitas com prazo e responsável: ____________________.
