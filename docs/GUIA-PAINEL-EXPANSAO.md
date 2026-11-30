# Guia do painel LexRadar — Central de Expansão

Atualizado em 30/11/2026. Guia das funções do painel. O endereço, os modos e a configuração operacional são informados pelo responsável de cada instalação.

Salvar um modelo, aprovar contatos ou criar uma remessa em rascunho não envia mensagens. **Ativar com selecionados** prepara a fila dos contatos aprovados escolhidos; o processamento respeita conexão, limites, intervalos e janela. Envios, resposta automática, classificação e limpeza possuem configurações próprias. Importar do LexRadar atualiza contatos sem criar uma remessa automaticamente.

Consulte o [estado da implementação e as pendências de entrega](STATUS-EXPANSAO-2026-11-04.md) para saber o que já foi verificado e o que depende de teste real.

## Entrar e navegar

Quem usa o painel para consultar ou atender acessa o endereço HTTPS fornecido à equipe e entra em **Acesso da equipe**, com usuário e senha individuais. Use o endereço HTTPS fornecido pelo responsável da instalação.

Após a atualização de 30/11, entre uma vez com sua conta. A sessão fica ativa por até oito horas e é recuperada ao atualizar a página com F5 no mesmo navegador. Use **Sair** ao terminar em computador compartilhado. Atualizar a página não exige reinstalar o programa.

O conector é instalado somente nos computadores que precisam ler a base local do LexRadar. Ele abre o painel pelo atalho **LexRadar Bot**. Os demais computadores usam o navegador; conectar outro chip pelo QR Code não exige outro conector.

Use o menu lateral para escolher **Dashboard**, **Remessas**, **Atendimento**, **Leads** e **Configurações**. Os campos em edição permanecem ao trocar de área. Antes de recarregar ou fechar a página, salve as alterações dos modelos e das regras. O botão **Acesso da equipe** no cabeçalho abre a conta; para encerrar a sessão individual, clique em **Sair**. Sem autenticação, o formulário de entrada aparece aberto. Pelo conector já reconhecido, permanece recolhido e orienta usar o endereço HTTPS para entrar com conta individual. Os controles administrativos e de conexão ficam em **Configurações**.

### Atualizar o conector no computador que lê o LexRadar

O atualizador revisão 4 e o conector beta.8 precisam ser executados nos computadores que usam o conector. Disponibilizar o pacote não atualiza automaticamente uma instalação.

1. Baixe o [atualizador revisão 4](https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Atualizador-20261130-r4.zip) e use **Extrair tudo**.
2. Na pasta extraída, abra `AtualizarLexRadarBot.cmd` na conta normal do Windows, sem **Executar como administrador**.
3. Confira **revisão 4** no título. Se a instalação já estiver ativada na mesma produção, deixe o código vazio para reutilizar a ativação existente.
4. Clique em **Atualizar**, aguarde a conclusão e clique em **Abrir LexRadar Bot**.
5. Se aparecer um erro, use **Copiar relatório** e encaminhe o texto ao suporte antes de repetir.

Não é necessário reinstalar o programa do LexRadar nem inserir novamente um código antigo já usado. Computadores usados apenas pelo navegador não precisam do conector.

### O que cada perfil pode fazer

| Ação | Atendente | Gestor | Administrador principal |
| --- | --- | --- | --- |
| Consultar Dashboard, histórico de Remessas e Leads abordados | Sim | Sim | Sim |
| Consultar conversas e assumir/liberar atendimento | Sim | Sim | Sim |
| Responder por texto, áudio e arquivo | Após a liberação do atendimento | Após a liberação do atendimento | Após a liberação do atendimento |
| Revisar, aprovar ou bloquear destinatários; editar modelos e preparar remessas | Não | Sim | Sim |
| Gerenciar linhas e configurar regras/automação | Não | Sim | Sim |
| Simular limpeza do histórico | Não | Sim | Sim |
| Criar ou remover usuários da equipe | Não | Não | Sim |
| Emitir ou revogar ativações do conector | Não | Não | Procedimento administrativo na VPS |

