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
