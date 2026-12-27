# Pintart — revisão de notificações push (NÃO PUBLICAR SEM AUTORIZAÇÃO)

## Escopo
- Gestora: novos agendamentos online, cancelamentos/reagendamentos pela cliente, pedidos pendentes, lista de espera, horários especiais, cashback e lembretes diários de gestão/contas.
- Cliente: confirmações, alterações, cancelamentos, lembretes e manutenções existentes, vagas, avisos de pagamentos e comunicados ativos. As preferências são por aparelho.
- O aviso é genérico na tela bloqueada; nomes, CPF, valores, horários e detalhes pessoais continuam no portal autenticado. Não há cache offline de dados, nem armazenamento de tokens de sessão no service worker.
- Abertura pelo toque leva à Central de notificações do portal correto. A saída explícita desativa este aparelho; a expiração normal da sessão não desativa os avisos. Conta revogada ou dados de acesso alterados invalidam a inscrição da cliente.
- iOS/iPadOS 16.4+: instalar na tela inicial e abrir pelo ícone. Android: navegador compatível, permissão e conexão. O SO, modo foco, bateria, rede e regras de entrega podem atrasar ou bloquear a notificação.
- Eventos de agendamento e solicitações entram na fila no banco; lembretes reaproveitam a rotina de relacionamento existente (a cada dez minutos). Job de envio de até 20 notificações por execução, a cada minuto, invocado somente se existir entrega elegível. Sem mensalidade de provedor de push; observar cotas gratuitas existentes.

## Antes de liberar
1. Revisar o rascunho, rodar os testes Node (`node --test tests/pintart-web-push.test.mjs`) e a suíte responsiva/fluxo de finalização (`node tests/pintart-viewport-stability.cjs`, com Playwright/Chromium e WebKit). Testar em homologação, não usar agendamentos/clientes de produção para simulação.
2. Aplicar as duas migrações **após autorização**, mantendo `push_config.enabled = false`. Verificar permissões, integridade, registro de foto de exemplo e regras.
3. Gerar um par VAPID EC P-256 dedicado ao projeto. A chave privada JWK (kty, crv, x, y, d) é segredo Edge Function `PINTART_PUSH_VAPID_PRIVATE_JWK`. O contato VAPID real (mailto:e-mail do estúdio) fica em `PINTART_PUSH_VAPID_CONTACT`. A chave pública é a representação base64url (sem padding) dos 65 bytes não comprimidos `04 || x || y`. Testar primeiro com chaves de homologação; nunca salvar chave privada em GitHub ou no navegador.
4. Implantar `pintart-push-dispatch` no Supabase do projeto correto, com `verify_jwt=false`: validação via desafio curto de uso único no RPC de serviço. O ambiente fornece SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY privados.
5. No banco configurar `push_config.public_key` com a chave pública e `dispatch_url` com o endereço HTTPS exato da função neste projeto. Mantê-lo desativado até conferir o branch/versão e os testes. Quando autorizado, ativar `enabled=true` e agendar `select pintart_private.push_tick();` na extensão pg_cron com nome `pintart-web-push` e frequência `* * * * *`. A migração não agenda, não ativa, não cria segredo, não chama nenhum provedor.
6. Publicar a interface após CI OK. Em um iPhone instalado e um Android de teste, habilitar os avisos na central, enviar teste, fechar o aplicativo, checar recebimento na tela bloqueada, toque, preferências e saída. Testar agendamento, cancelamento, reagendamento e aviso de vaga em ambiente de homologação, sem criar ou cancelar horários reais. Conferir códigos 2xx, 404/410 (remover inscrição), limite/retry e ausência de duplicidade.
7. Se precisar voltar atrás, desativar `push_config.enabled` e remover apenas o job `pintart-web-push`; a central interna, o banco de agendamentos e as automações de e-mail permanecem funcionando. Não apagar histórico nem tabelas do sistema.

## Ajustes no agendamento
- Adicionais de decoração com foto publicada vinculada mostram apenas **Ver exemplo**; fotos inativas e inspirações continuam fora dos exemplos.
- A ciência das regras é visível e obrigatória antes de finalizar quando há regras cadastradas; o aceite versionado do servidor continua válido.
- A resposta de sucesso da reserva é independente da leitura do histórico, Pix ou atualização secundária; se a consulta posterior falhar, o portal indica que a reserva já foi gravada e orienta a consultar Meus agendamentos.
