# Ordens de Compra por fornecedor — 16/10/2026

## Comportamento
A SC original mantém ID, número, projeto, itens e propostas. Compras pode usar Menor Preço, Preço Global (fornecedor escolhido por Compras) ou seleção manual por item. A prévia agrupa os itens por fornecedor e informa os totais antes da emissão. Cada grupo recebe sua própria OC na sequência existente.

Cada OC tem aprovação/recusa, conferência física, documentos, pagamentos e finalização independentes. A SC exibe as OCs relacionadas. O histórico da Diretoria mostra fornecedor, itens e total. As SCs começam minimizadas; pesquisas incluem SC, OC, fornecedor e projeto.

## Integridade
- Tabelas privadas com RLS e privilégios de cliente revogados; comandos usam os controles existentes de perfil, setor, projeto e ação.
- Bloqueio da SC durante emissão; unicidade SC/fornecedor, numeração transacional e chaves de idempotência.
- Snapshot de proposta e preços; assinatura da prévia; bloqueio de alteração das propostas e do fluxo legado após emitir OCs independentes.
- Recebimentos limitados à quantidade restante; deduplicação de conferência; pagamento limitado ao realizado e comprovante obrigatório.
- Comprovante de pagamento não reutilizável entre OCs. Arquivos privados, imutáveis, até 10 MB, com escopo por OC e acesso por setor.
- Uma operação financeira integrada por OC aprovada, com comprometido/realizado/pago protegidos contra alterações pelo fluxo genérico.
- Compras antigas continuam no modelo anterior; não há conversão automática de históricos.
- Recebimentos de material entram no estoque central. Serviços exigem validação do Financeiro. Patrimônio/frota podem seguir o cadastro de recebimento já integrado.

## Aplicação
Backup privado da produção: schema m3_backup_oc_20261016, com cópias de 11 tabelas e funções anteriores. Backup Git: backup/antes-ordens-fornecedor-20261016.

Aplicar nesta ordem:
1. ordens-fornecedor-schema.sql
2. ordens-fornecedor-api.sql
3. oc-documentos-escopo.sql
4. ordens-fornecedor-storage.sql
5. ordens-fornecedor-guardas.sql
6. ordens-fornecedor-encaminhamento.sql (insere somente a rota nova na função atual)

ordens-fornecedor-rota.sql registra o corpo completo resultante para revisão. Não aplicar os dois arquivos de roteamento. As migrações são aditivas; cada comando de negócio é transacional. A interface só deve ser publicada depois de todas as migrações.

demo-laboratorio.sql e functions/m3-demo/index.ts são exclusivos do laboratório: a limpeza existente inclui as cinco tabelas novas e seu bucket, preservando a autenticação. Não executar limpeza em produção.

## Validação executada
- Teste SQL com rollback: Menor Preço, escolha explícita no Preço Global, seleção manual, agrupamento, emissão e reenvio.
- Aprovação de uma OC e recusa da outra; recebimento, pagamento com comprovante e finalização independentes.
- Bloqueio de finalização prematura, pagamento acima do recebido, reaproveitamento de comprovante, escrita financeira fora do fluxo e geração pelo cliente antigo.
- Testes de setor, ação individual, perfil de consulta, tabela privada e sessão anônima.
- Duas transações simultâneas com chaves distintas emitiram somente duas OCs para dois fornecedores.
- Regressão do fluxo anterior de conferência de estoque: divergência, regularização, saída, compra apenas do faltante e reenvio.
- Navegador local conectado ao laboratório: propostas com PDF, prévia manual, emissão, aprovação/recusa, recebimento com PDF, pagamento com PDF e finalização. Nenhuma transferência bancária real foi realizada.
- Exemplo preservado no laboratório: SC-0010-PROJETO-DE-DEMONST, OC-0005 (R$ 210,00, finalizada) e OC-0006 (R$ 220,00, recusada).
- Painel, fluxo mensal e histórico financeiro exibiram R$ 210,00 comprometidos, realizados e pagos.
- Limpeza do laboratório testada em transação com rollback.
- Após migração na produção: 11 tabelas comparadas com backup, zero registros anteriores ausentes ou modificados; 11 funções novas/roteador idênticos entre laboratório e produção.
- Sintaxe dos módulos JavaScript validada.

A publicação e o commit de produção devem ser comprovados no relatório de release após o merge. O conector Vercel retornou 403 durante a preparação; não inferir READY apenas do merge.
