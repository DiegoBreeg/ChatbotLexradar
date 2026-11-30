# Correções de sessão, remessas e inicialização — 30/11/2026

## Sessão da equipe

O acesso da equipe pelo navegador usa sessão em cookie HttpOnly e SameSite=Strict, com Secure no acesso HTTPS. A sessão dura até oito horas e é recuperada ao atualizar a página com F5 no mesmo navegador. Sair ou alterar as próprias credenciais invalida a sessão. O conector local mantém sua autenticação própria; não encaminha cookies da equipe para obter privilégios administrativos.

## Modelos e revisão de remessas

A remessa registra o identificador, a versão e o texto do modelo selecionado. Editar o modelo não reescreve mensagens já preparadas ou processadas. A interface mostra o texto salvo na remessa e avisa quando ele está desatualizado; ativar ou retomar exige conferir a configuração vigente.

Um rascunho pode receber a configuração atual mediante confirmação. Para uma remessa já preparada, pause e use a revisão dos pendentes em duas etapas: gerar a conferência e confirmar a alteração. Somente mensagens que nunca tiveram tentativa podem ser revistas. Envios confirmados, falhas já processadas e resultados sem confirmação são preservados. A remessa permanece pausada após a revisão.

O painel pode incluir todas as linhas habilitadas no rodízio por padrão e mostra as participantes no resumo. Também permite escolher um subconjunto. A elegibilidade de cada linha continua respeitando conexão, pausa e limites. O cursor do rodízio é reservado antes da chamada ao provedor, inclusive quando o resultado posterior fica incerto, para que a retomada não volte indevidamente à mesma posição.

O próximo horário de envio fica persistido e é respeitado ao pausar, retomar ou reiniciar o serviço. O intervalo entre contatos continua sujeito à janela configurada; atualizar a tela não acelera a fila nem envia mensagens por si só.

## Conector Windows

O conector beta.8 recupera o inicializador quando um proxy local permanece em execução sem seu supervisor. O atalho confere o processo antes de iniciar outro e abre o painel somente quando conectado.

O atualizador revisão 4 aceita o campo de código vazio para uma instalação válida da mesma produção. Preserva o identificador, as credenciais, a porta e o intervalo de sincronização e guarda a instalação anterior em backup privado. Uma ativação existente indisponível interrompe a atualização sem tentar consumir um código novo. Primeira ativação ou migração de outra produção continua exigindo orientação e código apropriado.

## Validação e operação

Execute npm test e npm run check com Node.js 22.13 ou superior. Os testes Windows do inicializador e atualizador usam instalações sintéticas, processos simulados e limites explícitos; não alteram uma instalação real. Recebimento no aparelho, textos aprovados e comportamento em operação precisam ser conferidos em cada instalação.

Inventário de produção, contas, dados de contatos, estados atuais de filas, credenciais, códigos de ativação, backups e evidências privadas ficam fora deste repositório. As notas de 07/11 permanecem como registro da versão anterior.
