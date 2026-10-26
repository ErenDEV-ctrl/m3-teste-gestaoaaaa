# Catálogo do Inventário geral nos pedidos

Os coordenadores podem selecionar todos os materiais do Inventário geral, com categoria, unidade, pesquisa e filtro por categoria. Itens existentes somente no contrato continuam disponíveis. Filtros não apagam quantidades selecionadas.

O gestor recebe, por item: material, categoria, unidade, quantidade pedida, vínculo contratual, quantidade prevista no contrato, saldo contratual e saldo projetado (saldo menos quantidade pedida). Excesso fica destacado. Itens fora do contrato não recebem saldo fictício.

A correspondência usa nome normalizado e unidade normalizada, pois os IDs de inventário e contrato são independentes. Nomes com acento e diferenças de maiúsculas são reconhecidos. Unidades diferentes não são convertidas. Correspondências múltiplas ficam sinalizadas para conferência, sem escolher arbitrariamente um item do contrato.

O banco monta os dados canônicos e ignora nome, categoria, unidade ou vínculo forjados pelo cliente. A projeção é recalculada na análise e na aprovação. Se o saldo ou catálogo mudar após a tela ser carregada, a aprovação com a versão antiga da projeção é recusada. O gestor deve atualizar e revisar os valores.

Enviar e aprovar um pedido não altera o saldo efetivo do contrato nem o estoque. A baixa continua no atendimento existente. A requisição do estoque preserva categoria, unidade, inventarioId e a projeção da aprovação. Pedidos aprovados conservam essa projeção histórica; pedidos pendentes usam o saldo atual.

## Publicação

Aplicar a migração `db/pedidos-catalogo-inventario.sql` depois de `db/pedidos-coordenacao.sql`. Publicar `public/integracoes/pedidos-coordenacao.js` pelo deploy normal da pasta public. A atualização é compatível com os pedidos anteriores e não cria pedidos nem movimentações reais.

## Verificação

- 42 verificações SQL aprovadas em schema isolado e revertidas: os 20 cenários anteriores, catálogo completo, IDs independentes, campos canônicos, categoria/unidade, saldo negativo e excesso, material fora do contrato, unidade diferente, ambiguidade, dimensões fracionárias e decimais, recálculo, versão da projeção, integração com o validador atual do estoque e ausência de baixa duplicada.
- Chrome: filtro por categoria, pesquisa sem distinção de maiúsculas, preservação das seleções ocultas, envio do inventarioId, saldo projetado negativo, excesso destacado, aviso fora do contrato e versão da projeção na aprovação; sem erros JavaScript.
- Layout conferido em 1280 e 390 pixels.
