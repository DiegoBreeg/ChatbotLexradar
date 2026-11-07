# Instalacao com codigo de ativacao

**Estado em 04/11/2026:** a ativação por código já existe no ambiente. O beta.5 foi o pacote anteriormente distribuído; o beta.6 tem download publicado e verificado, mas ainda não foi instalado nos computadores do cliente. O painel da expansão está publicado na VPS atual para conferência, com envios desligados e homologação real pendente. Consulte o [estado da implementação](STATUS-EXPANSAO-2026-11-04.md).

O operador prepara a VPS e distribui um pacote associado ao seu dominio HTTPS.
O cliente executa `Instalar.cmd`, informa um codigo de uso unico e abre o
atalho LexRadar Bot. O cliente nao precisa de conta SSH, chave, arquivo
known_hosts ou tokens compartilhados. O reconhecimento dos resultados locais
do LexRadar continua sendo feito no computador do cliente em modo de leitura.

Cada instalacao recebe credenciais exclusivas para importacao e painel.
**A credencial do painel emitida pela ativação possui acesso administrativo.**
Ative o conector somente em computadores de responsáveis autorizados a administrar
este ambiente. Atendentes com acesso limitado usam contas individuais pelo
navegador; uma ativação não equivale a uma conta de atendente.
Todas operam no mesmo ambiente do bot: isso nao cria isolamento entre empresas
ou bases de leads. Distribua codigos somente aos operadores autorizados desse
ambiente. A revogacao de uma instalacao bloqueia ambas as credenciais.

O conector só é necessário em computadores que leem resultados locais do LexRadar. Atendentes usam o painel HTTPS com suas contas, sem instalar o conector. Novos números de WhatsApp são conectados por QR Code na VPS. Modelos e telas são atualizados no servidor; alterações na extração ou sincronização local podem exigir uma versão nova do conector.

Emissão, listagem e revogação de ativações continuam disponíveis pela CLI administrativa descrita abaixo. Não há uma tela no painel para autoatendimento de ativações. Na entrega, o responsável pela VPS deve receber o acesso e o procedimento; não é necessário editar o código do projeto para emitir um código.

## Responsável e acesso após a entrega

O responsável indicado pelo cliente recebe acesso próprio à VPS pelo provedor,
conforme as condições de entrega acordadas. A chave privada usada no desenvolvimento
não é uma credencial de entrega. Registrar quem administra a VPS e quem administra
o painel no [roteiro de homologação e entrega](ROTEIRO-HOMOLOGACAO-E-ENTREGA.md).

Para cadastrar a equipe, o administrador abre **LexRadar Bot** em um computador
com conector já ativado e acessa **Configurações → Usuários da equipe**. Cadastra
um usuário individual para cada pessoa e escolhe Atendente ou Gestor. O perfil
Gestor não cadastra usuários. Os demais computadores acessam o endereço HTTPS e
entram com essas contas, sem instalar conector.

Não copie o token administrativo para computadores de atendentes. O token global
da VPS não é aceito no acesso HTTPS público; a instalação ativada usa sua própria
credencial administrativa. Revogar essa instalação também revoga esse acesso.

## Preparar a VPS

Esta seção é referência de provisionamento inicial. Não repita a subida de toda a stack para editar modelos ou atualizar apenas o painel. A publicação da expansão deve seguir o procedimento revisado em [OPERACAO-PRODUCAO.md](OPERACAO-PRODUCAO.md).

1. Para esta homologacao, use `srv2131161.hstgr.cloud`. Confirme que o registro A aponta para a VPS autorizada antes de publicar.
   Configure AAAA somente quando o IPv6 estiver funcional.
2. Acrescente os valores de [https.env.example](../deploy/https.env.example) ao
   arquivo privado `deploy/.env` na VPS. Preserve os segredos ja existentes.
