-- M3 Compras: production project ugbmbvqcvthgboucqtcz, authorized 2026-10-20.
-- No data conversion. Activate only after the matching frontend is verified.
begin;
set local lock_timeout='5s';
set local statement_timeout='30s';
do $guard$begin
 if exists(select 1 from information_schema.columns where table_schema='m3_integracao' and table_name='ordens_fornecedor' and column_name='processo_manual') then raise exception 'Migração já instalada';end if;
 if md5(pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure))<>'e69756d93d14d42a0fa1b6b475a7f1b2' then raise exception 'Função comando mudou desde o backup; operação abortada';end if;
 if md5(pg_get_functiondef('m3_integracao.oc_arquivo_acesso(text,boolean)'::regprocedure))<>'3a6d7e5efe3f2ac0331c41c56f55ef42' then raise exception 'Função oc_arquivo_acesso mudou desde o backup; operação abortada';end if;
 if md5(pg_get_functiondef('m3_integracao.oc_comando(uuid,text,jsonb)'::regprocedure))<>'3b39cf9e9f72bde3a8013c5a5596db46' then raise exception 'Função oc_comando mudou desde o backup; operação abortada';end if;
 if md5(pg_get_functiondef('m3_integracao.oc_documento_pode_ler(text,text)'::regprocedure))<>'626a7aefa75a995f8380f5291a0f5b6f' then raise exception 'Função oc_documento_pode_ler mudou desde o backup; operação abortada';end if;
 if md5(pg_get_functiondef('m3_integracao.oc_planejar(text,text,jsonb)'::regprocedure))<>'8b0490868b6f2e8852b7acaa527f4336' then raise exception 'Função oc_planejar mudou desde o backup; operação abortada';end if;
 if md5(pg_get_functiondef('m3_integracao.oc_proteger_operacao()'::regprocedure))<>'15660866ebe0820116be3515159fcd80' then raise exception 'Função oc_proteger_operacao mudou desde o backup; operação abortada';end if;
end;$guard$;
-- Production destination authorized 2026-10-20. Existing OCs retain their flow.
-- Keep issuance on the existing flow until the matching frontend is verified.
alter table m3_integracao.config add column compras_manual_ativo boolean not null default false;
alter table m3_integracao.ordens_fornecedor
 add column processo_manual boolean not null default false,
 add column etapa_compra text,
 add column forma_pagamento text,
 add column exige_antecipacao boolean,
 add column antecipacao_centavos bigint not null default 0,
 add column referencia_fornecedor text,
 add column boleto_pendente boolean not null default false,
 add column previsao_entrega date,
 add column responsavel_entrega text,
 add column solicitacao_pagamento_em timestamptz,
 add column entrega_concluida_em timestamptz;
alter table m3_integracao.ordens_fornecedor drop constraint ordens_fornecedor_status_check;
alter table m3_integracao.ordens_fornecedor add constraint ordens_fornecedor_status_check
 check(status in ('aguardando_aprovacao','recusada','aprovada','finalizada','alteracoes_solicitadas','reprovada'));
alter table m3_integracao.ordens_fornecedor drop constraint ordens_fornecedor_check;
alter table m3_integracao.ordens_fornecedor add constraint ordens_fornecedor_check check(
 0<=realizado_centavos and realizado_centavos<=total_centavos and 0<=pago_centavos and pago_centavos<=total_centavos
 and antecipacao_centavos between 0 and total_centavos
 and (pago_centavos<=realizado_centavos or (processo_manual and exige_antecipacao is true and pago_centavos<=greatest(realizado_centavos,antecipacao_centavos))));
alter table m3_integracao.ordens_fornecedor add constraint ordens_fornecedor_etapa_check check(
 (not processo_manual and etapa_compra is null) or
 (processo_manual and etapa_compra is not null and etapa_compra in ('cotacao','aprovacao','compra','solicitacao_pagamento','entrega','concluida')));
alter table m3_integracao.ordens_fornecedor add constraint ordens_fornecedor_antecipacao_check check(
 (exige_antecipacao is true and antecipacao_centavos>0) or (exige_antecipacao is not true and antecipacao_centavos=0));
alter table m3_integracao.oc_documentos drop constraint oc_documentos_tipo_check;
alter table m3_integracao.oc_documentos add constraint oc_documentos_tipo_check check(tipo in ('recebimento','pagamento','nf','boleto','orcamento'));

