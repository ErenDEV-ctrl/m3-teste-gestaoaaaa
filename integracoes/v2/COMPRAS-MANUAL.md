# Compras: adequação ao processo do manual

O processo de materiais precisa distinguir aprovação, pedido de ajustes e reprovação, permitir antecipação com comprovante e acompanhar entrega sem confundir recebimento com quitação. Por exemplo, uma OC de R$ 200 pode ter R$ 100 antecipados, receber os materiais e concluir a entrega mantendo R$ 100 pendentes no Financeiro.

As ações são integradas aos cartões e formulários existentes. Não muda os menus, a organização, as cores ou as páginas HTML; não acrescenta um painel separado. A aprovação continua com a Diretoria, conforme decisão do usuário.

## Regras

- Aprovação exige conferir contrato e preços, com valor e orçamento válidos no servidor.
- Pedido de alterações e reprovação retornam à cotação, com decisões distintas no histórico. O reenvio exige revisão de preço, novo orçamento anexado e nova aprovação.
- A revisão conserva fornecedor, descrição e quantidades da solicitação original. Mudanças nesses dados precisam do processo de solicitação apropriado.
- Compras formaliza o pedido do fornecedor, pagamento, antecipação para envio, previsão e responsável.
- Sem antecipação exigida, a entrega segue com pagamento pendente. Com antecipação, aguarda o valor exigido comprovado pelo Financeiro.
- Boleto físico pode chegar depois. A pendência permanece visível; Compras ou Financeiro podem anexá-lo.
- Adiantamento não cria entrada no estoque nem recebimento financeiro fictício.
- Recebimento físico mantém o controle existente por item, unidade, quantidade e comprovante. Entrega parcial não conclui recebimento integral.
- Entrega concluída e quitação são independentes; o encerramento financeiro exige ambos.

## Implantação e ativação

Destino autorizado: `darleymaaia-cloud's Project`, referência `ugbmbvqcvthgboucqtcz`. O antigo projeto `m3-testes-integracoes` foi excluído pelo usuário.

A migração `db/compras-manual-cloud.sql` foi aplicada em 20/10/2026. Preserva as políticas de armazenamento existentes e não converte OCs anteriores. Verifica as definições anteriores das funções antes de substituir. Uma falha aborta a transação.

`m3_integracao.config.compras_manual_ativo` começa como `false`. Enquanto assim estiver, a emissão permanece no fluxo anterior. Após publicar e conferir o componente correspondente, ativar explicitamente essa configuração. Sem OCs anteriores no momento da aplicação; as 88 movimentações de estoque existentes foram preservadas.

## Validação

37 cenários SQL aprovados no PostgreSQL local/PGlite 0.5.10 usando as definições recuperadas do Cloud e a migração exata, além da regressão anterior por fornecedor. Inclui permissões, anexos, revisão, adiantamento, recebimento parcial, duplicidade, boleto posterior e compatibilidade anterior.

Validação pós-migração: função interna sem execução direta pelo usuário autenticado; escrita direta nas OCs bloqueada; RLS ativo; duas políticas anteriores de arquivos preservadas; encaminhamento das novas ações confirmado. Contagens antes e depois: zero SCs, zero OCs e 88 movimentos de estoque. Nenhum teste fictício executado no Cloud.

O teste de navegador usou o componente e o conector de documentos com banco local e dados sintéticos. A tela e o armazenamento de apoio eram de teste; não representa homologação de uma compra real em produção.

## Definições ainda pendentes

O manual não define mínimo de propostas, faixas de alçada por valor, cancelamentos, devoluções ou estornos. Não foram criadas regras automáticas para esses pontos. Recebimentos parciais já existentes foram preservados.