O administrador principal abre o atalho **LexRadar Bot** em um computador com conector já ativado. Esse acesso permite cadastrar os perfis **Atendente** e **Gestor** em **Configurações → Usuários da equipe**. Cada pessoa entra pelo navegador com sua própria conta. A credencial de uma instalação ativada é administrativa; não instale o conector para conceder somente acesso de atendente e não compartilhe seu token.

## Dashboard

1. Escolha **Últimos 7 dias** ou **Últimos 30 dias**.
2. Se necessário, filtre pela temperatura: Frio, Morno, Quente ou Não classificado.
3. Clique em **Aplicar filtros**. **Atualizar dados** consulta novamente a área atual.

Os indicadores mostram contatos únicos com envio confirmado no período, quantos responderam, quantos continuam sem resposta e quantos têm classificação quente. O gráfico agrupa as respostas pela data do primeiro envio a cada contato no período. A distribuição apresenta as temperaturas registradas.

Uma pessoa pode aparecer em mais de uma remessa e continuar contando como um único contato no Dashboard. **Respondeu** significa mensagem recebida do cliente; confirmação de leitura não significa resposta. A classificação usada no recorte é a última ocorrência confirmada do contato naquele período.

Se não houver dados, o painel mostra zero ou informa que não há envios. Os números ilustrativos do PDF não são usados. Outros períodos ainda dependem da definição da equipe.

## Leads: consultar e revisar destinatários

### Consultar quem já recebeu

Na parte superior de **Leads**, filtre nome, placa, telefone ou processo, temperatura, origem/arquivo e período. Clique em **Filtrar**.

- Multa/infração usa a placa como identificação principal, quando disponível; processo usa o nome.
- A data mostrada é a **data de envio**, não a data da infração ou da publicação.
- O último retorno apresenta somente **Respondeu** ou **Sem resposta**.
- Use **Anterior** e **Próxima** para navegar. **Abrir** leva à conversa vinculada àquele envio, quando ela estiver disponível.

Essa consulta mostra envios confirmados. Pendentes, falhas e resultados sem confirmação podem ser conferidos no detalhe da remessa.

### Revisar a próxima remessa — gestor e administrador

1. Abra **Revisar contatos para a próxima remessa**.
2. Escolha o **arquivo/lote** e, se necessário, o código da infração. Arquivos com o mesmo nome em lotes diferentes aparecem separados.
3. Confira os dados e a situação dos contatos. A revisão carrega até **50 contatos por página**.
4. Marque contatos individualmente ou use um dos botões abaixo.
5. Informe o **Motivo da revisão** e clique em **Aprovar**, **Voltar para revisão** ou **Bloquear**, conforme o caso.

| Botão | Resultado |
| --- | --- |
| **Selecionar página atual** | Acrescenta somente os contatos carregados nessa página |
| **Selecionar todos do filtro** | Consulta os identificadores e seleciona os contatos de todas as páginas que correspondem ao arquivo/lote e à infração escolhidos |
| **Limpar seleção** | Desmarca todos os contatos selecionados |

A quantidade em **lead(s) selecionado(s)** inclui outras páginas. Virar a página mantém essa seleção. Alterar arquivo ou infração limpa a seleção anterior. Uma atualização da base pode retirar da seleção contatos que deixaram de pertencer ao filtro.

Sincronizar novamente os mesmos dados não invalida a seleção. Se os dados mudarem depois da conferência, a aprovação ou ativação será bloqueada. Use **Atualizar seleção**, junto aos contatos, confira os dados atualizados e confirme novamente. Os contatos que continuam no filtro permanecem marcados; os que saíram são retirados com aviso. Atualizar não aprova nem ativa a remessa automaticamente. Em Leads, **Atualizar dados** também recarrega essa revisão para gestores.

Para conferir a prévia, deixe **exatamente um contato selecionado e carregado na página atual**. Um contato selecionado em outra página precisa ser aberto na página dele. Uma seleção de mil contatos não gera uma única prévia representando todos.

## Remessas: modelos, preparação e acompanhamento

### Enviar teste para meu número — gestor e administrador

