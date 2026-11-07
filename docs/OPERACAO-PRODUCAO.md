# Operação de produção

Este guia contém procedimentos reproduzíveis. Credenciais, inventário da instalação, contatos, sessões, códigos de ativação, backups e registros internos de atendimento ficam fora do repositório público.

## Configuração e publicação

Use Node.js 22.13 ou superior. O estado do servidor usa SQLite; preserve o diretório de dados completo. O conector lê a base local do LexRadar sem modificá-la. O painel e a Evolution são serviços separados.

Guarde a configuração real em deploy/.env, com acesso restrito. Os exemplos do repositório mantêm DISPATCH_ENABLED=false, ATTENDANCE_ENABLED=false e PANEL_RETENTION_ENABLED=false. Habilitar uma função é uma decisão de cada instalação. Resposta automática é uma configuração separada e não deve ser ativada por consequência de liberar respostas manuais.

Antes de publicar, registre os modos vigentes, revise filas e envios em andamento, salve uma cópia consistente e desligue os três modos exigidos pelo publicador. Use deploy/publish-expansion.sh com o SHA256 do pacote conferido. O modo preserve-live-data exige que a implementação do armazenamento permaneça igual e evita perder dados novos em um retorno de código. O procedimento salva dados e fontes anteriores e recria somente o bot; mantenha sessões e volumes da Evolution.

Após publicar, confira a saúde HTTPS, o login, as conexões, o número de contatos e os modos desejados. Restaure somente os modos previamente autorizados. Não execute o instalador de ambiente novo sobre uma instalação existente.

## Envios e modelos

Importar ou aprovar contatos, salvar modelos e criar um rascunho não inicia uma remessa. A ativação prepara a fila; seu processamento respeita autorização, conexão, pausas, limites, intervalos e janela de envio. Uma remessa restrita aos dias úteis aguarda o próximo período permitido.

Para validar o texto sem abordar o contato da base, use Remessas → Enviar teste para meu número. Escolha linha, modelo, contato que fornecerá os dados e atendente; informe seu próprio número, confira o texto e confirme o envio único. Variáveis ausentes impedem o envio. Um resultado sem confirmação não deve ser repetido automaticamente.

## Histórico de atendimento

A limpeza requer PANEL_RETENTION_ENABLED=true, simulação de período e linha, a frase APAGAR HISTÓRICO DO PAINEL e confirmação explícita. Remove somente mensagens do painel; não apaga mensagens do WhatsApp, remessas, bloqueios ou indicadores preservados por recibos.

Uma conversa totalmente limpa sai da lista e perde a seleção aberta. Limpeza parcial conserva o conteúdo fora do período. Uma mensagem nova permite retomar o atendimento sem restaurar conteúdo apagado. A revisão do histórico impede que páginas antigas em memória reapareçam após a limpeza.

## Backups e acesso

Consulte [backup e restauração](BACKUP-RESTORE.md), [ativação do conector](CONNECTOR-ACTIVATION.md), [operação da VPS](VPS-RUNBOOK.md) e [guia do painel](GUIA-PAINEL-EXPANSAO.md). Teste restaurações em cópia isolada. Contas individuais mantêm seus perfis; trocar usuário ou senha requer a senha atual e encerra as sessões daquela conta.
