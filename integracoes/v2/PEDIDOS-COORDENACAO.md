# Pedidos de materiais dos coordenadores

O novo setor **Coordenador** acessa a aba **Pedidos de materiais**. O administrador vincula cada coordenador e cada gestor aos respectivos projetos nessa aba. Gestores continuam no setor **Operacional**, com permissão Operador.

1. O coordenador seleciona o projeto, os materiais e quantidades e informa uma justificativa.
2. O gestor do projeto vê o pedido e pode aprovar ou devolver com motivo de pelo menos 10 caracteres.
3. O coordenador pode corrigir um pedido devolvido e reenviá-lo.
4. Somente a aprovação cria uma requisição pendente no estoque; dali em diante, vale o fluxo existente.
5. O histórico identifica o coordenador original, as análises, os reenvios e o gestor aprovador.

Pedidos novos não movimentam estoque nem geram compra antes da aprovação. O gestor não altera os materiais solicitados durante a análise. Quantidades acima do saldo contratual ficam sinalizadas. Materiais avulsos também podem ser incluídos.

## Implantação

Esta alteração está preparada para revisão. Não foi aplicada ao banco nem publicada em produção.

- Aplicar `integracoes/v2/db/pedidos-coordenacao.sql` uma vez, em uma transação, depois da revisão.
- Publicar a função `integracoes/v2/functions/m3-admin-criar-usuario/index.ts`, que acrescenta Coordenador aos setores aceitos.
- Publicar `public/index.html`, `public/homologacao.html` e `public/integracoes/pedidos-coordenacao.js` juntos. O vercel.json atual publica a pasta public.
- Na Administração, cadastrar os coordenadores com setor Coordenador e permissão Operador.
- Na aba Pedidos de materiais, vincular os coordenadores e gestores aos projetos.
- Gestores existentes têm acesso padrão à análise; uma permissão explícita em pedidos_materiais prevalece sobre esse padrão.
- Fazer a homologação de login real com uma conta de coordenador e outra de gestor antes da publicação definitiva.

## Dados e permissões

As novas tabelas têm RLS e apenas SELECT para authenticated. Toda alteração usa RPC autenticada, com validação de setor, permissão de módulo, projeto e estado do pedido. A autorização vem de perfis e vínculos no banco.

A aprovação usa bloqueio da linha e versão. Uma aprovação repetida retorna a requisição existente. O UUID do envio é preservado nos retries de rede. O INSERT no estoque e a aprovação são feitos na mesma transação. Os validadores existentes de contrato e de solicitação continuam sendo executados.

A requisição do estoque usa o gestor aprovador como solicitante para preservar a compatibilidade com o validador atual. O coordenador fica registrado em coordenadorOrigem e pedidoCoordenacaoId. Nenhuma solicitação anterior foi convertida.

## Verificação realizada

- Migração compilada no PostgreSQL em transação revertida.
- 20 verificações SQL aprovadas em schema isolado: escopo por projeto, RLS, envio, idempotência, quantidade inválida, bloqueio de aprovação pelo coordenador, bloqueio de envio direto ao estoque, devolução, reenvio, análise desatualizada, aprovação única, origem e histórico.
- Chrome com dados fictícios: falha de rede, preservação do UUID, devolução com motivo, restauração de itens, reenvio, aprovação, remoção das ações após análise, administração e limpeza de sessão.
- Layout do módulo conferido em 1280px e 390px; sem rolagem horizontal da página no cenário móvel.
- Scripts da página e do módulo incorporado compilados sem erro.
- Confirmado que o schema de teste foi removido e as novas tabelas não existem em produção.

O teste SQL usa tabelas e perfis fictícios em schema isolado e termina com ROLLBACK. Não cria usuários reais, solicitações reais ou movimentações reais. A prévia HTML usa apenas dados fictícios e não se conecta aos serviços.