1. Em **Remessas → Enviar teste para meu número**, escolha a linha conectada que enviará a mensagem.
2. Escolha **Modelo para testar**, confira **Nome do atendente na mensagem** e selecione **Contato usado somente para preencher o texto**. Se necessário, busque o contato pelo nome ou pela placa nessa mesma área. O tipo do contato deve corresponder ao tipo do modelo: Multa ou Processo.
3. Informe um número próprio ou da equipe, com DDD, para receber o teste. O contato escolhido fornece somente os dados do texto; o destinatário é esse número próprio. Não é necessário cadastrá-lo como lead. Para texto livre, mantenha **Escrever minha mensagem**. Também é possível copiar uma prévia já gerada de remessa.
4. Clique em **Conferir teste**. Nome, atendente, descrição e demais variáveis usadas serão preenchidos a partir dos dados disponíveis. Leia a linha, o destinatário e o texto e clique em **Enviar uma mensagem de teste**. Confirme o número na janela que abrir.
5. Confira o recebimento no celular destinatário. A confirmação de aceitação pelo WhatsApp ainda não comprova a entrega ao aparelho.

Cada clique confirmado envia somente uma mensagem para o número informado. Esse fluxo funciona com os envios gerais desligados e não cria lead, remessa ou tarefa na fila de clientes. O teste respeita a conexão, a pausa, os bloqueios e o limite diário da linha. Há limite de dez testes por minuto. Em resultado sem confirmação, confira o aparelho antes de usar **Novo teste**; o sistema não repete automaticamente. O histórico de testes fica separado das remessas.

Dados ausentes são indicados pelo nome do campo e não são inventados. Em **Modelos de mensagem**, o campo **Tipo** deve corresponder ao texto e aos contatos. Depois de editar nome, tipo ou texto, clique em **Salvar modelo** antes de gerar prévias. Uma mensagem de teste já conferida é enviada como apareceu na prévia; alterações posteriores no contato não trocam seu destinatário.

### Salvar um modelo — gestor e administrador

1. Em **Remessas → Modelos de mensagem**, escolha um modelo para editar ou clique em **Adicionar modelo**.
2. Preencha **Nome do modelo**, **Tipo** e **Texto completo**.
3. Use os botões de variáveis para inserir campos, como `{{nome}}`, `{{placa}}`, `{{nome_atendente}}` ou `{{descricao_infracao}}`, no lugar desejado do texto.
4. Quando usar a variável de empresa, informe **Nome da empresa** e clique em **Salvar empresa**.
5. Clique em **Salvar modelo**. Aguarde a confirmação antes de usar a prévia ou criar a remessa.

Os dados são preenchidos por contato. Um campo exigido pelo texto precisa existir na origem sincronizada ou na configuração correspondente. A prévia informa os dados ausentes; o sistema não inventa placa, data, AIT ou valor da multa. Os campos disponíveis no código não garantem que a versão instalada do conector ou a base do cliente já forneçam todos eles.

A disponibilidade de AIT, valor da multa e demais campos depende dos dados na origem e da versão do conector realmente instalada. Atualizar para o beta.8 não cria dados ausentes no LexRadar. Os nomes Quente, Morno e Frio dos modelos não classificam os contatos automaticamente.

Editar ou excluir um modelo preserva o texto de remessas já preparadas. Para usar a versão revisada em um rascunho, use **Atualizar rascunho com a configuração acima**. Se a remessa já tiver fila, pause e use **Revisar pendentes com a configuração acima**, conforme o procedimento abaixo. Salvar modelos é feito no painel e não exige outro instalador.

### Preparar e conferir

