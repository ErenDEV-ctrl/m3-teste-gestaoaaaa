# M3 v22 — revisão da prévia

Base: preview/m3-v21m-inventario-layout, commit 79a559389ea5201cacbaaa97b6689eb4a53661a7.
Produção main preservada: 6c4f9535811a251a804961c8daba8ec5c3b15eed.

## Alterações
- Padrão compacto de tabela para Contratos, Movimentação, Inventário geral/centros, Administração, Operacional, Compras, Diretoria e Financeiro. Ações mantêm os handlers e estados de permissão existentes; nenhuma coluna de dados é removida pelo padrão comum.
- Histórico de Inventário conserva o layout aprovado, filtros e exportação específica.
- Login com logo menor, margens reduzidas, campos legíveis e botão de 44px.
- Justificativa obrigatória, texto aparado de 10 a 2.000 caracteres, validada antes do envio. Falha de persistência conserva o preenchimento; sucesso limpa o campo.
- Justificativa gravada no payload da requisição, copiada para a SC e exibida em histórico, atendimento e detalhes das compras. Exportações das solicitações, compras, Diretoria e Financeiro incluem a justificativa. Fluxo de caixa agregado mantém as colunas de totais mensais.
- Registros anteriores continuam acessíveis com “Não informada no registro original”.

## Supabase
Revisão somente de leitura: m3_requisicoes_estoque e m3_solicitacoes_compra já usam payload jsonb. Os triggers de códigos e transições preservam campos adicionais. RLS ativa em ambas e políticas existentes preservadas. Não houve alteração de esquema, dados ou permissões; migração e dump não são necessários nesta entrega. Base original preservada no Git para recuperação. JSONB documentado em https://supabase.com/docs/guides/database/json.

## Validação
- 9 scripts JavaScript (externo e núcleo incorporado) compilados sem erro.
- 37 verificações funcionais em Chrome com dados sintéticos e persistência simulada: limites, espaços, acesso negado, falha de rede, envio, histórico, atendimento → SC, escaping, compatibilidade e exportações preenchidas.
- 8 telas do núcleo renderizadas; todas as tabelas detectadas receberam o padrão comum ou o layout já aprovado de Inventário.
- Login conferido em 390, 768 e 1440px, sem transbordamento horizontal.
- Esquema, políticas e triggers reais revisados por consultas somente de leitura.
- Escrita autenticada real, e-mails, anexos e transições financeiras reais precisam de homologação com usuários de cada setor. Os testes não criam registros reais no banco compartilhado.

## Avaliação visual
Conferir os temas claro/escuro, rolagem e botões de cada módulo, login e o texto de justificativa com um usuário Operacional. Publicação limitada a preview. Sem merge ou promoção para produção.
