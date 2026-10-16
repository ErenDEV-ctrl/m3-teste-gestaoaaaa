-- LAB ONLY: huovujsybpvfttsjylvs. Never deploy this migration to production.
do $laboratorio$ begin if not exists(select 1 from auth.users where id='b2000000-0000-4000-8000-000000000001'::uuid and email='m3-hml-1@example.invalid') then raise exception 'Script exclusivo do laboratorio M3; execucao recusada' using errcode='22023';end if;end;$laboratorio$;
create schema m3_demo; revoke all on schema m3_demo from public,anon,authenticated;
create table m3_demo.eventos(id bigint generated always as identity primary key,usuario_id uuid not null,acao text not null,resultado jsonb not null,ocorrido_em timestamptz not null default now());
alter table m3_demo.eventos enable row level security; revoke all on m3_demo.eventos from public,anon,authenticated;
create function m3_demo.executar(p_acao text) returns jsonb language plpgsql security definer set search_path='' as $function$
declare uid uuid:=auth.uid();result jsonb;
begin
 if uid is distinct from 'b2000000-0000-4000-8000-000000000001'::uuid or not exists(select 1 from public.perfis where id=uid and papel='admin' and ativo) then raise exception 'Somente o administrador da demonstração pode limpar os testes' using errcode='42501';end if;
 if p_acao not in ('limpar','recriar') or p_acao is null then raise exception 'Ação de demonstração inválida';end if;
 perform pg_advisory_xact_lock(20261014,714);
 truncate table m3_integracao.oc_eventos,m3_integracao.oc_pagamentos,m3_integracao.oc_recebimentos,m3_integracao.oc_documentos,m3_integracao.ordens_fornecedor,m3_integracao.conferencias_estoque,m3_integracao.uniforme_pedidos,m3_integracao.frota_condutores,public."financeiro_eventos",public."financeiro_documentos",public."financeiro_parcelas",public."financeiro_contas",public."m3_documentos",public."m3_solicitacao_referencias",public."m3_solicitacao_mensagens",public."m3_chat_mensagens",public."m3_solicitacoes_compra",public."m3_requisicoes_estoque",public."m3_eventos_integrados",public."m3_registros_integrados",public."gdc_lancamentos",public."gdc_itens_centro",public."inv_movimentacoes",public."inv_itens",public."gdc_centros_custo",public."gdc_contratos",public."inv_centros_custo",public."m3_documento_sequencias",public."produtos",public."contratos",public."movimentacoes",public."Controle estoque",public."auditoria",m3_integracao."pareceres",m3_integracao."requisicoes",m3_integracao."solicitacao_numeros",m3_integracao."frota_consumos",m3_integracao."frota_cartoes",m3_integracao."frota_km",m3_integracao."frota_veiculos",m3_integracao."frota_operacoes",m3_integracao."frota_auditoria",m3_integracao."acessos",m3_integracao."responsabilidades",m3_integracao."mapa_centros",m3_integracao."config" restart identity restrict;
 update m3_demo.estado set geracao=gen_random_uuid() where id=true;
 perform set_config('m3_demo.seeding','true',true);
 update public.perfis p set papel=b.papel,setor=b.setor,nome=b.nome,ativo=b.ativo,senha_temporaria=b.senha_temporaria from m3_backup_demo_20261014.public_perfis b where p.id=b.id;
 if p_acao='recriar' then
 execute $demoseed$insert into public.gdc_contratos(id,numero) values('M3T-C','CONTRATO SINTÉTICO');
insert into public.gdc_centros_custo(id,nome,contrato_id) values('M3T-A','Projeto de demonstração A','M3T-C'),('M3T-B','Projeto de demonstração B','M3T-C');
insert into public.inv_centros_custo(id,nome) values('M3T-CENTRAL','Central de demonstração'),('M3T-LOCAL','Local de demonstração');
insert into public.inv_itens(id,produto,categoria,unidade) values('M3T-I','Roçadeira de demonstração','Equipamentos','un');
insert into public.gdc_itens_centro(centro_id,item_id,nome,quantidade,cota,saldo,preco_licitado) values('M3T-A','M3T-G','Roçadeira de demonstração',4,4,4,100);
insert into m3_integracao.acessos values('b2000000-0000-4000-8000-000000000002','M3T-A');
insert into m3_integracao.responsabilidades values('b2000000-0000-4000-8000-000000000005','patrimonio',true),('b2000000-0000-4000-8000-000000000005','frotas',true);
insert into m3_integracao.mapa_centros values('M3T-A','M3T-LOCAL');
insert into m3_integracao.config(id,ativo,centro_estoque_id) values(true,true,'M3T-CENTRAL');
create temporary table checks(nome text primary key,passou boolean default true);
create temporary table contexto(nome text primary key,id uuid,chave uuid,p jsonb);

create or replace function pg_temp.check(p_ok boolean,p_nome text) returns void language plpgsql as $$ begin if p_ok is distinct from true then raise exception 'FALHOU: %',p_nome;end if;insert into checks values(p_nome,true);end;$$;


select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
do $$ begin
 perform pg_temp.check((public.m3_integracao_listar()->'projetos') @> '[{"id":"M3T-A"}]' and not (public.m3_integracao_listar()->'projetos') @> '[{"id":"M3T-B"}]','Gestor só recebe projetos autorizados');
 begin
  perform public.m3_integracao_operar(gen_random_uuid(),'ativo_propor','{"projeto_id":"M3T-B","descricao":"Ataque entre projetos","tipo_bem":"maquina","propriedade":"proprio"}');
  raise exception 'ESCRITA NÃO AUTORIZADA ACEITA';
 exception when insufficient_privilege then insert into checks values('Escrita entre projetos negada',true);end;