1. Em **Leads**, selecione um contato da página atual para a conferência.
2. Em **Remessas → Preparar remessa**, informe o nome da campanha/remessa e o atendente, escolha o modelo salvo e clique em **Gerar prévia do lead selecionado**.
3. Confira o texto e as variáveis. Se faltar um dado, corrija a origem ou o modelo antes de continuar.
4. Volte a **Leads**, selecione os destinatários corretos e aprove os contatos após a revisão. Confira se são compatíveis com o tipo do modelo.
5. Volte a **Remessas** e confira modelo, linha principal, outras linhas, distribuição, intervalos e janela de envio.
6. Em **Distribuição**, escolha **Rodízio entre linhas de disparo**. A opção **Incluir todas as linhas habilitadas no rodízio** vem marcada; confira a quantidade e os nomes no resumo. Para escolher somente algumas linhas, desmarque essa opção e selecione as participantes. O rodízio precisa de pelo menos duas linhas e só usa as linhas elegíveis incluídas na remessa, respeitando pausa, conexão e limites.
7. Clique em **Criar campanha em rascunho**.
8. Na lista **Campanhas e roteamento**, confira o nome e a versão do modelo, **Ver texto desta remessa**, as linhas, os intervalos salvos e a janela. Depois clique em **Ativar com selecionados** e confira a confirmação para preparar a fila dos contatos selecionados e aprovados.

O intervalo mínimo/máximo está em **segundos** e vale entre os envios da mesma remessa, contado após a resposta do provedor. A janela de horário também precisa permitir o envio. Alterar os campos do formulário não modifica automaticamente uma remessa já criada.

### Atualizar rascunho ou revisar uma fila pausada

Para um rascunho sem mensagens preparadas, ajuste o formulário **Preparar remessa**, salve o modelo e clique em **Atualizar rascunho com a configuração acima** na remessa desejada. Confira novamente a mensagem, as linhas e os intervalos salvos antes de ativar. Um modelo alterado depois da criação do rascunho exige essa revisão.

Para atualizar uma remessa que já tem mensagens pendentes:

1. Clique em **Pausar**, se ela estiver ativa.
2. Em **Preparar remessa**, escolha o modelo salvo e o atendente; confira as linhas participantes, os intervalos e a janela de envio.
3. Na remessa pausada desejada, clique em **Revisar pendentes com a configuração acima**.
4. Confira a quantidade de pendentes, a versão do modelo, as linhas, os intervalos e a prévia preenchida do primeiro contato pendente.
5. Clique em **Salvar revisão sem enviar** e confirme. A prévia vale por cinco minutos; se os dados ou a configuração mudarem, gere outra prévia.
6. A remessa continua **pausada**. Confira os dados salvos e, quando desejar iniciar, clique em **Retomar fila revisada**.

A revisão altera somente mensagens pendentes que nunca tiveram uma tentativa. Os envios confirmados e as falhas anteriores ficam intactos. Não crie outra remessa para substituir os pendentes da anterior, pois isso pode incluir novamente contatos já enviados. Um envio em andamento ou sem confirmação, dados obrigatórios ausentes ou pendentes já tentados impedem essa revisão; confira o motivo exibido antes de continuar.

**Exemplo de mil destinatários:** escolha o arquivo/lote em Leads, use **Selecionar todos do filtro**, confira a quantidade de 1.000, revise/aprove e prepare a remessa. Não é necessário abrir vinte páginas para marcar todos. Mil destinatários não exigem mil números de WhatsApp nem mil conectores. A fila continua sem enviar enquanto os envios estiverem desligados.

### Acompanhar o histórico e o progresso

Use os filtros de data, tipo, situação e origem/arquivo em **Histórico de remessas**. A origem exibida é a informação disponível; o nome do arquivo não garante a identificação do Diário Oficial.

Os filtros selecionam remessas com movimentação no recorte. Seus totais e progresso consideram a remessa inteira. Assim, dez pendências antigas não desaparecem ao consultar uma remessa com noventa envios recentes.

- Os cartões mostram Remessas, Contatos, Responderam e Não responderam. Contatos pode repetir uma pessoa em remessas diferentes.
- O progresso separa enviados, pendentes, falhas e resultados **sem confirmação**. Fim do processamento não significa que todos receberam.
- **Ver detalhes** mostra destinatários, texto histórico, data/hora, linha, número usado no envio e resultado de envio/entrega. O número histórico não muda quando o chip da linha é trocado; quando ele não foi registrado, o painel informa essa ausência. A lista tem páginas próprias.
- **Abrir** acessa a conversa vinculada ao envio, quando disponível.
- **Pausar** interrompe os próximos envios daquela campanha; uma mensagem em processamento pode terminar. **Retomar fila revisada** continua os pendentes sem recriar mensagens já confirmadas. Se o modelo salvo mudou, revise os pendentes antes de retomar.

