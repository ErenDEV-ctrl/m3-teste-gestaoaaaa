# Plano de backup e recuperação — M3 Gestão

## 1. Código do site
- Fonte principal: branch `main` deste repositório privado.
- Ponto de restauração inicial: branch `backup/pre-ajustes-2026-09-24`.
- A Vercel deve publicar a branch `main`.
- Em caso de problema após uma atualização, restaure um commit anterior no GitHub ou use um deployment anterior na Vercel.

## 2. Dados do sistema
Os dados operacionais ficam no Supabase e não devem ser armazenados neste repositório.

Para backup do banco:
- use os recursos de backup/restauração do próprio Supabase quando disponíveis no plano;
- ou gere um dump lógico com a CLI oficial/SGBD em ambiente seguro;
- guarde o arquivo fora deste repositório.

Nunca versionar:
- senhas;
- chaves secretas;
- service_role / secret key;
- dumps de banco;
- arquivos .env reais.

## 3. Recuperação rápida do site
1. Confirme que o repositório contém `index.html`.
2. Importe/conecte este repositório a um projeto Vercel.
3. Defina `main` como branch de produção.
4. Faça o deploy.
5. Confirme o domínio de produção.
6. Revise no Supabase Auth a Site URL/Redirect URL se o domínio mudar.

## 4. Rotina recomendada
- Antes de mudanças relevantes: criar uma branch/tag de segurança.
- Após mudanças: validar login, permissões, movimentações e Realtime.
- Periodicamente: conferir se o backup do Supabase está disponível e restaurável.