end $$;
insert into contexto(nome,chave,p) values('bem',gen_random_uuid(),'{"projeto_id":"M3T-A","descricao":"Veículo de demonstração","tipo_bem":"veiculo","propriedade":"proprio","serie":"M3TESTE-S1","marca":"SINTETICA","valor_centavos":100000,"documentacao_pendente":true}');
update contexto set id=(public.m3_integracao_operar(chave,'ativo_propor',p)->>'id')::uuid where nome='bem';
do $$ begin
 perform pg_temp.check((select id=(public.m3_integracao_operar(chave,'ativo_propor',p)->>'id')::uuid from contexto where nome='bem'),'Repetição da proposta retorna mesmo ID');
 perform pg_temp.check((select count(*) from public.m3_registros_integrados where tipo='ativo')=1,'Proposta não duplicada');
 begin perform public.m3_integracao_operar((select chave from contexto where nome='bem'),'ativo_propor',(select p||'{"descricao":"DIFERENTE"}' from contexto where nome='bem'));raise exception 'CHAVE REUTILIZADA ACEITA';exception when check_violation then insert into checks values('Chave com conteúdo diferente negada',true);end;
 begin perform public.m3_integracao_operar(gen_random_uuid(),'ativo_homologar',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Ataque de gestor'));raise exception 'GESTOR HOMOLOGOU';exception when insufficient_privilege then insert into checks values('Gestor não homologa',true);end;
end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
select public.m3_integracao_operar(gen_random_uuid(),'ativo_homologar',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Conferência documental e física de demonstração'));
do $$ begin
 perform pg_temp.check((select codigo like 'PAT-%' and codigo_frota like 'FRT-%' from public.m3_registros_integrados where id=(select id from contexto where nome='bem')),'Veículo próprio tem PAT e FRT no mesmo bem');
 perform pg_temp.check((select count(*) from public.m3_registros_integrados where tipo='ativo')=1,'PAT e FRT não duplicam contagem');
end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
insert into contexto(nome,id) select 'emprestimo',(public.m3_integracao_operar(gen_random_uuid(),'emprestimo_propor',jsonb_build_object('id',(select id from contexto where nome='bem'),'destino_id','M3T-B','pagador_id','M3T-B','devolucao_prevista',current_date+7))->>'id')::uuid;
select public.m3_integracao_operar(gen_random_uuid(),'emprestimo_aceitar',jsonb_build_object('id',(select id from contexto where nome='emprestimo')));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
select public.m3_integracao_operar(gen_random_uuid(),'emprestimo_liberar',jsonb_build_object('id',(select id from contexto where nome='emprestimo'),'evidencia','Recibo de demonstração','recebedor','Recebedor de demonstração'));
do $$ begin
 perform pg_temp.check((select projeto_id='M3T-A' and projeto_local_id='M3T-B' and dados->>'pagador_id'='M3T-B' from public.m3_registros_integrados where id=(select id from contexto where nome='bem')),'Empréstimo preserva origem e registra pagador/local');
end $$;
select public.m3_integracao_operar(gen_random_uuid(),'emprestimo_devolver',jsonb_build_object('id',(select id from contexto where nome='emprestimo'),'evidencia','Retorno físico de demonstração'));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
select public.m3_integracao_operar(gen_random_uuid(),'ativo_bloquear',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Avaria de demonstração'));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
insert into contexto(nome,id) select 'osm',(public.m3_integracao_operar(gen_random_uuid(),'manutencao_abrir',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Reparo de demonstração'))->>'id')::uuid;
select public.m3_integracao_operar(gen_random_uuid(),'manutencao_concluir',jsonb_build_object('id',(select id from contexto where nome='osm'),'evidencia','Execução de demonstração documentada'));
do $$ begin perform pg_temp.check((select status='bloqueado' from public.m3_registros_integrados where id=(select id from contexto where nome='bem')),'Concluir OSM não libera o bem');end $$;
select public.m3_integracao_operar(gen_random_uuid(),'ativo_liberar',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Avaliação de liberação de demonstração'));
insert into contexto(nome,id) select 'baixa',(public.m3_integracao_operar(gen_random_uuid(),'baixa_solicitar',jsonb_build_object('id',(select id from contexto where nome='bem'),'evidencia','Baixa de demonstração','critico',false))->>'id')::uuid;
select public.m3_integracao_operar(gen_random_uuid(),'baixa_parecer',jsonb_build_object('id',(select id from contexto where nome='baixa'),'setor','patrimonio','evidencia','Parecer patrimonial de demonstração'));
do $$ begin perform pg_temp.check((select status='em_baixa' from public.m3_registros_integrados where id=(select id from contexto where nome='bem')),'Parecer patrimonial isolado não baixa');end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000004',true);
select public.m3_integracao_operar(gen_random_uuid(),'baixa_parecer',jsonb_build_object('id',(select id from contexto where nome='baixa'),'setor','financeiro','evidencia','Parecer financeiro de demonstração'));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000006',true);
select public.m3_integracao_operar(gen_random_uuid(),'baixa_parecer',jsonb_build_object('id',(select id from contexto where nome='baixa'),'setor','diretoria','evidencia','Aprovação da Diretoria de demonstração'));
do $$ begin perform pg_temp.check((select status='baixado' from public.m3_registros_integrados where id=(select id from contexto where nome='bem')),'Baixa exige todos os pareceres configurados');end $$;

-- Exercise the real legacy SC -> quotation -> OC -> approval with the new transaction hooks.
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
insert into public.m3_requisicoes_estoque(id,projeto_id,solicitante_id,payload) values('M3T-REQ','M3T-A',auth.uid(),'{"id":"M3T-REQ","projetoId":"M3T-A","status":"pendente","justificativa":"DEMONSTRAÇÃO — solicitação de material fictícia","itens":[{"id":"M3T-G","nome":"DEMONSTRAÇÃO — Roçadeira","unidade":"un","qtdSolicitada":4}]}');
insert into public.m3_solicitacoes_compra(id,projeto_id,requisicao_origem_id,solicitante_id,status,payload) values('M3T-SC','M3T-A','M3T-REQ',auth.uid(),'aberto','{"status":"aberto","ordemCompra":{"valorTotal":500,"itensConsolidados":[{"itemId":"M3T-G","nome":"Roçadeira de demonstração","qtd":4,"precoUnitario":100,"totalItem":400,"fornecedor":"Fornecedor de demonstração"},{"itemId":"M3T-SERV","nome":"Serviço de demonstração","qtd":1,"precoUnitario":100,"totalItem":100,"fornecedor":"Fornecedor de demonstração"}]}}');
update public.m3_solicitacoes_compra set status='em_cotacao',payload=jsonb_set(payload,'{status}','"em_cotacao"') where id='M3T-SC';
update public.m3_solicitacoes_compra set status='oc_gerada',payload=jsonb_set(payload,'{status}','"oc_gerada"') where id='M3T-SC';
update public.m3_solicitacoes_compra set status='enviado_financeiro',payload=jsonb_set(payload,'{status}','"enviado_financeiro"') where id='M3T-SC';
do $$ begin perform pg_temp.check((select (dados->>'comprometido')::bigint=50000 and (dados->>'realizado')::bigint=0 and (dados->>'pago')::bigint=0 from public.m3_registros_integrados where referencia='OC:M3T-SC'),'Aprovação cria um compromisso, sem realização/pagamento');end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
insert into contexto(nome,id) select 'nf',(public.m3_integracao_operar(gen_random_uuid(),'nf_importar','{"sc_id":"M3T-SC","chave":"00000000000000000000000000000000000000000000","numero":"TESTE","fornecedor":"Fornecedor de demonstração","itens":[{"id":"1","oc_item_id":"M3T-G","descricao":"Roçadeira de demonstração","quantidade":4,"valor_unitario":100,"total_centavos":40000,"classificacao":"patrimonio","tipo_bem":"maquina","inventario_item_id":"M3T-I"},{"id":"2","oc_item_id":"M3T-SERV","descricao":"Serviço de demonstração","quantidade":1,"valor_unitario":100,"total_centavos":10000,"classificacao":"servico"}]}')->>'id')::uuid;
do $$ begin
 perform pg_temp.check((select count(*) from public.inv_movimentacoes)=0,'Importar NF não gera saldo físico');
 perform pg_temp.check((select count(*) from public.m3_registros_integrados where tipo='ativo')=1,'Importar NF não gera PAT');
end $$;
insert into contexto(nome,chave,p) select 'recebimento',gen_random_uuid(),jsonb_build_object('id',(select id from contexto where nome='nf'),'itens','[{"id":"1","quantidade":4}]'::jsonb,'evidencia','Recebimento físico de demonstração','recebedor','Recebedor de demonstração');
update contexto set id=(public.m3_integracao_operar(chave,'nf_receber',p)->>'id')::uuid where nome='recebimento';
do $$ begin
 perform pg_temp.check((select id=(public.m3_integracao_operar(chave,'nf_receber',p)->>'id')::uuid from contexto where nome='recebimento'),'Repetir recebimento retorna mesmo ID');
 perform pg_temp.check((select count(*) from public.inv_movimentacoes)=1,'Recebimento não duplica movimento físico');
 perform pg_temp.check((select count(*) from public.m3_registros_integrados where tipo='ativo')=5,'Quatro unidades recebidas geram quatro bens');

end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000004',true);
do $$ begin perform pg_temp.check((select (dados->>'realizado')::bigint=40000 from public.m3_registros_integrados where referencia='OC:M3T-SC'),'Recebimento atualiza realização da mesma operação');end $$;
select public.m3_integracao_operar(gen_random_uuid(),'servico_validar',jsonb_build_object('id',(select id from contexto where nome='nf'),'itens','[{"id":"2","quantidade":1}]'::jsonb,'evidencia','Execução de demonstração validada','recebedor','Fiscal de demonstração'));
do $$ begin perform pg_temp.check((select (dados->>'realizado')::bigint=50000 from public.m3_registros_integrados where referencia='OC:M3T-SC'),'Serviço validado completa realização sem entrada física');end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
insert into contexto(nome,id) select 'entrega',(public.m3_integracao_operar(gen_random_uuid(),'entrega_propor',jsonb_build_object('projeto_id','M3T-A','inventario_item_id','M3T-I','contrato_item_id','M3T-G','quantidade',2,'ativos_ids',(select jsonb_agg(id) from (select id from public.m3_registros_integrados where tipo='ativo' and status='disponivel' and dados->>'local_tipo'='central' order by id limit 2) t)))->>'id')::uuid;
do $$ begin begin perform public.m3_integracao_operar(gen_random_uuid(),'entrega_liberar',jsonb_build_object('id',(select id from contexto where nome='entrega')));raise exception 'SAÍDA SEM ACEITE ACEITA';exception when check_violation then insert into checks values('Distribuição exige aceite do projeto',true);end;end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
select public.m3_integracao_operar(gen_random_uuid(),'entrega_aceitar',jsonb_build_object('id',(select id from contexto where nome='entrega')));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
select public.m3_integracao_operar(gen_random_uuid(),'entrega_liberar',jsonb_build_object('id',(select id from contexto where nome='entrega')));
do $$ begin perform pg_temp.check((select saldo=4 from public.gdc_itens_centro where centro_id='M3T-A' and item_id='M3T-G'),'Reserva não desconta cota contratual');end $$;
select public.m3_integracao_operar(gen_random_uuid(),'entrega_expedir',jsonb_build_object('id',(select id from contexto where nome='entrega'),'evidencia','Expedição de demonstração'));
do $$ begin perform pg_temp.check((select sum(case when tipo='entrada' then quantidade else -quantidade end)=2 from public.inv_movimentacoes where centro_id='M3T-CENTRAL'),'Expedição reduz físico central e mantém trânsito');end $$;
select public.m3_integracao_operar(gen_random_uuid(),'entrega_confirmar',jsonb_build_object('id',(select id from contexto where nome='entrega'),'quantidade',1,'ativos_recebidos',jsonb_build_array((select dados->'ativos_ids'->0 from public.m3_registros_integrados where id=(select id from contexto where nome='entrega'))),'evidencia','Recibo parcial de demonstração','recebedor','Recebedor de demonstração'));
do $$ begin perform pg_temp.check((select status='parcial' and (dados->>'quantidade_confirmada')::numeric=1 from public.m3_registros_integrados where id=(select id from contexto where nome='entrega')),'Entrega parcial mantém restante em trânsito');end $$;
select public.m3_integracao_operar(gen_random_uuid(),'entrega_confirmar',jsonb_build_object('id',(select id from contexto where nome='entrega'),'quantidade',1,'ativos_recebidos',jsonb_build_array((select dados->'ativos_ids'->1 from public.m3_registros_integrados where id=(select id from contexto where nome='entrega'))),'evidencia','Recibo final de demonstração','recebedor','Recebedor de demonstração'));
do $$ begin perform pg_temp.check((select saldo=2 from public.gdc_itens_centro where centro_id='M3T-A' and item_id='M3T-G'),'Confirmação converte reserva sem desconto duplo');end $$;

select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
insert into public.financeiro_contas(sc_codigo,oc_codigo,valor,status,projeto_id) select codigo_sc,codigo_oc,500,'pendente','M3T-A' from public.m3_solicitacoes_compra where id='M3T-SC';
insert into public.financeiro_parcelas(sc_codigo,numero,vencimento,valor,status) select codigo_sc,1,current_date+1,500,'pendente' from public.m3_solicitacoes_compra where id='M3T-SC';
update public.m3_solicitacoes_compra set status='financeiro_programado',payload=jsonb_set(payload,'{status}','"financeiro_programado"') where id='M3T-SC';
do $$ begin begin update public.financeiro_parcelas set status='paga',data_pagamento=current_date where sc_codigo=(select codigo_sc from public.m3_solicitacoes_compra where id='M3T-SC');raise exception 'PAGAMENTO SEM COMPROVANTE ACEITO';exception when check_violation then insert into checks values('Pagamento exige documento por parcela',true);end;end $$;
insert into public.financeiro_documentos(sc_codigo,parcela_id,tipo,nome,storage_path) select sc_codigo,id,'comprovante','Documento de demonstração','testes/arquivo-sintetico-nao-storage.pdf' from public.financeiro_parcelas;
update public.financeiro_parcelas set status='paga',data_pagamento=current_date where sc_codigo=(select codigo_sc from public.m3_solicitacoes_compra where id='M3T-SC');
update public.m3_solicitacoes_compra set status='pagamento_comprovado',payload=jsonb_set(payload,'{status}','"pagamento_comprovado"') where id='M3T-SC';
update public.m3_solicitacoes_compra set status='finalizado',payload=jsonb_set(payload,'{status}','"finalizado"') where id='M3T-SC';
do $$ begin
 perform pg_temp.check((select status='finalizado' from public.m3_solicitacoes_compra where id='M3T-SC'),'SC/OC/aprovação/recebimento/pagamento finaliza no banco');
 perform pg_temp.check((select (dados->>'comprometido')::bigint=50000 and (dados->>'realizado')::bigint=50000 and (dados->>'pago')::bigint=50000 from public.m3_registros_integrados where referencia='OC:M3T-SC'),'Três estágios mantidos na mesma operação');
end $$;

-- Append inside the transaction of teste-integrado.sql, before reset role/report/rollback.
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000004',true);
insert into contexto(nome,id) select 'custo',(public.m3_integracao_operar(gen_random_uuid(),'operacao_registrar',jsonb_build_object('projeto_id','M3T-A','referencia','DESPESA-SINTETICA-1','natureza','operacional','comprometido',1200,'realizado',1200,'pago',0,'periodo',date_trunc('month',current_date)::date,'evidencia','Despesa de demonstração documentada','compartilhada',true))->>'id')::uuid;
do $$ begin
 begin
  perform public.m3_integracao_operar(gen_random_uuid(),'operacao_registrar',jsonb_build_object('projeto_id','M3T-A','referencia','DESPESA-SINTETICA-1','natureza','operacional','comprometido',1200,'realizado',1200,'pago',0,'periodo',date_trunc('month',current_date)::date,'evidencia','Outra chave, mesma operação'));
  raise exception 'DESPESA DUPLICADA ACEITA';exception when unique_violation then insert into checks values('Referência financeira evita dupla despesa',true);end;
 begin
  perform public.m3_integracao_operar(gen_random_uuid(),'operacao_ratear',jsonb_build_object('id',(select id from contexto where nome='custo'),'linhas','[{"projeto_id":"M3T-A","valor_centavos":600},{"projeto_id":"M3T-B","valor_centavos":700}]'::jsonb,'evidencia','Rateio divergente'));
  raise exception 'RATEIO DIVERGENTE ACEITO';exception when check_violation then insert into checks values('Rateio deve totalizar a despesa original',true);end;
end $$;
select public.m3_integracao_operar(gen_random_uuid(),'operacao_ratear',jsonb_build_object('id',(select id from contexto where nome='custo'),'linhas','[{"projeto_id":"M3T-A","valor_centavos":600},{"projeto_id":"M3T-B","valor_centavos":600}]'::jsonb,'evidencia','Critério de demonstração validado'));
do $$ begin
 perform pg_temp.check((select sum((linha->>'operacional')::bigint)=1200 from jsonb_array_elements(public.m3_integracao_resumo(date_trunc('month',current_date)::date)) linha),'Rateio não duplica custo corporativo');
end $$;
select public.m3_integracao_operar(gen_random_uuid(),'operacao_pagar',jsonb_build_object('id',(select id from contexto where nome='custo'),'valor_centavos',600,'evidencia','Comprovante parcial de demonstração'));
do $$ begin
 perform pg_temp.check((select (dados->>'realizado')::bigint=1200 and (dados->>'pago')::bigint=600 from public.m3_registros_integrados where id=(select id from contexto where nome='custo')),'Pagamento parcial não altera o custo realizado');
 begin perform public.m3_integracao_operar(gen_random_uuid(),'operacao_pagar',jsonb_build_object('id',(select id from contexto where nome='custo'),'valor_centavos',700,'evidencia','Excedente'));raise exception 'PAGAMENTO EXCEDENTE ACEITO';exception when check_violation then insert into checks values('Pagamento excedente negado',true);end;
end $$;
select public.m3_integracao_operar(gen_random_uuid(),'receita_registrar',jsonb_build_object('projeto_id','M3T-A','referencia','MEDICAO-1','prevista',3000,'realizada',2000,'faturada',2000,'recebida',1500,'periodo',date_trunc('month',current_date)::date,'evidencia','Medição e documentos de demonstraçãos'));
select public.m3_integracao_operar(gen_random_uuid(),'orcamento_registrar',jsonb_build_object('projeto_id','M3T-A','referencia','ORC-1','valor_centavos',1500,'periodo',date_trunc('month',current_date)::date,'evidencia','Orçamento de demonstração aprovado'));
do $$ begin
 perform pg_temp.check((select (x->>'receita_realizada')::bigint=2000 and x->>'resultado_parcial' is null from jsonb_array_elements(public.m3_integracao_resumo(date_trunc('month',current_date)::date)) x where x->>'projeto_id'='M3T-A'),'Receita realizada não é valor contratado; margem indisponível com classificação pendente');
end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000002',true);
do $$ begin
 perform pg_temp.check(jsonb_array_length(public.m3_integracao_resumo(date_trunc('month',current_date)::date))=1,'Painel Executivo respeita escopo do gestor');

 begin perform public.m3_integracao_operar(gen_random_uuid(),'receita_registrar',jsonb_build_object('projeto_id','M3T-A','referencia','ATAQUE','prevista',3000,'realizada',2000,'faturada',2000,'recebida',1500,'periodo',date_trunc('month',current_date)::date,'evidencia','Ataque'));raise exception 'GESTOR VALIDOU RECEITA';exception when insufficient_privilege then insert into checks values('Receita exige Financeiro',true);end;
end $$;
insert into contexto(nome,id) select 'inventario',(public.m3_integracao_operar(gen_random_uuid(),'inventario_abrir','{"projeto_id":"M3T-A","titulo":"Inventário de demonstração"}')->>'id')::uuid;
select public.m3_integracao_operar(gen_random_uuid(),'inventario_conferir',jsonb_build_object('id',(select id from contexto where nome='inventario'),'linhas',(select jsonb_agg(jsonb_build_object('ativo_id',value->>'id','resultado',case when rn=1 then 'local_divergente' else 'situacao_justificada' end,'evidencia','Conferência de demonstração','responsavel_id','b2000000-0000-4000-8000-000000000002','prazo',current_date+7,'critica',true)) from (select value,row_number() over() rn from jsonb_array_elements((select dados->'snapshot' from public.m3_registros_integrados where id=(select id from contexto where nome='inventario')))) s)));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
select public.m3_integracao_operar(gen_random_uuid(),'inventario_homologar',jsonb_build_object('id',(select id from contexto where nome='inventario'),'evidencia','Termo de homologação de demonstração com ressalva'));
insert into contexto(nome,id) select 'pendencia',id from public.m3_registros_integrados where tipo='pendencia' and origem_id=(select id from contexto where nome='inventario');
do $$ begin
 perform pg_temp.check((select status='homologado_com_ressalvas' from public.m3_registros_integrados where id=(select id from contexto where nome='inventario')),'Inventário crítico pode ser homologado com ressalvas');
 perform pg_temp.check((select count(*) from public.inv_movimentacoes)=4,'Conferência e homologação não ajustam estoque');
 begin perform public.m3_integracao_operar(gen_random_uuid(),'pendencia_encerrar',jsonb_build_object('id',(select id from contexto where nome='pendencia'),'evidencia','Tentativa sem parecer'));raise exception 'PENDÊNCIA SEM PARECER ENCERRADA';exception when check_violation then insert into checks values('Pendência física exige validação do Estoque',true);end;
end $$;
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000003',true);
select public.m3_integracao_operar(gen_random_uuid(),'pendencia_parecer',jsonb_build_object('id',(select id from contexto where nome='pendencia'),'setor','estoque','evidencia','Regularização física de demonstração documentada'));
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000005',true);
select public.m3_integracao_operar(gen_random_uuid(),'pendencia_encerrar',jsonb_build_object('id',(select id from contexto where nome='pendencia'),'evidencia','Apuração e regularização de demonstraçãos concluídas'));
do $$ begin
 perform pg_temp.check((select status='encerrada' from public.m3_registros_integrados where id=(select id from contexto where nome='pendencia')),'Pendência encerra mediante evidências e pareceres');
 perform pg_temp.check((select status='homologado_com_ressalvas' and dados->>'resultado_historico'='homologado_com_ressalvas' from public.m3_registros_integrados where id=(select id from contexto where nome='inventario')),'Regularização não reescreve homologação histórica');
end $$;

select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
do $fleet$ declare v uuid;cards jsonb;lines jsonb;r jsonb;begin
 v:=(public.m3_integracao_operar(gen_random_uuid(),'ativo_propor','{"projeto_id":"M3T-A","descricao":"DEMONSTRAÇÃO — Utilitário","tipo_bem":"veiculo","propriedade":"proprio","marca":"Exemplo","modelo":"Utilitário de teste","serie":"DEMO-FRT-01","documentacao_pendente":true}')->>'id')::uuid;
 perform public.m3_integracao_operar(gen_random_uuid(),'ativo_homologar',jsonb_build_object('id',v,'evidencia','DEMONSTRAÇÃO — conferência física fictícia'));
 perform public.m3_frotas_operar('veiculo_salvar',gen_random_uuid(),jsonb_build_object('ativo_id',v,'periodo',date_trunc('month',current_date)::date,'placa','DMT1A23','inicial',1000,'final',1500,'versao',0));
 cards:=jsonb_build_array(jsonb_build_object('referencia','DEMO-CARTAO-01','projeto_id','M3T-A','tipo','veiculo','ativo_id',v,'versao',0),jsonb_build_object('referencia','DEMO-CARTAO-02','projeto_id','M3T-B','tipo','coringa','versao',0));
 perform public.m3_frotas_operar('mapear',gen_random_uuid(),jsonb_build_object('cartoes',cards));
 select jsonb_agg(jsonb_build_object('referencia','DEMO-CARTAO-0'||i,'inicio',date_trunc('month',current_date)::date,'fim',(date_trunc('month',current_date)+interval '1 month - 1 day')::date,'combustivel','GASOLINA','litros',50,'valor_centavos',35000,'origens','[]'::jsonb,'alertas','[]'::jsonb)) into lines from generate_series(1,2) i;
 r:=jsonb_build_object('hash',repeat('d',64),'arquivo','DEMONSTRACAO-CONSUMO.csv','linhas',lines);
 perform public.m3_frotas_operar('importar',gen_random_uuid(),r);
 perform pg_temp.check((public.m3_frotas_operar('preview',null,r)->>'novas')::int=0,'Combustível repetido não duplica consumo');
 perform public.m3_chat_direto('enviar','b2000000-0000-4000-8000-000000000003',gen_random_uuid(),'DEMONSTRAÇÃO — mensagem de teste entre setores, sem solicitação real.');
 perform public.m3_solicitacao_colaborar('M3T-REQ','mensagem',gen_random_uuid(),'{"texto":"DEMONSTRAÇÃO — estoque e compras podem acompanhar esta solicitação."}');
end;$fleet$;

-- Visible examples for the intermediate screens, using the same protected transitions.
select set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-000000000001',true);
update public.m3_requisicoes_estoque set payload=payload||jsonb_build_object('data',now(),'solicitante',jsonb_build_object('id',auth.uid(),'nome','Administrador de demonstração','email','m3-hml-1@example.invalid')) where id='M3T-REQ';
update public.m3_solicitacoes_compra set payload=payload||jsonb_build_object('id',id,'projetoId',projeto_id,'projetoNome','Projeto de demonstração A','dataCriacao',created_at,'justificativa','DEMONSTRAÇÃO — processo fictício de compra e pagamento','itens','[{"id":"M3T-G","nome":"Roçadeira de demonstração","qtdComprar":4,"unidade":"un"},{"id":"M3T-SERV","nome":"Serviço de demonstração","qtdComprar":1,"unidade":"un"}]'::jsonb) where id='M3T-SC';
update public.m3_solicitacoes_compra set payload=jsonb_set(payload,'{ordemCompra}',payload->'ordemCompra'||jsonb_build_object('numeroOC',codigo_oc,'dataGeracao',created_at)) where id='M3T-SC';
update public.financeiro_documentos set storage_path='demo/documento-ficticio.pdf',mime='application/pdf' where sc_codigo=(select codigo_sc from public.m3_solicitacoes_compra where id='M3T-SC');
insert into public.financeiro_eventos(sc_codigo,tipo,detalhe,evento_ref) select codigo_sc,'DEMONSTRAÇÃO','Pagamento fictício de R$ 500,00, sem transferência bancária','DEMO-PAGAMENTO' from public.m3_solicitacoes_compra where id='M3T-SC';
update public.m3_solicitacoes_compra sc set payload=payload||jsonb_build_object('financeiro',jsonb_build_object('criado',true,'valor',500,'status','finalizado','fornecedor','Fornecedor de demonstração','formaPagamento','PIX','parcelas',(select jsonb_agg(jsonb_build_object('id','FINP-'||p.id,'supabaseId',p.id,'numero',p.numero,'total',1,'valor',p.valor,'vencimento',p.vencimento,'status','pago','dataPagamento',p.data_pagamento)) from public.financeiro_parcelas p where p.sc_codigo=sc.codigo_sc),'documentos',(select jsonb_agg(jsonb_build_object('id',d.id,'tipo',d.tipo,'nome',d.nome,'mime',d.mime,'storagePath',d.storage_path,'parcelaNumero',1,'data',d.created_at)) from public.financeiro_documentos d where d.sc_codigo=sc.codigo_sc),'historico',jsonb_build_array(jsonb_build_object('tipo','DEMONSTRAÇÃO','detalhe','Pagamento fictício de R$ 500,00, sem transferência bancária','data',now(),'eventoRef','DEMO-PAGAMENTO')))) where id='M3T-SC';
do $examples$ declare n integer;sid text;doc uuid;c jsonb;oc jsonb;p jsonb;a uuid;l uuid;begin
for n in 1..4 loop
 sid:='DEMO-SC-'||n;
 insert into public.m3_requisicoes_estoque(id,projeto_id,solicitante_id,payload) values('DEMO-REQ-'||n,'M3T-A',auth.uid(),jsonb_build_object('id','DEMO-REQ-'||n,'projetoId','M3T-A','status','pendente','data',now(),'solicitante',jsonb_build_object('id',auth.uid(),'nome','Administrador de demonstração'),'justificativa','DEMONSTRAÇÃO — solicitação fictícia de material','itens','[{"id":"M3T-G","nome":"Roçadeira de demonstração","unidade":"un","qtdSolicitada":2}]'::jsonb));
 insert into public.m3_documentos(categoria,entidade_id,tipo_documento,nome,mime,storage_path,created_by) values('cotacao',sid,'cotacao','DEMONSTRAÇÃO — Proposta fictícia.pdf','application/pdf','demo/cotacao-'||n||'.pdf',auth.uid()) returning id into doc;
 c:=jsonb_build_array(jsonb_build_object('id','DEMO-COT-'||n,'docId',doc,'fornecedor','DEMONSTRAÇÃO — Fornecedor fictício','anexoNome','Proposta fictícia.pdf','precos',jsonb_build_object('M3T-G',100),'comercial',jsonb_build_object('referencia','DEMO-'||n,'entrega','5 dias úteis','pagamento','30 dias')));
 oc:=jsonb_build_object('valorTotal',200,'dataGeracao',now(),'itensConsolidados','[{"itemId":"M3T-G","nome":"Roçadeira de demonstração","qtd":2,"unidade":"un","precoUnitario":100,"totalItem":200,"fornecedor":"Fornecedor de demonstração"}]'::jsonb);
 p:=jsonb_build_object('id',sid,'projetoId','M3T-A','projetoNome','Projeto de demonstração A','dataCriacao',now(),'status','aberto','justificativa','DEMONSTRAÇÃO — exemplo fictício para verificar a etapa de compras','itens','[{"id":"M3T-G","nome":"Roçadeira de demonstração","unidade":"un","qtdComprar":2}]'::jsonb,'cotacoes',c,'ordemCompra',oc);
 insert into public.m3_solicitacoes_compra(id,projeto_id,requisicao_origem_id,solicitante_id,status,payload) values(sid,'M3T-A','DEMO-REQ-'||n,auth.uid(),'aberto',p);
 if n>=2 then update public.m3_solicitacoes_compra set status='em_cotacao',payload=jsonb_set(payload,'{status}','"em_cotacao"') where id=sid;end if;
 if n>=3 then update public.m3_solicitacoes_compra set status='oc_gerada',payload=jsonb_set(payload,'{status}','"oc_gerada"') where id=sid;
 update public.m3_solicitacoes_compra set payload=jsonb_set(payload,'{ordemCompra}',payload->'ordemCompra'||jsonb_build_object('numeroOC',codigo_oc)) where id=sid;end if;
 if n>=4 then update public.m3_solicitacoes_compra set status='enviado_financeiro',payload=jsonb_set(payload,'{status}','"enviado_financeiro"') where id=sid;end if;
end loop;
for n in 1..3 loop
 a:=(public.m3_integracao_operar(gen_random_uuid(),'ativo_propor',jsonb_build_object('projeto_id','M3T-A','descricao','DEMONSTRAÇÃO — Equipamento '||n,'tipo_bem','maquina','propriedade','proprio','modelo','Modelo fictício','serie','DEMO-PAT-'||n,'documentacao_pendente',true))->>'id')::uuid;
 perform public.m3_integracao_operar(gen_random_uuid(),'ativo_homologar',jsonb_build_object('id',a,'evidencia','DEMONSTRAÇÃO — conferência fictícia'));
 if n=1 then perform public.m3_integracao_operar(gen_random_uuid(),'ativo_bloquear',jsonb_build_object('id',a,'evidencia','DEMONSTRAÇÃO — manutenção fictícia'));perform public.m3_integracao_operar(gen_random_uuid(),'manutencao_abrir',jsonb_build_object('id',a,'evidencia','DEMONSTRAÇÃO — manutenção em andamento'));
 elsif n=2 then perform public.m3_integracao_operar(gen_random_uuid(),'baixa_solicitar',jsonb_build_object('id',a,'evidencia','DEMONSTRAÇÃO — baixa aguardando pareceres','critico',false));
 else l:=(public.m3_integracao_operar(gen_random_uuid(),'emprestimo_propor',jsonb_build_object('id',a,'destino_id','M3T-B','pagador_id','M3T-B','devolucao_prevista',current_date+7))->>'id')::uuid;
 perform public.m3_integracao_operar(gen_random_uuid(),'emprestimo_aceitar',jsonb_build_object('id',l));perform public.m3_integracao_operar(gen_random_uuid(),'emprestimo_liberar',jsonb_build_object('id',l,'recebedor','Recebedor fictício','evidencia','DEMONSTRAÇÃO — empréstimo em andamento'));end if;
end loop;
perform public.m3_integracao_operar(gen_random_uuid(),'inventario_abrir','{"projeto_id":"M3T-A","titulo":"DEMONSTRAÇÃO — inventário aberto para conferência"}');
end;$examples$;
update public.m3_requisicoes_estoque set status='atendido',payload=payload||jsonb_build_object('status','atendido','dataAtendimento',now()) where exists(select 1 from public.m3_solicitacoes_compra sc where sc.requisicao_origem_id=m3_requisicoes_estoque.id);
insert into public.m3_requisicoes_estoque(id,projeto_id,solicitante_id,payload) values('DEMO-REQ-AVULSO','M3T-A',auth.uid(),jsonb_build_object('id','DEMO-REQ-AVULSO','projetoId','M3T-A','status','pendente','data',now(),'solicitante',jsonb_build_object('id',auth.uid(),'nome','Administrador de demonstração'),'justificativa','DEMONSTRAÇÃO — filtro especial fora dos itens do contrato, apenas para teste','itens','[{"id":"EXTRA-DEMO-FILTRO","nome":"DEMONSTRAÇÃO — filtro especial","unidade":"un","foraContrato":true,"qtdSolicitada":3}]'::jsonb));
select public.m3_solicitacao_colaborar('DEMO-REQ-AVULSO','referencia',gen_random_uuid(),'{"path":"referencias/DEMO-REQ-AVULSO/b2000000-0000-4000-8000-000000000001/demo-referencia.png","item_id":"EXTRA-DEMO-FILTRO","nome":"DEMONSTRAÇÃO — referência de teste.png"}');
insert into public.inv_itens(id,produto,categoria,unidade) values
('DEMO-UNI-CAM-P','Camisa Manga Curta P — DEMONSTRAÇÃO','Uniformes','UN'),
('DEMO-UNI-CAL-M','Calça M — DEMONSTRAÇÃO','Uniformes','UN'),
('DEMO-UNI-BOT-40','Bota N° 40 — DEMONSTRAÇÃO','Uniformes','PAR')
on conflict(id) do nothing;
$demoseed$;
 select jsonb_build_object('testes',(select jsonb_agg(to_jsonb(c)) from pg_temp.checks c),'registros',(select count(*) from public.m3_registros_integrados),'movimentos',(select count(*) from public.inv_movimentacoes),'consumos',(select count(*) from m3_integracao.frota_consumos)) into result;
 drop table pg_temp.checks,pg_temp.contexto;
 else insert into m3_integracao.config(id,ativo) values(true,false);result:=jsonb_build_object('registros',0,'movimentos',0,'consumos',0);end if;
 perform set_config('m3_demo.seeding','false',true);
 perform set_config('request.jwt.claim.sub',uid::text,true);
 insert into m3_demo.eventos(usuario_id,acao,resultado) values(uid,p_acao,result);
 insert into public.m3_validacoes_tecnicas(execucao,ambiente,versao,modulo,cenario,resultado,escopo,evidencia) values('demonstracao-'||gen_random_uuid(),'laboratorio','demonstracao-20261014','Demonstração',p_acao,'aprovado','Operação no laboratório isolado; não movimenta dados reais',result::text);
 return result;
end;$function$;
revoke all on function m3_demo.executar(text) from public,anon,authenticated;
create function public.m3_demo_controlar(p_acao text) returns jsonb language sql security invoker set search_path='' as $$select m3_demo.executar(p_acao)$$;
revoke all on function public.m3_demo_controlar(text) from public,anon;grant execute on function public.m3_demo_controlar(text) to authenticated;
grant usage on schema m3_demo to authenticated;grant execute on function m3_demo.executar(text) to authenticated;