Mensagens sem confirmação exigem conferência antes de qualquer nova tentativa. O bot não repete automaticamente um envio ambíguo.

## Atendimento

1. Escolha **Todas**, **Responderam** ou **Sem resposta**. Também é possível buscar nome, placa ou telefone e filtrar a linha. A lista mostra o horário original da última mensagem; um evento recebido com atraso não passa a ter o horário da reconexão.
2. A lista carrega até **50 conversas por página**. Use **Anterior** e **Próxima** para consultar as demais; alterar a busca ou o filtro retorna à primeira página.
3. Abra uma conversa e confira o contato, a remessa e a **linha de origem** nos dados laterais.
4. O painel tenta assumir o atendimento ao abrir. Se necessário, use **Assumir atendimento**. Uma conversa reservada por outra pessoa apresenta um aviso.
5. Quando os envios estiverem liberados, escreva a mensagem e clique em **Enviar resposta**.
6. Use **Liberar atendimento** quando outra pessoa precisar continuar.

A resposta sai pelo **mesmo número da conversa**. A equipe não precisa abrir um WhatsApp Web para cada chip. Trocar de área preserva o rascunho. Ao trocar de conversa, o campo de resposta é limpo; confira o destinatário antes de escrever e enviar.

O histórico reúne as mensagens registradas pela aplicação e os envios das remessas vinculadas, inclusive contatos ainda sem resposta. Não há promessa de importar automaticamente todas as conversas antigas do WhatsApp.

Ao abrir uma conversa, o painel carrega as últimas **50 mensagens**. Use **Carregar mensagens anteriores** para consultar mais, em blocos de até 50. A quantidade carregada e o total aparecem acima do histórico. Carregar mensagens anteriores preserva o rascunho e a posição da leitura; atualizar a conversa mantém as mensagens já carregadas e inclui as novas sem duplicar. Se uma limpeza tiver removido o ponto de consulta, o painel avisa e reabre a parte mais recente, preservando o rascunho.

### Áudio e arquivos

- **Gravar áudio:** autorize o microfone no navegador por HTTPS, grave, clique em **Parar gravação**, ouça a prévia e escolha **Enviar gravação**.
- **Anexar arquivo ou áudio:** envie um áudio existente ou documento/imagem de até **6 MB**.
- Documentos e imagens permitidos na interface: PDF, PNG, JPEG, WebP, TXT, DOCX e XLSX. O conteúdo também é validado pelo servidor.
- Nos arquivos recebidos/enviados, use **Ouvir áudio**, **Baixar imagem** ou **Baixar arquivo**, conforme o tipo. O acesso exige uma sessão autorizada e disponibilidade da mídia.

Enquanto o atendimento estiver desligado, os controles de envio permanecem indisponíveis. **Enviar link para outra linha** é uma opção específica de abrir outra conversa; não é necessário para responder pela linha original. Os botões de retorno e encaminhamento comercial do protótipo ainda não têm um fluxo aprovado.

## Configurações — gestor e administrador

### Linhas e QR Code

1. Cadastre a linha em **Linhas do WhatsApp** e gere o QR Code.
2. Escaneie com o número que será conectado e use **Verificar conexões**. Confira o telefone mostrado. O painel também consulta o estado automaticamente a cada 15 segundos enquanto Configurações ou Remessas estão visíveis.
3. Salve nome, função e limite diário. Somente a função **Disparo** participa das remessas.
4. **Pausar** retira a linha dos próximos envios. **Ativar como reserva** disponibiliza novamente uma linha conferida; ela ainda precisa estar conectada e selecionada na remessa.

Para substituir um número conectado, use **Desconectar / trocar número** e leia a confirmação. A linha é pausada antes da desconexão. Escaneie o novo QR, confira a conexão e ative a linha somente depois dessa conferência. O histórico existente não deve ser apagado para fazer a troca.

