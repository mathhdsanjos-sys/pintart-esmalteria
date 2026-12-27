# Pintart — revisão de notificações push (NÃO PUBLICAR SEM AUTORIZAÇÃO)

## Escopo
- Gestora: novos agendamentos online, cancelamentos/reagendamentos pela cliente, pedidos pendentes, lista de espera, horários especiais, cashback e lembretes diários de gestão/contas.
- Cliente: confirmações, alterações, cancelamentos, lembretes e manutenções existentes, vagas, avisos de pagamentos e comunicados ativos. As preferências são por aparelho.
- O aviso é genérico na tela bloqueada; nomes, CPF, valores, horários e detalhes pessoais continuam no portal autenticado. Não há cache offline de dados, nem armazenamento de tokens de sessão no service worker.
- Abertura pelo toque leva à Central de notificações do portal correto. A saída explícita desativa este aparelho; a expiração normal da sessão não desativa os avisos. Conta revogada ou dados de acesso alterados invalidam a inscrição da cliente.
- iOS/iPadOS 16.4+: instalar na tela inicial e abrir pelo ícone. Android: navegador compatível, permissão e conexão. O SO, modo foco, bateria, rede e regras de entrega podem atrasar ou bloquear a notificação.
- Eventos de agendamento e solicitações entram na fila no banco; lembretes reaproveitam a rotina de relacionamento existente (a cada dez minutos). Job de envio de até 20 notificações por execução, a cada minuto, invocado somente se existir entrega elegível. Sem mensalidade de provedor de push; observar cotas gratuitas existentes.

## Antes de liberar
1. Revisar o rascunho, rodar os testes Node (`node --test tests/pintart-web-push.test.mjs tests/pintart-addon-billing.test.cjs`) e a suíte responsiva/fluxo de finalização (`node tests/pintart-viewport-stability.cjs`, com Playwright/Chromium e WebKit). Testar em homologação, não usar agendamentos/clientes de produção para simulação.
2. Aplicar as três migrações na ordem indicada pelos nomes **após autorização**, mantendo `push_config.enabled = false`. Verificar permissões, integridade, registro de foto de exemplo e regras. Em homologação, aplicar a migração de cobrança e executar `tests/pintart-addon-billing-db.sql` em transação com rollback.
3. Gerar um par VAPID EC P-256 dedicado ao projeto. A chave privada JWK (kty, crv, x, y, d) é segredo Edge Function `PINTART_PUSH_VAPID_PRIVATE_JWK`. O contato VAPID real (mailto:e-mail do estúdio) fica em `PINTART_PUSH_VAPID_CONTACT`. A chave pública é a representação base64url (sem padding) dos 65 bytes não comprimidos `04 || x || y`. Testar primeiro com chaves de homologação; nunca salvar chave privada em GitHub ou no navegador.
4. Implantar `pintart-push-dispatch` no Supabase do projeto correto, com `verify_jwt=false`: validação via desafio curto de uso único no RPC de serviço. O ambiente fornece SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY privados.
5. No banco configurar `push_config.public_key` com a chave pública e `dispatch_url` com o endereço HTTPS exato da função neste projeto. Mantê-lo desativado até conferir o branch/versão e os testes. Quando autorizado, ativar `enabled=true` e agendar `select pintart_private.push_tick();` na extensão pg_cron com nome `pintart-web-push` e frequência `* * * * *`. A migração não agenda, não ativa, não cria segredo, não chama nenhum provedor.
6. Publicar a interface após CI OK. Em um iPhone instalado e um Android de teste, habilitar os avisos na central, enviar teste, fechar o aplicativo, checar recebimento na tela bloqueada, toque, preferências e saída. Testar agendamento, cancelamento, reagendamento e aviso de vaga em ambiente de homologação, sem criar ou cancelar horários reais. Conferir códigos 2xx, 404/410 (remover inscrição), limite/retry e ausência de duplicidade.
7. Se precisar voltar atrás, desativar `push_config.enabled` e remover apenas o job `pintart-web-push`; a central interna, o banco de agendamentos e as automações de e-mail permanecem funcionando. Não apagar histórico nem tabelas do sistema.

## Ajustes no agendamento
- Adicionais de decoração com foto publicada vinculada mostram **Ver exemplos**, com galeria vertical e legendas; fotos inativas e inspirações continuam fora dos exemplos.
- A ciência das regras é visível e obrigatória antes de finalizar quando há regras cadastradas; o aceite versionado do servidor continua válido.
- A resposta de sucesso da reserva é independente da leitura do histórico, Pix ou atualização secundária; se a consulta posterior falhar, o portal indica que a reserva já foi gravada e orienta a consultar Meus agendamentos.


## Cobrança dos adicionais
- Gestão > Serviços > Editar o serviço secundário: defina Cobrança (por unidade, por par, bloco fechado), valor, duração, quantidade máxima e a opção de dividir o limite de 10 unhas. O limite de pares é expresso em unhas (2–10, sempre par); o preço e o tempo correspondem a um par; bloco fechado é uma única realização e não conta no grupo. Reparo de cantos deve ficar independente, com o limite escolhido (até 20).
- As quantidades transmitidas ao servidor são unidades de cobrança: 4 unhas em pares = 2 unidades de cobrança. A interface mostra unhas; o registro de novas linhas especiais guarda o modo, grupo e número de unhas. O servidor recalcula preços e durações e rejeita quantidades inválidas, duplicadas, incompatíveis ou total compartilhado acima de 10.
- Cadastros existentes sem configuração explícita continuam por unidade e independentes. Nenhum valor, tipo ou limite antigo é alterado automaticamente. Quando uma configuração torna uma inspiração ou reserva antiga incompatível, preserve o registro e peça revisão em vez de reinterpretar uma quantidade ou eliminar itens.
- No cadastro do serviço, as fotos são vinculadas, legendadas, reordenadas com as setas e excluídas com tombstone histórico; até 12 por serviço/6 novas por vez, usando a compactação e o armazenamento existentes. Apenas as ativas são expostas no portal, na ordem cadastrada.
- Os testes SQL exercitam o cálculo de R$ 241 / 150 min com 4 unhas em pares, 6 reposições compartilhadas, 20 cantos e bloco fechado, excesso, alteração de modo, reparos de reserva anterior, limite ímpar, linha legada e legenda/ordem de fotos. Executar apenas no ambiente isolado em transação revertida.