-- Internal helper: called only after the authenticated command's authorization,
-- OC row lock and idempotency check. Never exposed as an RPC.
create function m3_integracao.oc_manual_mutar(acao text,p jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare o m3_integracao.ordens_fornecedor;it jsonb;linha jsonb;linhas jsonb:='[]';v bigint;total bigint:=0;docid uuid;ante bigint;
begin
 select * into o from m3_integracao.ordens_fornecedor where id=(p->>'oc_id')::uuid for update;
 if acao='oc_ajustes' then
  perform m3_integracao.exigir(o.processo_manual and o.status='aguardando_aprovacao','Ajustes exigem OC pendente na Diretoria');
  perform m3_integracao.exigir(length(trim(p->>'motivo')) between 5 and 2000,'Informe o motivo dos ajustes');
  update m3_integracao.ordens_fornecedor set status='alteracoes_solicitadas',etapa_compra='cotacao',atualizado_em=now() where id=o.id;
 elsif acao='oc_revisar' then
  perform m3_integracao.exigir(o.processo_manual and o.status in ('alteracoes_solicitadas','reprovada'),'Revise somente OCs devolvidas pela Diretoria');
  perform m3_integracao.exigir(length(trim(p->>'motivo')) between 5 and 2000,'Justifique a revisão');
  docid:=(p->>'documento_id')::uuid;
  perform m3_integracao.exigir(exists(select 1 from m3_integracao.oc_documentos where id=docid and oc_id=o.id and tipo='orcamento'),'Anexe o orçamento revisado desta OC');
  perform m3_integracao.exigir(jsonb_typeof(p->'itens')='array' and jsonb_array_length(p->'itens')=jsonb_array_length(o.itens)
   and (select count(distinct x->>'item_id') from jsonb_array_elements(p->'itens')x)=jsonb_array_length(o.itens),'Revise cada item uma única vez');
  for it in select value from jsonb_array_elements(o.itens) loop
   select x into linha from jsonb_array_elements(p->'itens')x where x->>'item_id'=it->>'item_id';
   perform m3_integracao.exigir(found,'Não altere os itens da solicitação original');v:=m3_integracao.centavos(linha->'unitario_centavos');
   perform m3_integracao.exigir(v>0 and v<=100000000000,'Informe preço unitário válido');
   ante:=round((it->>'quantidade')::numeric*v)::bigint;total:=total+ante;
   linhas:=linhas||jsonb_build_array(it||jsonb_build_object('unitario_centavos',v,'total_centavos',ante,'documento_revisao_id',docid));
  end loop;
  perform m3_integracao.exigir(total>0 and total<=9007199254740991,'Total da revisão inválido');
  update m3_integracao.ordens_fornecedor set itens=linhas,total_centavos=total,status='aguardando_aprovacao',etapa_compra='aprovacao',atualizado_em=now() where id=o.id;
 elsif acao='oc_formalizar' then
  perform m3_integracao.exigir(o.status='aprovada' and (not o.processo_manual or o.etapa_compra='compra'),'Formalize a compra aprovada antes da solicitação de pagamento');
  perform m3_integracao.exigir(length(trim(p->>'referencia_fornecedor')) between 1 and 200 and length(trim(p->>'forma_pagamento')) between 1 and 100,'Informe confirmação do fornecedor e forma de pagamento');
  perform m3_integracao.exigir(jsonb_typeof(p->'exige_antecipacao')='boolean','Informe se o fornecedor exige antecipação');
  ante:=m3_integracao.centavos(p->'antecipacao_centavos');
  perform m3_integracao.exigir(((p->>'exige_antecipacao')::boolean and ante between 1 and o.total_centavos) or (not (p->>'exige_antecipacao')::boolean and ante=0),'Informe o valor exigido para liberar o envio');
  perform m3_integracao.exigir(nullif(trim(p->>'responsavel_entrega'),'') is not null and length(trim(p->>'responsavel_entrega'))<=200 and nullif(p->>'previsao_entrega','') is not null,'Informe previsão e responsável pela entrega');
  update m3_integracao.ordens_fornecedor set processo_manual=true,etapa_compra='solicitacao_pagamento',forma_pagamento=trim(p->>'forma_pagamento'),
   referencia_fornecedor=trim(p->>'referencia_fornecedor'),exige_antecipacao=(p->>'exige_antecipacao')::boolean,antecipacao_centavos=ante,
   boleto_pendente=lower(trim(p->>'forma_pagamento'))='boleto' and not exists(select 1 from m3_integracao.oc_documentos where oc_id=o.id and tipo='boleto'),
   previsao_entrega=(p->>'previsao_entrega')::date,responsavel_entrega=trim(p->>'responsavel_entrega'),atualizado_em=now() where id=o.id;
 elsif acao='oc_solicitar_pagamento' then
  perform m3_integracao.exigir(o.processo_manual and o.status='aprovada' and o.etapa_compra='solicitacao_pagamento' and o.solicitacao_pagamento_em is null,'Formalize a compra antes de solicitar pagamento');
  update m3_integracao.ordens_fornecedor set solicitacao_pagamento_em=now(),etapa_compra=case when not o.exige_antecipacao or o.pago_centavos>=o.antecipacao_centavos then 'entrega' else 'solicitacao_pagamento' end,atualizado_em=now() where id=o.id;
 elsif acao='oc_acompanhar' then
  perform m3_integracao.exigir(o.processo_manual and o.status='aprovada' and o.entrega_concluida_em is null and o.etapa_compra in ('entrega','solicitacao_pagamento'),'Entrega não está em acompanhamento');
  perform m3_integracao.exigir(length(trim(p->>'responsavel_entrega')) between 1 and 200 and nullif(p->>'previsao_entrega','') is not null and length(trim(p->>'motivo')) between 5 and 2000,'Informe responsável, previsão e motivo da atualização');
  update m3_integracao.ordens_fornecedor set previsao_entrega=(p->>'previsao_entrega')::date,responsavel_entrega=trim(p->>'responsavel_entrega'),atualizado_em=now() where id=o.id;
 elsif acao='oc_concluir_entrega' then
  perform m3_integracao.exigir(o.processo_manual and o.status='aprovada' and o.etapa_compra='entrega' and o.realizado_centavos=o.total_centavos,'Conclua a entrega somente após recebimento integral conferido');
  perform m3_integracao.exigir(length(trim(p->>'motivo')) between 5 and 2000,'Registre a conclusão da conferência');
  update m3_integracao.ordens_fornecedor set etapa_compra='concluida',entrega_concluida_em=now(),atualizado_em=now() where id=o.id;
 else raise exception 'Ação do manual não reconhecida';end if;
 return jsonb_build_object('oc_id',o.id,'acao',acao);
end;$$;
revoke all on function m3_integracao.oc_manual_mutar(text,jsonb) from public,anon,authenticated;

create or replace function m3_integracao.oc_comando(k uuid,acao text,p jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
#variable_conflict use_column
<<oc_ctx>>
declare o m3_integracao.ordens_fornecedor;sc public.m3_solicitacoes_compra;anterior m3_integracao.requisicoes;plano jsonb;grupo jsonb;linha jsonb;it jsonb;resp jsonb;antes jsonb;docs jsonb;rid uuid;op public.m3_registros_integrados;doc m3_integracao.oc_documentos;cod record;
 ids text[]:='{}';q numeric;ja numeric;valor bigint:=0;v bigint;central text;tipo text;inv text;unit integer;aid uuid;docid uuid;assinatura text;mes date;
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and (select ativo from m3_integracao.config),'Autenticação e integração ativas necessárias');
 if acao='oc_listar' then
  return jsonb_build_object('ordens',(select coalesce(jsonb_agg(to_jsonb(x)||jsonb_build_object('codigo_sc',s.codigo_sc,'projeto_nome',c.nome,'recebimentos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.criado_em),'[]') from m3_integracao.oc_recebimentos r where r.oc_id=x.id),'pagamentos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.criado_em),'[]') from m3_integracao.oc_pagamentos r where r.oc_id=x.id),'documentos',(select coalesce(jsonb_agg(to_jsonb(d) order by d.criado_em),'[]') from m3_integracao.oc_documentos d where d.oc_id=x.id and m3_integracao.oc_documento_pode_ler(x.projeto_id,d.tipo)),'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.criado_em),'[]') from m3_integracao.oc_eventos e where e.oc_id=x.id and m3_integracao.setor(array['compras','diretoria','financeiro']))) order by x.criado_em desc),'[]') from m3_integracao.ordens_fornecedor x join public.m3_solicitacoes_compra s on s.id=x.sc_id join public.gdc_centros_custo c on c.id=x.projeto_id where m3_integracao.oc_ler(x.projeto_id)),
  'catalogo',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',produto,'unidade',unidade,'categoria',categoria) order by produto),'[]') from public.inv_itens where m3_integracao.setor(array['estoque','financeiro','compras'])));
 end if;
 perform m3_integracao.exigir(jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Parâmetros inválidos');
 if acao in ('oc_previa','oc_emitir') then
  select * into sc from public.m3_solicitacoes_compra where id=p->>'sc_id' for update;perform m3_integracao.exigir(found,'SC não encontrada');
  perform m3_integracao.oc_autorizar(sc.projeto_id,'compras_cotacoes','editar',array['compras']);
 else
  select * into o from m3_integracao.ordens_fornecedor where id=(p->>'oc_id')::uuid for update;perform m3_integracao.exigir(found and m3_integracao.oc_ler(o.projeto_id),'OC sem acesso');
  if acao in ('oc_aprovar','oc_recusar','oc_ajustes') then perform m3_integracao.oc_autorizar(o.projeto_id,'diretoria_pendentes','editar',array['diretoria']);
  elsif acao in ('oc_reenviar','oc_revisar','oc_formalizar','oc_solicitar_pagamento','oc_acompanhar','oc_concluir_entrega') then perform m3_integracao.oc_autorizar(o.projeto_id,'compras_cotacoes','editar',array['compras']);
  elsif acao='oc_receber' then
   if coalesce(p->>'modalidade','material')='servico' then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
   else perform m3_integracao.oc_autorizar(o.projeto_id,'inventario','inserir',array['estoque']);end if;
  elsif acao in ('oc_pagar','oc_finalizar') then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
  elsif acao='oc_documento' then
   if p->>'tipo'='orcamento' or (p->>'tipo'='boleto' and m3_integracao.setor(array['compras'])) then perform m3_integracao.oc_autorizar(o.projeto_id,'compras_cotacoes','editar',array['compras']);
   elsif p->>'tipo' in ('pagamento','boleto') then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
   elsif m3_integracao.setor(array['estoque']) then perform m3_integracao.oc_autorizar(o.projeto_id,'inventario','inserir',array['estoque']);
   else perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);end if;
  else raise exception 'Ação de OC não reconhecida';end if;
 end if;
 if acao='oc_previa' then return m3_integracao.oc_planejar(sc.id,p->>'criterio',p->'escolhas');end if;
 perform m3_integracao.exigir(k is not null and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Chave e perfil de escrita necessários');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||k::text,0));select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=k;
 if found then perform m3_integracao.exigir(anterior.acao=acao and anterior.parametros=p,'Chave reutilizada com outros dados');return anterior.resultado;end if;
 perform set_config('m3.acao',acao,true);perform set_config('m3.evidencia',coalesce(p->>'motivo','Operação da OC'),true);antes:=to_jsonb(o);
 if acao in ('oc_ajustes','oc_revisar','oc_formalizar','oc_solicitar_pagamento','oc_acompanhar','oc_concluir_entrega') then
  resp:=m3_integracao.oc_manual_mutar(acao,p);
 elsif acao='oc_emitir' then
  perform m3_integracao.exigir(p->>'assinatura'~'^[a-f0-9]{32}$','Confira a prévia antes de emitir');
  -- A lock on the SC serializes all issuances, including different idempotency keys.
  if exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id) then
   perform m3_integracao.exigir(not exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id and assinatura_origem<>p->>'assinatura'),'A SC mudou ou possui emissão anterior diferente');
   perform m3_integracao.exigir(not exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id and criterio<>p->>'criterio'),'Já foram emitidas OCs com outro critério. Consulte as OCs da SC');
   if p->>'criterio' in ('manual_item','preco_global') then
    perform m3_integracao.exigir(jsonb_typeof(p->'escolhas')='array' and not exists(select 1 from m3_integracao.ordens_fornecedor z cross join lateral jsonb_array_elements(z.itens)i where z.sc_id=sc.id and (select x->>'cotacao_id' from jsonb_array_elements(p->'escolhas')x where x->>'item_id'=i->>'item_id') is distinct from i->>'cotacao_id'),'Já foram emitidas OCs com outra seleção. Atualize e consulte a emissão anterior');
   end if;
   resp:=jsonb_build_object('sc_id',sc.id,'ja_emitida',true,'ordens',(select jsonb_agg(jsonb_build_object('id',id,'codigo',codigo)) from m3_integracao.ordens_fornecedor where sc_id=sc.id));
  else
   plano:=m3_integracao.oc_planejar(sc.id,p->>'criterio',p->'escolhas');perform m3_integracao.exigir(plano->>'assinatura'=p->>'assinatura','As cotações mudaram. Confira uma nova prévia');docs:='[]';
   for grupo in select value from jsonb_array_elements(plano->'grupos') loop
    select * into cod from private.m3_reservar_codigo(sc.projeto_id,'OC');
    insert into m3_integracao.ordens_fornecedor(sc_id,projeto_id,codigo,fornecedor,fornecedor_chave,criterio,itens,total_centavos,assinatura_origem,criado_por,processo_manual,etapa_compra)
    values(sc.id,sc.projeto_id,cod.codigo,grupo->>'fornecedor',grupo->>'fornecedor_chave',p->>'criterio',grupo->'itens',(grupo->>'total_centavos')::bigint,plano->>'assinatura',auth.uid(),(select compras_manual_ativo from m3_integracao.config),case when (select compras_manual_ativo from m3_integracao.config) then 'aprovacao' end) returning * into o;
    insert into m3_integracao.oc_eventos(oc_id,acao,depois,motivo,autor_id) values(o.id,'emitida',to_jsonb(o),'OC emitida a partir das propostas selecionadas',auth.uid());docs:=docs||jsonb_build_array(jsonb_build_object('id',o.id,'codigo',o.codigo));
   end loop;
   resp:=jsonb_build_object('sc_id',sc.id,'ordens',docs);
  end if;
 elsif acao='oc_documento' then
  perform m3_integracao.exigir(((o.status='aprovada' and p->>'tipo' in ('recebimento','pagamento','nf','boleto')) or (o.status in ('alteracoes_solicitadas','reprovada') and p->>'tipo'='orcamento')),'Anexo exige OC aprovada e tipo válido');
  perform m3_integracao.exigir(p->>'hash'~'^[a-f0-9]{64}$' and p->>'path'=o.id::text||'/'||(p->>'tipo')||'/'||auth.uid()::text||'/'||(p->>'hash')||'.'||(p->>'ext') and p->>'ext' in ('pdf','jpg','png') and length(p->>'nome') between 1 and 200,'Documento inválido');
  perform m3_integracao.exigir(exists(select 1 from storage.objects where bucket_id='m3-ordens-compra' and name=p->>'path' and (metadata->>'size')::bigint between 1 and 10485760 and metadata->>'mimetype' in ('application/pdf','image/jpeg','image/png')),'Arquivo privado não encontrado ou inválido');
  if p->>'tipo'='pagamento' then perform m3_integracao.exigir(not exists(select 1 from m3_integracao.oc_documentos d where d.tipo='pagamento' and d.hash=p->>'hash' and d.oc_id<>o.id),'Este comprovante já foi vinculado a outra OC');end if;
  insert into m3_integracao.oc_documentos(oc_id,tipo,nome,path,hash,autor_id) values(o.id,p->>'tipo',p->>'nome',p->>'path',p->>'hash',auth.uid()) on conflict(oc_id,tipo,hash) do nothing;
  select id into docid from m3_integracao.oc_documentos where oc_id=o.id and tipo=p->>'tipo' and hash=p->>'hash';
  if p->>'tipo'='boleto' then update m3_integracao.ordens_fornecedor set boleto_pendente=false,atualizado_em=now() where id=o.id;end if;resp:=jsonb_build_object('oc_id',o.id,'documento_id',docid);
 elsif acao in ('oc_aprovar','oc_recusar','oc_reenviar') then
  perform m3_integracao.exigir(length(trim(p->>'motivo')) between 5 and 2000,'Registre uma observação de 5 a 2.000 caracteres');
  if acao='oc_reenviar' then perform m3_integracao.exigir(o.status='recusada' and not o.processo_manual,'Somente OC recusada do fluxo anterior pode ser reenviada');update m3_integracao.ordens_fornecedor set status='aguardando_aprovacao',atualizado_em=now() where id=o.id;
  else perform m3_integracao.exigir(o.status='aguardando_aprovacao','Esta OC já recebeu decisão');
   if acao='oc_aprovar' and o.processo_manual then
    perform m3_integracao.exigir(p->'conferido_contrato'='true'::jsonb and p->'conferido_precos'='true'::jsonb,'Confirme análise do contrato e dos preços');
    perform m3_integracao.exigir(o.total_centavos>0 and not exists(
     select 1 from jsonb_array_elements(o.itens)x where
      case when x->>'documento_revisao_id' is not null then not exists(select 1 from m3_integracao.oc_documentos d join storage.objects z on z.bucket_id='m3-ordens-compra' and z.name=d.path where d.id::text=x->>'documento_revisao_id' and d.oc_id=o.id and d.tipo='orcamento' and (z.metadata->>'size')::bigint between 1 and 10485760)
      else not exists(select 1 from public.m3_documentos d join storage.objects z on z.bucket_id='m3-documentos' and z.name=d.storage_path where d.id::text=x->>'documento_proposta_id' and d.categoria='cotacao' and d.entidade_id=o.sc_id||'::'||(x->>'cotacao_id') and (z.metadata->>'size')::bigint between 1 and 10485760) end),'Aprovação exige valor e orçamento anexado para todos os itens');
   end if;update m3_integracao.ordens_fornecedor set status=case when acao='oc_aprovar' then 'aprovada' when o.processo_manual then 'reprovada' else 'recusada' end,etapa_compra=case when o.processo_manual then case when acao='oc_aprovar' then 'compra' else 'cotacao' end else o.etapa_compra end,atualizado_em=now() where id=o.id;
   if acao='oc_aprovar' then
    rid:=m3_integracao.criar('operacao',o.projeto_id,'comprometida',jsonb_build_object('oc_independente_id',o.id,'sc_id',o.sc_id,'sc_codigo',(select codigo_sc from public.m3_solicitacoes_compra where id=o.sc_id),'oc_codigo',o.codigo,'natureza','pendente_classificacao','comprometido',o.total_centavos,'realizado',0,'pago',0,'periodo',date_trunc('month',now())::date),null,'OC-FORNECEDOR:'||o.id);
   end if;
  end if;resp:=jsonb_build_object('oc_id',o.id,'acao',acao);
 elsif acao='oc_receber' then
  perform m3_integracao.exigir(not o.processo_manual or o.etapa_compra='entrega','Aguarde formalização e liberação do envio antes do recebimento');
  perform m3_integracao.exigir(o.status='aprovada' and length(trim(p->>'responsavel')) between 2 and 200 and length(trim(p->>'nota_numero')) between 1 and 100 and jsonb_typeof(p->'itens')='array' and jsonb_array_length(p->'itens') between 1 and 100,'OC, responsável, nota e linhas obrigatórios');
  docid:=(p->>'documento_id')::uuid;select * into doc from m3_integracao.oc_documentos where id=docid;
  perform m3_integracao.exigir(found and doc.oc_id=o.id and doc.tipo in ('recebimento','nf'),'Vincule o comprovante desta OC');
  assinatura:=md5(jsonb_build_array(p->>'nota_numero',doc.hash,(select jsonb_agg(x order by x->>'item_id') from jsonb_array_elements(p->'itens')x))::text);
  select id into rid from m3_integracao.oc_recebimentos where oc_id=o.id and oc_recebimentos.assinatura=oc_ctx.assinatura;
  if not found then
   rid:=gen_random_uuid();select centro_estoque_id into central from m3_integracao.config;
   perform m3_integracao.exigir(exists(select 1 from public.inv_centros_custo where id=central and ativo),'Configure o almoxarifado central');
   for linha in select value from jsonb_array_elements(p->'itens') loop
    perform m3_integracao.exigir(not (linha->>'item_id')=any(ids),'Item repetido');ids:=array_append(ids,linha->>'item_id');select x into it from jsonb_array_elements(o.itens)x where x->>'item_id'=linha->>'item_id';perform m3_integracao.exigir(found,'Item não pertence à OC');q:=(linha->>'quantidade')::numeric;
    select coalesce(sum((x->>'quantidade')::numeric),0) into ja from m3_integracao.oc_recebimentos r cross join lateral jsonb_array_elements(r.itens)x where r.oc_id=o.id and x->>'item_id'=linha->>'item_id';
    perform m3_integracao.exigir(q>0 and q=round(q,3) and ja+q<=(it->>'quantidade')::numeric,'Recebimento ultrapassa o aprovado');
    tipo:=linha->>'classificacao';inv:=linha->>'inventario_id';
    perform m3_integracao.exigir(tipo in ('estoque','patrimonio','servico') and (tipo='servico')=(coalesce(p->>'modalidade','material')='servico'),'Use o recebimento físico para materiais e a validação para serviços');
    if tipo<>'servico' then
     perform m3_integracao.exigir(exists(select 1 from public.inv_itens where id=inv and upper(trim(unidade))=upper(trim(it->>'unidade'))),'Item do inventário ou unidade incompatível');
     perform 1 from public.inv_itens where id=inv for update;
     insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por) values('OCF:'||rid||':'||(linha->>'item_id'),inv,central,'entrada',q,(it->>'unitario_centavos')::numeric/100,current_date,p->>'responsavel');
     if tipo='patrimonio' then
      perform m3_integracao.exigir(q=trunc(q) and q<=100 and linha->>'tipo_bem' in ('maquina','veiculo'),'Identifique cada bem patrimonial');
      for unit in 1..q::integer loop
       aid:=m3_integracao.criar('ativo',o.projeto_id,'disponivel',jsonb_build_object('descricao',it->>'nome','tipo_bem',linha->>'tipo_bem','propriedade','proprio','valor_centavos',(it->>'unitario_centavos')::bigint,'pagador_id',o.projeto_id,'local_tipo','central','documentacao_pendente',true,'oc_id',o.id,'recebimento_oc_id',rid,'origem_cadastro','compra_recebida','inventario_item_id',inv),null,'UNIDADE-OCF:'||rid||':'||(linha->>'item_id')||':'||unit);
       update public.m3_registros_integrados set codigo=m3_integracao.codigo('PAT'),codigo_frota=case when linha->>'tipo_bem'='veiculo' then m3_integracao.codigo('FRT') end where id=aid;
      end loop;
     end if;
    end if;
    valor:=valor+round((ja+q)*(it->>'unitario_centavos')::numeric)::bigint-round(ja*(it->>'unitario_centavos')::numeric)::bigint;
   end loop;
   perform m3_integracao.exigir(valor>0 and o.realizado_centavos+valor<=o.total_centavos,'Valor excede o compromisso da OC');
   insert into m3_integracao.oc_recebimentos(id,oc_id,itens,nota_numero,responsavel,comprovante_id,valor_centavos,assinatura,autor_id) values(rid,o.id,p->'itens',trim(p->>'nota_numero'),trim(p->>'responsavel'),docid,valor,assinatura,auth.uid());
   update m3_integracao.ordens_fornecedor set realizado_centavos=realizado_centavos+valor,atualizado_em=now() where id=o.id;
  end if;resp:=jsonb_build_object('oc_id',o.id,'recebimento_id',rid);
 elsif acao='oc_pagar' then
  perform m3_integracao.exigir(o.status='aprovada','Pagamento exige OC aprovada');
  perform m3_integracao.exigir(not o.processo_manual or o.solicitacao_pagamento_em is not null,'Compras deve encaminhar a solicitação ao Financeiro');v:=m3_integracao.centavos(p->'valor_centavos');docid:=(p->>'documento_id')::uuid;
  perform m3_integracao.exigir(v>0 and o.pago_centavos+v<=case when o.processo_manual and o.exige_antecipacao then greatest(o.realizado_centavos,o.antecipacao_centavos) else o.realizado_centavos end and (p->>'data_pagamento')::date<=current_date,'Valor excede o recebido ou o adiantamento autorizado; data não pode ser futura');
  perform m3_integracao.exigir(exists(select 1 from m3_integracao.oc_documentos where id=docid and oc_id=o.id and tipo='pagamento'),'Comprovante de pagamento deve corresponder a esta OC');
  perform m3_integracao.exigir(not exists(select 1 from m3_integracao.oc_pagamentos where oc_id=o.id and comprovante_id=docid),'Este comprovante já foi utilizado nesta OC');
  insert into m3_integracao.oc_pagamentos(oc_id,valor_centavos,data_pagamento,comprovante_id,autor_id) values(o.id,v,(p->>'data_pagamento')::date,docid,auth.uid());
  update m3_integracao.ordens_fornecedor set pago_centavos=pago_centavos+v,etapa_compra=case when o.processo_manual and o.etapa_compra='solicitacao_pagamento' and o.pago_centavos+v>=o.antecipacao_centavos then 'entrega' else etapa_compra end,atualizado_em=now() where id=o.id;resp:=jsonb_build_object('oc_id',o.id,'pago_centavos',o.pago_centavos+v);
 elsif acao='oc_finalizar' then
  perform m3_integracao.exigir(not o.processo_manual or o.entrega_concluida_em is not null,'Conclua a entrega antes do encerramento financeiro');
  perform m3_integracao.exigir(o.status='aprovada' and o.realizado_centavos=o.total_centavos and o.pago_centavos=o.total_centavos and exists(select 1 from m3_integracao.oc_pagamentos where oc_id=o.id),'Finalização exige recebimento e pagamento integral com comprovante da OC');
  update m3_integracao.ordens_fornecedor set status='finalizada',atualizado_em=now() where id=o.id;resp:=jsonb_build_object('oc_id',o.id,'status','finalizada');
 end if;
 if acao not in ('oc_emitir','oc_documento') then
  select * into o from m3_integracao.ordens_fornecedor where id=o.id;
  if o.status in ('aprovada','finalizada') then
   select * into op from public.m3_registros_integrados where referencia='OC-FORNECEDOR:'||o.id for update;perform m3_integracao.exigir(found,'Compromisso financeiro não encontrado');
   perform set_config('m3.oc_integridade','on',true);perform m3_integracao.alterar(op.id,op.status,op.dados||jsonb_build_object('comprometido',o.total_centavos,'realizado',o.realizado_centavos,'pago',o.pago_centavos,'adiantamento_pendente_centavos',greatest(o.pago_centavos-o.realizado_centavos,0)));perform set_config('m3.oc_integridade','off',true);
  end if;
  insert into m3_integracao.oc_eventos(oc_id,acao,antes,depois,motivo,autor_id) values(o.id,acao,antes,to_jsonb(o),coalesce(p->>'motivo',p->>'responsavel','Operação da OC'),auth.uid());
 end if;
 insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia) values(coalesce(o.projeto_id,sc.projeto_id),auth.uid(),acao,resp,coalesce(p->>'motivo','Operação transacional da OC'));
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),k,acao,p,resp);return resp;
end;$$;
revoke all on function m3_integracao.oc_comando(uuid,text,jsonb) from public,anon,authenticated;


