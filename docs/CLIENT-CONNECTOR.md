# LexRadar Bot para Windows

Guia do conector **1.0.0-beta.8** e do atualizador **revisão 4**. Preparar ou publicar um pacote não atualiza automaticamente os computadores. Use o link desta revisão fornecido pelo suporte.

O conector identifica os resultados concluídos com telefone na base local do LexRadar e os envia ao painel para revisão. Ele funciona separado do programa LexRadar, sem alterar seu executável ou seus dados. O painel atual é https://srv2131161.hstgr.cloud/.

## Atualizar um computador que já usa o bot

1. Baixe o ZIP do **Atualizador revisão 4** fornecido pelo suporte e escolha **Extrair tudo**.
2. Abra **AtualizarLexRadarBot.cmd** com dois cliques, na mesma conta normal do Windows que usa o bot, sem Executar como administrador.
3. Confira que o título mostra **revisão 4**. Deixe o campo de código vazio e clique em **Atualizar**.
4. Aguarde a conclusão e clique em **Abrir LexRadar Bot**.

O atualizador confere o pacote aprovado, valida o acesso já instalado e guarda a instalação anterior em backup privado. Uma ativação válida desta produção mantém o identificador e as credenciais: não precisa de outro código. A porta local e o intervalo de sincronização também são preservados.

Se o acesso existente não puder ser validado, o atualizador preserva a instalação anterior e apresenta um relatório. Confira a internet e use **Copiar relatório** para solicitar ajuda. Não reutilize um código antigo nem desinstale o conector para tentar corrigir essa situação.

Instalações que ainda apontam para outra produção precisam de uma migração orientada pelo suporte. O código opcional da janela é usado somente em primeira ativação ou nessa migração, quando fornecido separadamente.

O beta.8 recupera o inicializador quando o proxy local permanece aberto sem seu processo supervisor. O atalho tenta restabelecer o supervisor e só abre o painel quando a conexão estiver pronta. Essa correção foi reproduzida em testes isolados; ela não identifica, por si só, a causa de uma falha em um computador específico.

## Primeira instalação

Instale somente nos computadores que leem a base local do LexRadar. Quem apenas atende ou consulta o painel usa o navegador com uma conta da equipe. Conectar outros números de WhatsApp é feito por QR Code no painel e não exige um conector para cada número.

1. Mantenha o LexRadar instalado normalmente e abra-o pelo menos uma vez.
2. Extraia todo o ZIP **Connector 1.0.0-beta.8** fornecido pelo suporte. Não execute o instalador dentro do ZIP.
3. Com internet, abra **Instalar.cmd** e informe o código de ativação novo fornecido para esse computador.
4. Após a conclusão, abra o atalho **LexRadar Bot**.

A ativação concede acesso administrativo ao painel nesse computador. Instale somente para responsáveis autorizados. As credenciais são protegidas pela conta Windows usada na ativação; use a mesma conta para abrir o bot. Um código novo é de uso único e tem validade.

## Conferir e usar o painel

Em **Leads**, atualize os dados e confira os contatos importados. Em **Modelos de mensagem**, escreva o texto, escolha o tipo e clique em **Salvar modelo**. Selecione o modelo salvo em **Preparar remessa**, informe o atendente e gere a prévia de um contato selecionado. O sistema preenche os dados disponíveis e informa os campos que faltam, sem inventá-los.

Para conferir o recebimento antes de abordar um cliente, use **Enviar teste para meu número**. Escolha a linha, o modelo e o contato que fornecerá os dados do texto; informe o atendente e seu próprio número como destinatário. Clique em **Conferir teste**, revise a mensagem e então em **Enviar uma mensagem de teste**. O contato escolhido fornece os dados do texto; o destinatário do teste continua sendo o número informado por você.

Editar modelos no painel não exige atualizar o conector. Campanhas já preparadas preservam o texto revisado; confira a mensagem e as configurações da remessa antes de ativá-la. Importar contatos não cria nem ativa remessas automaticamente. As janelas de horário e os limites configurados continuam valendo.

## Diagnóstico e remoção

- **Diagnostico.cmd** cria um relatório na Área de Trabalho para o suporte. Não envie arquivos de credenciais, tokens ou códigos de ativação em conversas.
- **Desinstalar.cmd** remove o conector e seus acessos locais; mantenha essa opção para a remoção intencional, não como etapa normal de atualização. O LexRadar e os dados dele são preservados.
- Ao trocar de computador, solicite nova ativação e revogação do acesso anterior.

O pacote inclui runtime Node.js e licença, scripts Windows e código da ponte. Não inclui credenciais, código de ativação, dados de clientes nem chave de acesso ao servidor. As verificações do pacote e os ensaios isolados não substituem a conferência da operação pela equipe.
