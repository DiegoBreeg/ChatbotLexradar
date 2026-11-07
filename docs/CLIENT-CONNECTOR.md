# LexRadar Bot para Windows

**Guia do conector 1.0.0-beta.6.** Esta versão acrescenta sincronização em lotes para bases grandes e leitura de AIT quando disponível na origem. O beta.5 é a versão anteriormente instalada; preparar ou disponibilizar um ZIP não atualiza nenhum computador. Use somente o pacote aprovado pelo responsável para a instalação que precisa dessas mudanças locais. O registro de publicação e homologação fica no [estado da expansão](STATUS-EXPANSAO-2026-11-04.md).

O conector funciona separado do LexRadar. Ele identifica os resultados concluidos com telefone e os disponibiliza no painel para revisao, sem alterar o executavel, as configuracoes ou os dados do LexRadar.

Instale o conector apenas nos computadores que leem a base local do LexRadar. Quem somente consulta o painel ou atende conversas acessa pelo navegador e pelas credenciais da equipe. Conectar outros chips de WhatsApp é feito por QR Code na VPS; não exige um conector para cada número.

A ativação concede acesso administrativo ao painel nesse computador. Instale e ative somente para os responsáveis de confiança autorizados a administrar o ambiente. Atendentes com acesso limitado usam contas individuais no navegador.

## Instalar

Pacote desta versão: [LexRadar Bot Connector 1.0.0-beta.6](https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.6.zip). Antes de instalar, confira a versão aprovada e o SHA256 informado pelo responsável. O [beta.5 anterior](https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.5.zip) permanece como referência histórica, sem receber automaticamente as mudanças do beta.6.

1. Mantenha o LexRadar instalado normalmente e abra-o pelo menos uma vez.
2. Baixe o ZIP fornecido pelo suporte. Clique com o botao direito e escolha **Extrair tudo**. Nao execute os arquivos diretamente de dentro do ZIP.
3. Com o computador conectado a internet, abra **Instalar.cmd** na pasta extraida. O Windows pode mostrar apenas **Instalar** quando oculta as extensoes.
4. Informe o codigo de ativacao fornecido pelo responsável administrativo e aguarde a conclusao.
5. Abra o atalho **LexRadar Bot** para acessar o painel.

O pacote preparado para ativacao ja contem o endereco do servidor. O codigo vale para uma instalacao e expira; nao o compartilhe. O painel abre no navegador sem pedir que voce copie senhas ou tokens. As credenciais ficam protegidas na conta Windows utilizada na instalacao. Use essa mesma conta para abrir o bot.

Atualizacoes na mesma conta preservam a ativacao existente. A beta.5 sincroniza placa, data e hora da infracao, data da publicacao, tipo do processo e prazo, quando presentes no LexRadar. A beta.6 preserva esses campos e acrescenta AIT e envio em lotes. Nenhuma versão inventa dados ausentes. Nao e necessario atualizar o LexRadar para instalar o conector.

Os modelos completos, suas variaveis, filtros e regras de campanhas ficam na VPS. Editar esses textos no painel nao exige reinstalar o conector. Mudancas futuras no formato dos dados locais ou no funcionamento do Windows ainda podem exigir uma atualizacao do conector.

O beta.5 não recebe a nova sincronização em lotes ou a extração de AIT apenas porque a VPS foi atualizada. O beta.6 precisa ser instalado nos computadores que necessitam dessas mudanças locais. Atualizar somente o painel ou salvar modelos continua sem exigir reinstalação. Atualização automática do conector não está implementada.

Se a ativacao falhar ou o codigo expirar, solicite um novo codigo ao responsável administrativo antes de repetir a instalacao. Nao e necessario alterar o LexRadar. A emissão e a revogação são feitas por CLI administrativa na VPS; não existe uma tela de autoatendimento para códigos de ativação.

## Conferir o funcionamento

No painel, confira os leads identificados, as informacoes e a previa da mensagem. A instalacao nao habilita envios automaticamente. A homologacao inclui revisao dos contatos, campanha em rascunho e teste acompanhado pelo suporte antes de habilitar os envios.

## Suporte e remocao

- **Diagnostico.cmd** cria na Area de Trabalho um relatorio operacional para o suporte, sem tokens, chaves, CPF, placa ou telefone de leads.
- **Desinstalar.cmd** remove o conector, os atalhos e a tarefa de inicializacao. O LexRadar e os dados dele permanecem intactos.
- Ao trocar de computador, solicite ao responsável administrativo uma nova ativacao e a revogacao do acesso antigo. A remocao local nao apaga os leads ja importados no servidor.

## Orientacoes para o operador

O ZIP inclui runtime Node.js, instalador, inicializador, diagnostico, desinstalador e a origem HTTPS publica. Nao inclui credenciais, codigo de ativacao, chave SSH ou acesso administrativo ao servidor.

## Modelos no painel

Em **Modelos de mensagem**, escolha Quente, Morno, Frio ou Processo, ou clique em **Adicionar modelo**. Escreva o texto completo, use os botoes de variaveis e clique em **Salvar modelo**. Os textos iniciais sao exemplos neutros: substitua pelo conteudo aprovado pela equipe.

Na campanha, selecione o modelo salvo e informe o atendente. Selecione exatamente um contato e gere a previa. O painel preenche o texto automaticamente; se faltar um dado utilizado no modelo, informa qual campo falta. O nome do modelo nao classifica automaticamente os contatos.

No painel publicado em novembro, a revisão em **Leads** carrega até 50 contatos por página e combina arquivo/lote com código de infração. **Selecionar página atual** marca apenas essa página; **Selecionar todos do filtro** inclui as outras páginas sem baixar todos os dados dos contatos. Alterar o filtro limpa a seleção. Para a prévia, selecione exatamente um contato carregado na página atual.

Editar ou excluir um modelo nao altera campanhas existentes nem mensagens na fila ou ja enviadas. Para usar o texto revisado, confira a nova previa e crie uma nova campanha. A fila so aceita os contatos selecionados e aprovados; nenhuma ativacao habilita o worker de envio por si so.

Para preparar a VPS, emitir codigos e revogar instalacoes, consulte [CONNECTOR-ACTIVATION.md](CONNECTOR-ACTIVATION.md). O acesso anterior por tunel SSH continua disponivel para instalacoes legadas; seu provisionamento esta em [CLIENT-TUNNEL-ACCESS.md](CLIENT-TUNNEL-ACCESS.md).

O [guia das cinco áreas do painel](GUIA-PAINEL-EXPANSAO.md) descreve modelos, revisão, remessas, atendimento e permissões da versão publicada. A homologação continua acompanhada no [estado da expansão](STATUS-EXPANSAO-2026-11-04.md). Campanhas e atendimento permanecem com os envios desligados.

Para preparar o beta.6 com ativação, use um runtime oficial Node.js 20 ou superior extraido, contendo node.exe e LICENSE. Este comando gera o pacote local; não instala nos clientes nem publica o download:

    .\deploy\windows\Build-ClientPackage.ps1 -Version '1.0.0-beta.6' -NodeRuntimeDir 'CAMINHO_DO_RUNTIME_NODE' -ActivationUrl 'https://srv2131161.hstgr.cloud'