3. Verifique que as portas TCP 80 e 443 estao disponiveis e liberadas no firewall
   do provedor e da VPS. PostgreSQL, Redis, Evolution e a porta 3100 continuam
   sem exposicao publica. Se usa UFW, libere `80/tcp` e `443/tcp`.
4. Execute os testes do codigo e valide o overlay antes de subir a stack:

```bash
cd /opt/lexradar-bot/app
npm test
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml config --quiet
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml run --rm --no-deps gateway caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml up -d --build
```

Caddy emite e renova o certificado automaticamente. Persistir o volume
`gateway_data` evita perder certificados e registros ACME. Nao use `down -v`.
Nao acrescente proxy ou CDN intermediario sem revisar a identificacao do IP
usada pelo limite de tentativas de ativacao.

## Conferir a publicacao

```bash
curl --fail https://srv2131161.hstgr.cloud/health
curl -s -o /dev/null -w '%{http_code}\n' https://srv2131161.hstgr.cloud/api/status
curl -s -o /dev/null -w '%{http_code}\n' -X POST https://srv2131161.hstgr.cloud/webhooks/evolution
```

Espere respectivamente sucesso, `401` e `404`. Confirme tambem que as portas
3100 e 8080 nao sao acessiveis pela internet. O gateway substitui os cabecalhos
de entrada que identificam acesso publico e IP do cliente; tokens globais do
operador sao recusados nesse acesso. O webhook continua acessivel apenas pela
rede Docker privada. Emissao e revogacao de codigos sao tarefas administrativas
locais na VPS, sem rota publica.

## Homologar uma instalacao

No terminal administrativo da VPS, emita um codigo com validade de uma hora:

```bash
cd /opt/lexradar-bot/app
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml exec -it bot node src/activation/cli.js issue --label 'NOME_DO_COMPUTADOR' --expires-minutes 60
```

A emissao exige terminal interativo e mostra o codigo uma unica vez. Nao redirecione
a saida para logs. O padrao e 60 minutos; o limite maximo e 1440 minutos.
Liste instalacoes e revogue o UUID correspondente usando o mesmo volume do bot:

```bash
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml exec bot node src/activation/cli.js list
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml exec bot node src/activation/cli.js revoke --installation-id UUID_DA_INSTALACAO
```

Gere o codigo somente quando o cliente estiver pronto para instalar. Informe-o
por canal autenticado: quem o receber primeiro pode ativar uma instalacao.
Nao envie tokens ou chaves administrativas e nao insira o codigo no ZIP ou em
uma URL. Codigos expirados ou ja utilizados exigem nova emissao. Nunca entregue
um pacote contendo o arquivo de configuracao de outra instalacao.

Mantenha `DISPATCH_ENABLED=false` e `ATTENDANCE_ENABLED=false`. Confira o reconhecimento do LexRadar, a
importacao dos resultados, as informacoes do painel e uma campanha em rascunho.
Habilite o envio somente depois da aprovacao da homologacao.

Se houver perda de resposta durante a ativacao, o codigo pode ter sido consumido.
Liste as instalacoes, revogue o registro criado e emita outro codigo antes de
repetir a instalacao. Nao distribua o mesmo codigo a outro computador. Em caso de
perda ou troca do computador, revogue as credenciais antigas antes de ativar o
novo equipamento. Revogacao nao remove leads ou campanhas ja existentes.

O registro fica em `BOT_DATA_DIR/connector-activation/credentials.json`, contendo
hashes das credenciais. Inclua esse diretorio no backup protegido do volume
`bot_data`. Um arquivo `.lock` remanescente apos interrupcao bloqueia alteracoes
por seguranca: antes de remove-lo manualmente, pare todos os processos do bot e
da CLI e confirme que nao existe operacao em curso.

## Empacotar e migrar o endereco

O beta.6 foi publicado como download após conferir conteúdo, origem, runtime, ausência de credenciais e SHA256 do arquivo baixado. Nenhuma instalação foi atualizada por essa publicação. O procedimento `deploy/publish-connector-download.sh` registra esta publicação específica: exige os hashes aprovados, preserva versões anteriores, valida a única rota adicional e mantém backup/retorno da configuração e do manifesto. Não é um atualizador automático nem um publicador genérico de versões futuras.

