# Pintart — acesso rápido por chave de acesso (rascunho)
**Não publicar, executar migração de produção, habilitar a função ou mesclar até autorização de Matheus.**

## Uso previsto
A cliente entra normalmente com CPF e nascimento. Em Meu perfil > Acesso rápido, toca em Ativar Face ID / Touch ID (Apple) ou Biometria do aparelho. Um código separado é enviado ao e-mail verificado; após confirmar, a cliente toca no botão de confirmação nativa do dispositivo. Em acessos seguintes, o botão de entrada rápida utiliza a credencial WebAuthn. O sistema operacional pode oferecer biometria, PIN ou código de desbloqueio; não é possível exigir especificamente reconhecimento facial em todos os dispositivos. O login original permanece disponível.
A cliente pode revogar todas as suas chaves pelo Meu perfil. A credencial também deixa de funcionar quando muda o vínculo de identidade, o CPF, o e-mail, o telefone, a data de nascimento ou a confirmação do primeiro acesso. A chave pública e a assinatura são verificadas no servidor; não se armazena biometria nem CPF/data no aparelho para preenchimento.

## Validação e liberação (após autorização)
1. Validar os testes de interface e os testes de banco, sem dados reais. O SQL em tests/pintart-passkeys-db.sql pressupõe ambiente vazio e deve ser executado em transação com rollback.
2. A função Edge usa a biblioteca SimpleWebAuthn 13.3.3, com origem, RP ID, desafio e verificação do usuário obrigatórios. Executar os testes de assinatura WebAuthn em autenticador virtual e um teste em iPhone/Android reais, inclusive como PWA. Os testes locais do handler usam verificador simulado e não substituem esses testes.
3. Em homologação, preparar uma origem HTTPS exclusiva e a variável secreta PINTART_PASSKEY_ORIGIN com essa origem exata, sem caminho ou barra final. Não usar origem de produção nesse ambiente. A função depende dos segredos existentes da Brevo e Supabase. Configurar a função para aceitar a chave pública do projeto (gateway verify_jwt=false), mantendo a validação própria de sessão e desafios. Nunca expor a RPC de emissão de sessão para anon/authenticated.
4. Após o OK e testes, aplicar a migração aditiva de produção, configurar origin com o domínio oficial do Worker, implantar a Edge function, verificar permissões e só então implantar os arquivos estáticos. Não modificar o fluxo atual de CPF+nascimento. Se houver falha, manter ou restaurar o frontend anterior e desativar a função; as tabelas são aditivas.
5. Não copiar dados de clientes de produção para homologação. Não enviar códigos de testes a clientes reais.
