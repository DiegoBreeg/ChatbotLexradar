# Backup e restauração da VPS

Na versão de novembro, o estado atual fica em `bot-state.sqlite`, acompanhado dos arquivos WAL/SHM quando presentes. O JSON legado é preservado como histórico da migração. Faça cópia consistente de todo o diretório com o bot parado; não restaure somente o JSON sobre uma instalação SQLite. O verificador e o ensaio funcional reconhecem ambos os formatos e trabalham em cópia isolada. Consulte [Estado de implementação](STATUS-EXPANSAO-2026-11-04.md).

Em 13/10/2026 foram executados na VPS um backup completo e o ensaio isolado de restauração PostgreSQL, com validação de integridade e JSON aprovadas. O timer automático também foi configurado. Isso não equivale a uma restauração da instalação de produção, que continua sendo um procedimento manual com validação prévia.

## Backup consistente

Execute `bash deploy/backup-vps.sh` dentro da instalação. O script interrompe brevemente somente bot e Evolution, copia todo `/app/data` (incluindo ativações, modelos, campanhas e histórico), sessões da Evolution e configurações privadas e gera um dump PostgreSQL. Reinicia os serviços originais, sem alterar `DISPATCH_ENABLED`. Arquivos ficam acessíveis somente ao proprietário; incluem segredos e dados pessoais, portanto devem ser copiados para armazenamento externo protegido.

O ajuste operacional de 04/11/2026 lê o stream TAR de `docker cp -a ... -` e o extrai como root com `tar --same-owner --same-permissions`, preservando UID, GID e permissões dos arquivos do bot e das sessões. A cópia direta para uma pasta do host produziu arquivos pertencentes a root mesmo com `-a` no Docker desta VPS; por isso não é usada. O script exige execução como root e registra também os metadados das raízes em `bot-data-root.json` e `evolution-instances-root.json`, incluídos nos checksums. O diretório externo do backup pertence ao administrador e tem modo `0700`; as permissões internas dos dados são preservadas, sem remover acessos de grupo necessários à aplicação. Esse ajuste do script é posterior ao pacote da publicação e deve ficar registrado como atualização operacional.

O publicador `deploy/publish-expansion.sh` usa o mesmo stream TAR preservador no snapshot anterior à publicação. O snapshot da publicação inicial de 04/11 foi criado antes dessa correção e exige conferência de proprietários antes de rollback. O helper operacional `artifacts/repair-release-snapshot-ownership.mjs` valida todos os arquivos antigos contra a origem viva montada somente para leitura: cada arquivo precisa continuar presente e ter bytes idênticos. O modo padrão apenas valida o plano; `--apply` reaplica somente UID, GID e permissões no snapshot, usando `data-root.json` para sua raiz. Qualquer ausência ou divergência interrompe a execução antes da primeira alteração. Ele não substitui conteúdo nem modifica a origem viva. O ensaio sintético correspondente reproduz a cópia real do Docker e confere restauração do JSON e das credenciais privadas como UID 1000. Não reparar automaticamente snapshots divergentes nem presumir proprietários com base apenas no nome do arquivo.

Depois do reparo, `artifacts/run-release-snapshot-restore-check.sh /caminho/do/snapshot imagem` confere os dois manifestos de checksum e restaura o snapshot JSON em pasta temporária. Um segundo container sem rede, como UID/GID 1000, precisa ler o JSON e todos os arquivos restaurados e escrever um arquivo descartável nessa pasta. O snapshot é montado somente para leitura e nenhum volume da aplicação é usado. O resultado informa apenas contagens e aprovação. Esse ensaio verifica leitura e permissões, sem substituir a validação funcional da versão anterior do aplicativo.

O Redis é cache e não é incluído. A recuperação deve reconstruir esse cache; não promete recuperação de mensagens em trânsito. Antes de manutenção com envios ativos, pause campanhas, aguarde operações em andamento e registre pendências.

Agendamento configurado por timer: diariamente às 06h UTC, equivalentes a 03h de Brasília, com variação de até cinco minutos. `deploy/backup-nightly.sh` realiza backup e ensaio antes de atualizar `/opt/lexradar-bot/backups/verified-latest.txt`. A retenção automática é de aproximadamente 14 dias: remove somente diretórios completos `backup-*` com mais de 14 dias dentro de `/opt/lexradar-bot/backups/automatic`, preservando o backup recém-validado. O expurgo não abrange cópias manuais nem releases. O caminho real da raiz e de cada candidato é conferido antes da remoção, e links simbólicos não são tratados como backups removíveis.

O horário causa interrupção breve do bot e da Evolution. A cópia externa protegida ainda precisa ser definida e validada; backups no mesmo disco não cobrem perda da VPS.

## Ensaio sem alterar produção

`bash deploy/verify-backup-vps.sh /caminho/absoluto/do/backup`

Confere SHA256, integridade e referências do SQLite (ou estrutura JSON nas versões antigas) e restaura o dump em PostgreSQL temporário sem rede. A inspeção SQLite trabalha em cópia descartável para não escrever no backup. Remove apenas esse container temporário ao terminar. Necessita imagens `node:22-alpine` e `postgres:15-alpine`. Não imprime conteúdo dos dados ou segredos. A verificação de estrutura não valida a compatibilidade funcional de todas as versões: em homologação isolada também executar os testes do aplicativo com a versão correspondente.

## Recuperação real (procedimento operacional)

Em 13/10/2026 também foi executado o aplicativo sobre uma cópia do backup em container sem rede: carregamento dos contatos, modelos, campanhas, jobs, conversas, usuários e registro de ativações verificado. Nenhum dado de produção foi substituído e nenhum envio foi realizado.

1. Escolher backup completo, conferir integridade e realizar o ensaio isolado.
2. Preservar cópia do estado atual antes de substituir qualquer dado. Registrar imagem/revisão e configuração da instalação.
3. Em instalação isolada, usar a revisão/imagem correspondente, restaurar dados do bot, sessões e banco; reconstruir Redis vazio. Reaplicar UID, GID e modo das raízes conforme os dois arquivos de metadados e preservar os descendentes; não confiar apenas na cópia direta do Docker. O helper `deploy/restore-bot-volume.mjs` aceita os metadados do bot em `/snapshot-root.json` e restaura também os descendentes por `chown`/`chmod`. Para sessões da Evolution, aplicar o mesmo cuidado com os proprietários registrados, sem presumir que tenham o mesmo UID do bot. Não iniciar o processo como UID 1000 sobre arquivos restaurados como root com modo `0600`. Cópias antigas sem metadados exigem conferir proprietários e permissões na imagem de origem antes de recuperar. Manter disparo desabilitado, retenção desabilitada, webhook isolado e impedir envios manuais durante a validação.
4. Conferir modelos, contatos, campanhas, histórico, ativações e acesso protegido. Mensagens com estado `sending` exigem reconciliação com o provedor: nunca reenviar automaticamente sem determinar se já foram entregues.
5. Somente após validação substituir a instalação de produção em janela combinada, preservando domínio e segredos de ativação. Verificar HTTPS, serviços e linha conectada. Reativar campanhas somente após revisar pendências.

Uma restauração efetiva de produção é uma operação que substitui dados; não foi executada por estes scripts. O ensaio isolado é a etapa prévia segura. A imagem registrada precisa continuar disponível no registro/host ou ser reconstruída da revisão arquivada; este backup não exporta a imagem Docker nem contém todo o código-fonte.