**Excluir linha** desconecta e remove somente a linha escolhida das opções de uso, preservando os registros históricos. A exclusão é bloqueada se houver envios pendentes associados à linha. Se o provedor não confirmar a exclusão, a linha fica visível e pausada para conferência. Um nome interno excluído não pode ser reutilizado; escolha outro nome ao cadastrar sua substituta.

### Trocar meu usuário ou senha

Abra **Acesso da equipe → Meu acesso**. Informe o usuário desejado e a senha atual. Para trocar a senha, preencha também **Nova senha** e **Confirmar nova senha**; deixe ambos vazios para manter a senha. Clique em **Salvar meu acesso**. Todas as sessões dessa conta serão encerradas e será necessário entrar com os novos dados. A conta mantém suas permissões e não altera o acesso à Hostinger.

O cadastro permite a quantidade superior a vinte solicitada; a capacidade simultânea e a troca real de números precisam ser homologadas na infraestrutura utilizada. Cadastrar números não elimina limites de envio nem garante ausência de bloqueio pelo WhatsApp.

### Temperatura automática

Em **Temperatura automática dos leads**, cadastre apenas os critérios aprovados pela equipe. Cada regra tem nome, temperatura e condições pelos dados disponíveis. Todas as condições da regra precisam ser atendidas. Use **Adicionar condição**, **Remover condição** e **Excluir regra** para ajustar o cadastro.

Salvar regras com a ativação desmarcada mantém a classificação desligada. Depois da aprovação dos critérios, o gestor pode marcar **Ativar classificação nas próximas remessas** e salvar explicitamente. Regras conflitantes impedem preparar a remessa até a correção; sem regra correspondente, o contato fica **Não classificado**. Mudanças valem para novas preparações e preservam os registros anteriores.

Nenhuma regra comercial de frio, morno ou quente foi definida pela programação em nome da equipe.

### Simular limpeza do histórico

Em **Histórico de mensagens**, informe início, fim e linha; clique em **Simular limpeza**. As datas incluem os dias informados no horário de Brasília. A prévia mostra quantidades de mensagens, mídias e conversas atingidas, sem apagar conteúdo.

**A exclusão somente do histórico do painel depende da habilitação pelo responsável da instalação.** Após simular a limpeza, digite exatamente **APAGAR HISTÓRICO DO PAINEL**, clique em **Apagar histórico do painel** e confirme a pergunta exibida. A prévia vale por cinco minutos; alterar período ou linha invalida a prévia anterior. A limpeza preserva remessas, estatísticas e bloqueios. Não apaga mensagens do WhatsApp; backups anteriores seguem sua própria retenção. Se a página estava aberta antes da liberação, atualize-a e simule novamente.

Quando a limpeza remove todas as mensagens de uma conversa, ela sai da lista de **Atendimento** e a conversa aberta é desmarcada. Se houver mensagens fora do período escolhido, elas continuam visíveis. Uma nova mensagem faz a conversa reaparecer, sem recuperar o conteúdo apagado. Também é possível abrir novamente uma conversa vazia pelo formulário de novo atendimento. Os indicadores de resposta das remessas permanecem preservados.

### Equipe e resposta automática

Somente o administrador principal adiciona ou remove usuários em **Usuários da equipe**. O gestor também acessa a configuração de resposta automática. Essa automação começa desligada e deve continuar assim até aprovação do texto, das funções de linha e do intervalo por conversa.

## Antes de considerar a entrega concluída

Confirmar publicação, modelos finais, dados disponíveis e regras de temperatura; definir o alcance da limpeza; combinar linha, destinatário e horário do teste real. Validar texto, áudio, anexos, rodízio, QR e acessos antes de liberar uso ampliado.

Os testes locais de mil destinatários e de várias linhas usaram bases e provedor simulados. Eles não substituem recebimento real no WhatsApp nem o aceite da equipe. A emissão e a revogação de códigos do conector continuam pelo [procedimento administrativo de ativação](CONNECTOR-ACTIVATION.md); não há uma tela de autoatendimento para isso.