create or replace function m3_integracao.oc_arquivo_acesso(path text,escrever boolean) returns boolean language plpgsql stable security definer set search_path='' as $$
declare o m3_integracao.ordens_fornecedor;tipo text:=split_part(path,'/',2);
begin
 if split_part(path,'/',1)!~'^[a-f0-9-]{36}$' then return false;end if;
 select * into o from m3_integracao.ordens_fornecedor where id::text=split_part(path,'/',1);
 if not found or not m3_integracao.oc_ler(o.projeto_id) then return false;end if;
 if not escrever then return m3_integracao.oc_documento_pode_ler(o.projeto_id,tipo);end if;
 return ((o.status='aprovada' and tipo in ('pagamento','recebimento','nf','boleto')) or (o.status in ('alteracoes_solicitadas','reprovada') and tipo='orcamento')) and split_part(path,'/',3)=auth.uid()::text and split_part(path,'/',4)~'^[a-f0-9]{64}\.(pdf|jpg|png)$'
 and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta')
 and case when tipo='orcamento' then m3_integracao.setor(array['compras']) and private.usuario_tem_permissao('compras_cotacoes','editar')
 when tipo='boleto' then (m3_integracao.setor(array['compras']) and private.usuario_tem_permissao('compras_cotacoes','editar')) or (m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','editar'))
 when tipo='pagamento' then m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','editar')
 when tipo in ('recebimento','nf') then (m3_integracao.setor(array['estoque']) and private.usuario_tem_permissao('inventario','inserir')) or (m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','editar')) else false end;
end;$$;
revoke all on function m3_integracao.oc_arquivo_acesso(text,boolean) from public,anon;grant execute on function m3_integracao.oc_arquivo_acesso(text,boolean) to authenticated;


revoke all on function m3_integracao.oc_arquivo_acesso(text,boolean) from public,anon;
grant execute on function m3_integracao.oc_arquivo_acesso(text,boolean) to authenticated;
create or replace function m3_integracao.oc_documento_pode_ler(proj text,tipo text) returns boolean language sql stable security definer set search_path='' as $$
select m3_integracao.oc_ler(proj) and tipo in ('recebimento','nf','pagamento','boleto','orcamento') and (tipo not in ('pagamento','boleto') or m3_integracao.setor(array['financeiro','diretoria']) or (m3_integracao.setor(array['compras']) and private.usuario_tem_permissao('compras_envio','visualizar')));
$$;
revoke all on function m3_integracao.oc_documento_pode_ler(text,text) from public,anon,authenticated;


-- Preserve the live router body, including modules introduced after this change.
do $patch$
declare original text:=pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure);
anchor text:=' if p_acao in (''oc_listar'',''oc_previa'',''oc_emitir'',''oc_aprovar'',''oc_recusar'',''oc_reenviar'',''oc_receber'',''oc_pagar'',''oc_finalizar'',''oc_documento'') then return m3_integracao.oc_comando(p_chave,p_acao,p);end if;';
begin
 if position(anchor in original)=0 then raise exception 'Roteador divergente: revisar antes de aplicar';end if;
 execute replace(original,anchor,' if p_acao in (''oc_ajustes'',''oc_revisar'',''oc_formalizar'',''oc_solicitar_pagamento'',''oc_acompanhar'',''oc_concluir_entrega'') then return m3_integracao.oc_comando(p_chave,p_acao,p);end if;'||chr(10)||anchor);
end;$patch$;

notify pgrst, 'reload schema';
commit;