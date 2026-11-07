# Bot WhatsApp do LexRadar

Versão consolidada: [notas de 07/11/2026](docs/RELEASE-NOTES-2026-11-07.md). Uso: [guia do painel](docs/GUIA-PAINEL-EXPANSAO.md). Conferência: [roteiro de homologação](docs/ROTEIRO-HOMOLOGACAO-E-ENTREGA.md). Infraestrutura: [operação](docs/OPERACAO-PRODUCAO.md) e [backup e restauração](docs/BACKUP-RESTORE.md).

Fundacao do modulo complementar ao LexRadar 1.7.0. O projeto mantem o aplicativo final intacto e separa duas responsabilidades:

- **Agente local (`bridge`)**: le `lexradar-data.json` em modo somente leitura e envia ao bot apenas leads finalizados com telefone.
- **Servico do bot**: roda localmente para homologacao ou em VPS, gerencia instancias da Evolution API, campanhas, fila persistente, linha principal, contingencias e delays.

Por seguranca, leads entram como `pending_review`, o worker inicia desabilitado e nenhum disparo ocorre sem aprovacao explicita.

Em cada computador Windows, a ponte detecta a base ativa pelo marcador oficial `%APPDATA%\lexradar\data-root-location.json` criado pelo proprio LexRadar. Isso funciona tanto com a instalacao quanto com a versao portatil e preserva o EXE sem modificacoes. `LEXRADAR_STATE_PATH` fica disponivel apenas como substituicao manual para ambientes especiais.

O painel organiza Dashboard, Remessas, Atendimento, Leads e Configurações. Permite salvar modelos completos com variáveis, revisar a prévia, filtrar contatos por arquivo/lote e infração, aprovar ou bloquear destinatários e preparar remessas. A ativação congela a mensagem e o contexto usados em cada job: editar o modelo ou a origem depois não reescreve o histórico.

## Gestao de linhas

- A primeira linha cadastrada nasce como `primary`; as seguintes entram como `standby`.
- O painel permite promover, pausar, reativar, conferir conexao e ajustar limite diario por linha.
- Novas campanhas pelo painel usam rodízio: um contato por linha disponível antes da próxima volta, respeitando intervalo e limite diário de cada linha. O modo de principal com contingência permanece disponível; failover manual é o padrão desse modo.
- Um failover nunca recria jobs: a chave de idempotencia preserva uma mensagem por lead/campanha/telefone.
- Cada campanha pode limitar a execucao a dias e horarios definidos em `America/Sao_Paulo`.
- Respostas claras de descadastro, como `SAIR`, `PARE` e `NAO QUERO RECEBER`, bloqueiam o telefone e cancelam jobs ainda na fila.

## Inicio local

Requer Node.js **22.13 ou superior** e não depende de pacotes npm externos. O servidor usa o SQLite incluído no Node; `node:sqlite` pode emitir um aviso de recurso experimental nessa versão.

Na primeira abertura, uma base JSON existente é migrada preservando o arquivo original. Backups e retornos de versão devem copiar o diretório de dados completo com o servidor parado; o JSON preservado deixa de representar as alterações posteriores à migração.

```powershell
Copy-Item .env.example .env
# edite os segredos e caminhos de .env
npm test
npm start
```

Abra `http://127.0.0.1:3100`. Para sincronizar uma vez:

```powershell
npm run bridge:check
.\deploy\run-lexradar-bridge.ps1 -VpsHost '<IP_DA_VPS>' -Once
```

A instalacao simplificada no Windows usa um pacote com endereco HTTPS e um
codigo de ativacao de uso unico: veja [instrucoes do cliente](docs/CLIENT-CONNECTOR.md)
e [preparacao da VPS](docs/CONNECTOR-ACTIVATION.md). Cada instalacao recebe
credenciais proprias; os envios continuam desligados ate a homologacao.
O fluxo por tunel SSH acima permanece disponivel para operacao legada.
Para detalhes da ponte, consulte [INTEGRATION.md](docs/INTEGRATION.md).

## Fluxo seguro de homologacao

1. Configure a Evolution API e mantenha `DISPATCH_ENABLED=false`.
2. Cadastre uma instancia e leia seu QR Code.
3. Rode a ponte e confira os leads importados.
4. Aprove somente contatos com base legal/autorizacao documentada.
5. Crie uma campanha em rascunho e valide a previa das variaveis.
6. Use exclusivamente numeros de teste na homologacao.
7. Ative o worker somente depois dos testes e da definicao dos limites operacionais.

## Contrato de integracao

O arquivo `docs/INTEGRATION.md` descreve campos, elegibilidade, idempotencia e operacao. O bot nunca grava no banco do LexRadar.

Consulte tambem `docs/LEXRADAR-AUDIT.md` para o mapa do sistema final e `docs/DECISIONS.md` para as decisoes que ainda precisam de homologacao.
