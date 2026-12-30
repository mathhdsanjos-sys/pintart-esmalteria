# Acesso do portal da cliente
- CPF e senha pessoal (mínimo 8 caracteres, com letras), primeiro acesso e recuperação via código enviado ao e-mail cadastrado.
- Dados cadastrais, inclusive nascimento, permanecem intactos. A área de aluna usa o mesmo login mais seu código de aluna.
- O gerenciador de senhas do iOS/Android usa autocomplete username/current-password; o navegador decide quando pedir biometria.
- O código é válido por 10 minutos, limitado a 5 tentativas. O hash da senha usa bcrypt cost 12 com digest protegido pelo pepper já existente.
- Sem serviços pagos novos; o envio usa Brevo existente.
- Implantar primeiro a migração de senha e a função Edge nova. Validar a interface. Somente depois aplicar a migração cutover para revogar a rota antiga de data de nascimento e de passkeys.
- Reversão de emergência: restaurar a versão anterior do Worker e reverter apenas os GRANTs de EXECUTE ao service_role para as duas funções antigas, preservando a tabela de senhas. Não apagar dados.
- Os testes de banco usam transações com rollback: executar apenas em homologação. Não utilizar CPFs fictícios em produção.

- O botão de visibilidade em cada campo de senha é local; o texto começa oculto e a confirmação pode ser exibida separadamente.

## Primeiro acesso: confiabilidade (30/12/2026)
- Erros comuns de domínio (por exemplo Gmail terminado em .com.br) são sinalizados antes de consumir tentativas. O endereço só muda se a cliente o editar.
- Primeiro acesso e recuperação compartilham o teto conservador de 150 solicitações de código em 24 horas, com proteção por destinatário e rede. O prazo restante é calculado no servidor e mostrado no formulário; pedidos legítimos de código e esperas de cota não consomem o contador individual de credenciais incorretas.
- No painel Clientes ou no perfil, **Desbloquear acesso/tentativas** exige sessão administrativa AAL2 e confirmação de identidade; a liberação individual é auditada e expira em uma hora. Não altera senha, não envia e-mail por si só, não ignora limites coletivos/de rede, não libera agendamentos e não substitui a confirmação por código.
- Um cadastro não é concluído parcialmente se o provedor de sessão não puder concluir o acesso. Não foram alterados os requisitos de anamnese.