Para outra versão, aprovar o pacote, validar o conteudo do ZIP e conferir que nao ha segredos ou dados de clientes. Publicar somente a versão aprovada e seu `SHA256SUMS` em `deploy/downloads` na VPS. Confira também a lista de nomes permitidos no gateway. Use arquivos regulares, sem links simbolicos.
Esse diretorio e montado somente para leitura; o gateway permite exclusivamente
GET/HEAD dos nomes de ZIP explicitamente permitidos e do checksum e nao lista o diretorio. Verifique o SHA-256 do
download completo antes de compartilhar o link:

[instalador disponível para a próxima homologação, beta.6](https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.6.zip),
[último instalador anteriormente distribuído, beta.5](https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.5.zip)
e [SHA256SUMS](https://srv2131161.hstgr.cloud/downloads/SHA256SUMS).

O pacote desta homologacao deve conter somente a origem publica
`https://srv2131161.hstgr.cloud` no bootstrap. Exemplo de preparacao:

```powershell
.\deploy\windows\Build-ClientPackage.ps1 -Version '1.0.0-beta.6' -NodeRuntimeDir 'CAMINHO_DO_RUNTIME_NODE' -ActivationUrl 'https://srv2131161.hstgr.cloud'
```

O comando prepara um arquivo local; não publica a versão nem atualiza as instalações. O beta.6 acrescenta sincronização em lotes para bases grandes e AIT quando presente na origem. O beta.5 instalado continua com seu código anterior até receber uma atualização local aprovada. Atualização automática do conector não está implementada.

O hostname da Hostinger e temporario e associado ao provedor. Para trocar de
VPS ou provedor sem alterar o endereco dos clientes, use futuramente um dominio
proprio cujo DNS voce controla. A primeira troca desse hostname temporario
para um dominio proprio exige atualizar a origem configurada nos conectores;
nao basta modificar `BOT_PUBLIC_DOMAIN` no servidor.

Ao migrar a VPS, suspenda os envios e pare o bot antes de tirar o backup
consistente. Transfira por canal administrativo seguro o volume `bot_data`
inteiro, incluindo `connector-activation`, os volumes de PostgreSQL, Redis e
Evolution e os segredos de `deploy/.env`. Nao envie esse backup ao cliente.
Preserve as permissoes restritas e nao mantenha dois servidores processando a
mesma fila. Nao exclua o registro de ativacao: ele conserva as credenciais e as
revogacoes existentes.

Na nova VPS, restaure os dados, configure o dominio e valide TLS, importacao e
painel com o worker desligado. Se mudar apenas o IP de um dominio proprio,
atualize DNS e mantenha a mesma origem HTTPS nos conectores. Se mudar o hostname,
atualize tambem a origem nos conectores por instalacao assistida/novo pacote;
se a atualizacao substituir as credenciais locais, revogue as antigas e emita
novos codigos. So reative os envios apos confirmar a migracao e a aprovacao.

## Voltar ao acesso por SSH

```bash
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml -f deploy/compose.https.yaml stop gateway
docker compose --env-file deploy/.env -f deploy/compose.vps.yaml up -d --build bot
```

Retire as liberacoes HTTP/HTTPS do firewall se nao forem usadas por outro
servico. O fluxo anterior com tunel SSH e tokens do operador permanece
disponivel; parar o gateway nao apaga dados nem revoga credenciais.

Referencias: [HTTPS automatico do Caddy](https://caddyserver.com/docs/automatic-https),
[imagem oficial fixada em 2.11.7-alpine](https://hub.docker.com/_/caddy),
[proxy e substituicao de cabecalhos](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy)
e [rotas exclusivas](https://caddyserver.com/docs/caddyfile/directives/handle).
