# Central de atendimento — operação e homologação

**Situação em 13/10:** configuração e desenho da central adiados a pedido do usuário, enquanto são concluídas as outras pendências. Alexia enviará uma proposta de interface; a etiqueta de contatos frios/alterada após orçamento será detalhada nessa retomada. O fluxo principal será responder pela mesma linha de origem. Números dedicados e transferência por link são opções implementadas, não requisitos desse fluxo. O atendimento permanece desligado; as instruções abaixo servem para a futura homologação.

## Acesso

O conector continua lendo o LexRadar no computador e sincronizando a VPS. O painel local continua em `http://127.0.0.1:3100/`. Os integrantes da equipe acessam a central diretamente em `https://srv2131161.hstgr.cloud/`, com usuário e senha individuais; não precisam instalar o conector para atender.

No painel administrativo conectado, abra **Usuários da equipe** e cadastre cada pessoa com senha de pelo menos 12 caracteres. Atendentes consultam e respondem às conversas. Gestores também configuram a automação e as funções das linhas. Somente o administrador principal cadastra ou remove usuários. Sessões duram oito horas; sair ou remover um usuário revoga o acesso correspondente. Todas as contas pertencem à mesma equipe e base deste projeto.

## Linhas

Cadastre e conecte os números por QR Code. Confira o telefone mostrado depois de verificar as conexões. Salve a função de cada linha: **Disparo**, **Atendimento** ou **Suporte**. Somente linhas de disparo participam das campanhas, inclusive depois de uma alteração de função.

Uma resposta ao disparo aparece na conversa daquele número. O botão **Enviar link de atendimento** envia o link `wa.me` da linha de atendimento ou suporte escolhida. O histórico original permanece na linha de disparo. Quando o cliente abre o link e escreve, começa a conversa no destino. Também é possível abrir **Novo atendimento ou suporte** e cadastrar um contato para atendimento manual nessa linha; cadastrar não envia mensagem.

## Conversas e áudio

Selecione a conversa e assuma o atendimento antes de responder. A reserva dura cinco minutos e é renovada durante o uso da tela; outro atendente recebe um aviso se tentar assumir uma reserva ativa. Use **Liberar atendimento** para disponibilizá-la à equipe.

As respostas saem pela linha da conversa selecionada. É possível escrever texto, enviar arquivo de áudio ou gravar pelo microfone. A gravação exige navegador compatível, contexto seguro e permissão do microfone. Ouça a prévia e clique para enviar. Limite da interface: 6 MB por áudio, compatível com o conector instalado. Recebidos e enviados podem ser reproduzidos pelo painel, dependendo da disponibilidade do arquivo no provedor; os áudios carregados são guardados em cache protegido na VPS.

A tela consulta novas mensagens a cada 15 segundos enquanto está visível. A atualização preserva o rascunho. O histórico começa com os eventos recebidos pela central; não há importação automática das conversas antigas do WhatsApp.

Se um envio ficar **não confirmado**, confira a conversa no WhatsApp antes de repetir. A aplicação não repete automaticamente uma tentativa ambígua. Um evento posterior pode aparecer no histórico sem que o item incerto seja reconciliado automaticamente; confira antes de qualquer nova tentativa.

## Resposta automática

Inicialmente desligada. Configure texto, funções de linha e intervalo de 24 a 720 horas por conversa. A regra responde somente a mensagem recebida, respeita o intervalo e não reage aos próprios envios nem a pedidos de interrupção. O atendimento humano também inicia o intervalo de proteção. Durante a homologação, mantenha a opção desligada até aprovar o texto e o comportamento.

## Modelos, arquivos e rodízio

O filtro por arquivo usa também o lote de importação para separar arquivos com o mesmo nome. Pode ser combinado com o código de infração. Alterar o filtro limpa a seleção, e **Selecionar visíveis** seleciona apenas esse grupo. Registros sem arquivo ficam no grupo próprio.

Empresa pode ser salva no painel. São aceitos os aliases `nome_cliente`, `placa_veiculo` e `numero_ait`, além dos botões de variáveis. AIT, valor e datas só preenchem quando existem no contato sincronizado. A implantação da central não amplia automaticamente os campos extraídos pelo conector instalado. Uma ausência exigida pelo modelo bloqueia sua preparação.

Na campanha, escolha **Linha principal** ou **Rodízio entre linhas de disparo**. Rodízio alterna as linhas conectadas e respeita seus limites. Um telefone repetido em registros diferentes gera somente um job naquela campanha. Uma alteração do modelo vale para novas campanhas; campanhas preparadas preservam o texto revisado.

## Liberação

`DISPATCH_ENABLED=false` mantém campanhas sem envio. `ATTENDANCE_ENABLED=false` mantém respostas manuais e automáticas sem envio. São controles independentes; a central permite consulta e configuração durante a validação.

Antes de habilitar, combinar linhas, destinatários da equipe e horário; testar recebimento, texto, áudio, link, suporte, status, reserva por atendente e ausência de duplicidade. Depois testar uma campanha pequena revisada e registrar o aceite. A existência de botões no painel e os testes simulados não comprovam entrega real de mensagens.

Veja o [checklist completo](CHECKLIST-FINALIZACAO.md) e os [procedimentos de backup](BACKUP-RESTORE.md).
