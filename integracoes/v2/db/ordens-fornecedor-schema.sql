-- Additive OC model. Existing SCs, OCs and financial tables are not converted.
create table m3_integracao.ordens_fornecedor(
 id uuid primary key default gen_random_uuid(),sc_id text not null references public.m3_solicitacoes_compra(id) on delete restrict,
 projeto_id text not null references public.gdc_centros_custo(id),codigo text not null unique,fornecedor text not null,fornecedor_chave text not null,
 criterio text not null check(criterio in ('menor_preco','preco_global','manual_item')),itens jsonb not null,
 total_centavos bigint not null check(total_centavos>0),realizado_centavos bigint not null default 0,pago_centavos bigint not null default 0,
 status text not null default 'aguardando_aprovacao' check(status in ('aguardando_aprovacao','recusada','aprovada','finalizada')),
 assinatura_origem text not null,criado_por uuid not null references public.perfis(id),criado_em timestamptz not null default now(),atualizado_em timestamptz not null default now(),
 unique(sc_id,fornecedor_chave),check(0<=pago_centavos and pago_centavos<=realizado_centavos and realizado_centavos<=total_centavos)
);
create index ordens_fornecedor_projeto on m3_integracao.ordens_fornecedor(projeto_id,status);
create table m3_integracao.oc_documentos(
 id uuid primary key default gen_random_uuid(),oc_id uuid not null references m3_integracao.ordens_fornecedor(id),
 tipo text not null check(tipo in ('recebimento','pagamento','nf')),nome text not null,path text not null unique,hash text not null,
 autor_id uuid not null references public.perfis(id),criado_em timestamptz not null default now(),unique(oc_id,tipo,hash)
);
create index oc_documentos_ordem on m3_integracao.oc_documentos(oc_id);
create table m3_integracao.oc_recebimentos(
 id uuid primary key default gen_random_uuid(),oc_id uuid not null references m3_integracao.ordens_fornecedor(id),itens jsonb not null,
 nota_numero text not null,responsavel text not null,comprovante_id uuid not null references m3_integracao.oc_documentos(id),
 valor_centavos bigint not null check(valor_centavos>0),assinatura text not null,autor_id uuid not null references public.perfis(id),criado_em timestamptz not null default now(),unique(oc_id,assinatura)
);
create index oc_recebimentos_ordem on m3_integracao.oc_recebimentos(oc_id);
create table m3_integracao.oc_pagamentos(
 id uuid primary key default gen_random_uuid(),oc_id uuid not null references m3_integracao.ordens_fornecedor(id),valor_centavos bigint not null check(valor_centavos>0),
 data_pagamento date not null,comprovante_id uuid not null references m3_integracao.oc_documentos(id),autor_id uuid not null references public.perfis(id),criado_em timestamptz not null default now(),unique(oc_id,comprovante_id)
);
create index oc_pagamentos_ordem on m3_integracao.oc_pagamentos(oc_id);
create table m3_integracao.oc_eventos(
 id bigint generated always as identity primary key,oc_id uuid not null references m3_integracao.ordens_fornecedor(id),acao text not null,
 antes jsonb,depois jsonb not null,motivo text not null,autor_id uuid not null references public.perfis(id),criado_em timestamptz not null default now()
);
create index oc_eventos_ordem on m3_integracao.oc_eventos(oc_id,criado_em);
do $$declare tab text;begin foreach tab in array array['ordens_fornecedor','oc_documentos','oc_recebimentos','oc_pagamentos','oc_eventos'] loop
 execute format('alter table m3_integracao.%I enable row level security',tab);execute format('revoke all on m3_integracao.%I from public,anon,authenticated',tab);
end loop;end;$$;
revoke all on sequence m3_integracao.oc_eventos_id_seq from public,anon,authenticated;

create function m3_integracao.oc_autorizar(proj text,modulo text,acao text,setores text[]) returns void language plpgsql security invoker set search_path='' as $$
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and (select ativo from m3_integracao.config),'Integração e usuário ativos necessários');
 perform m3_integracao.autorizar(setores,proj);
 perform m3_integracao.exigir(exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta') and private.usuario_tem_permissao(modulo,acao),'Ação não permitida ao usuário neste módulo');
end;$$;
revoke all on function m3_integracao.oc_autorizar(text,text,text,text[]) from public,anon,authenticated;

create function m3_integracao.oc_planejar(scid text,criterio text,escolhas jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare sc public.m3_solicitacoes_compra;it jsonb;cot jsonb;winner jsonb;lines jsonb:='[]';groups jsonb;ids text[]:='{}';price numeric;q numeric;best numeric;cost numeric;global_id text;chosen text;total bigint;
begin
 select * into sc from public.m3_solicitacoes_compra where id=scid;
 perform m3_integracao.exigir(found,'SC não encontrada');perform m3_integracao.oc_autorizar(sc.projeto_id,'compras_cotacoes','editar',array['compras']);
 perform m3_integracao.exigir(sc.status in ('em_cotacao','recusado_diretoria') and sc.codigo_oc is null and (sc.payload->'ordemCompra' is null or sc.payload->'ordemCompra'='null'::jsonb),'Esta SC já possui OC antiga ou não está em cotação');
 perform m3_integracao.exigir(not exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=scid),'OCs já emitidas para esta SC');
 perform m3_integracao.exigir(criterio in ('menor_preco','preco_global','manual_item') and jsonb_typeof(sc.payload->'itens')='array' and jsonb_array_length(sc.payload->'itens') between 1 and 100,'Critério ou itens inválidos');
 if criterio='manual_item' then
 perform m3_integracao.exigir(jsonb_typeof(escolhas)='array' and jsonb_array_length(escolhas)=jsonb_array_length(sc.payload->'itens') and (select count(distinct x->>'item_id') from jsonb_array_elements(escolhas)x)=jsonb_array_length(escolhas),'Selecione uma proposta por item, sem repetir itens');
 end if;
 if criterio='preco_global' then
  perform m3_integracao.exigir(jsonb_typeof(escolhas)='array' and jsonb_array_length(escolhas)=jsonb_array_length(sc.payload->'itens') and (select count(distinct x->>'cotacao_id') from jsonb_array_elements(escolhas)x)=1,'Escolha um fornecedor para todos os itens da compra global');
  select x->>'cotacao_id' into global_id from jsonb_array_elements(escolhas)x limit 1;
 end if;
 for it in select value from jsonb_array_elements(sc.payload->'itens') loop
  perform m3_integracao.exigir(nullif(it->>'id','') is not null and not (it->>'id')=any(ids),'Itens da SC repetidos');ids:=array_append(ids,it->>'id');q:=(it->>'qtdComprar')::numeric;
  perform m3_integracao.exigir(q>0 and q<=1000000 and q=round(q,3),'Quantidade inválida');winner:=null;
  if criterio='manual_item' then select x->>'cotacao_id' into chosen from jsonb_array_elements(escolhas)x where x->>'item_id'=it->>'id';
  elsif criterio='preco_global' then chosen:=global_id;
  else select x->>'id' into chosen from jsonb_array_elements(coalesce(sc.payload->'cotacoes','[]'))x where (x->'precos'->>(it->>'id'))::numeric>0 order by (x->'precos'->>(it->>'id'))::numeric,x->>'id' limit 1;end if;
  select x into winner from jsonb_array_elements(coalesce(sc.payload->'cotacoes','[]'))x where x->>'id'=chosen;
  perform m3_integracao.exigir(winner is not null and length(trim(winner->>'fornecedor')) between 1 and 200,'Selecione uma proposta válida para cada item');
  perform m3_integracao.exigir(exists(select 1 from public.m3_documentos d where d.id::text=winner->>'docId' and d.categoria='cotacao' and d.entidade_id=sc.id||'::'||(winner->>'id') and exists(select 1 from storage.objects z where z.bucket_id='m3-documentos' and z.name=d.storage_path and (z.metadata->>'size')::bigint between 1 and 10485760)),'Proposta sem documento válido vinculado à SC');
  price:=nullif(winner->'precos'->>(it->>'id'),'')::numeric;perform m3_integracao.exigir(price>0 and price<=1000000000 and price=round(price,2),'Preço cotado inválido');total:=round(q*price*100)::bigint;
  lines:=lines||jsonb_build_array(jsonb_build_object('item_id',it->>'id','nome',it->>'nome','unidade',coalesce(it->>'unidade','UN'),'quantidade',q,'unitario_centavos',round(price*100)::bigint,'total_centavos',total,'cotacao_id',chosen,'documento_proposta_id',winner->>'docId','fornecedor',trim(winner->>'fornecedor'),'fornecedor_chave',lower(regexp_replace(trim(winner->>'fornecedor'),'\s+',' ','g')),'comercial',winner->'comercial'));
 end loop;
 select jsonb_agg(g order by g->>'fornecedor') into groups from (select jsonb_build_object('fornecedor_chave',x->>'fornecedor_chave','fornecedor',min(x->>'fornecedor'),'itens',jsonb_agg(x order by x->>'item_id'),'total_centavos',sum((x->>'total_centavos')::bigint)) g from jsonb_array_elements(lines)x group by x->>'fornecedor_chave')a;
 return jsonb_build_object('sc_id',sc.id,'codigo_sc',sc.codigo_sc,'projeto_id',sc.projeto_id,'criterio',criterio,'assinatura',md5(jsonb_build_array(sc.payload->'itens',sc.payload->'cotacoes')::text),'grupos',groups);
end;$$;
revoke all on function m3_integracao.oc_planejar(text,text,jsonb) from public,anon,authenticated;

-- Once independent OCs exist, old clients cannot create a second legacy OC or rewrite their source proposals.
create function m3_integracao.oc_proteger_sc() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=old.id) then
  if tg_op='DELETE' then raise check_violation using message='SC possui OCs vinculadas e não pode ser excluída';end if;
  if new.projeto_id is distinct from old.projeto_id or new.codigo_sc is distinct from old.codigo_sc or new.codigo_oc is distinct from old.codigo_oc or new.status is distinct from old.status
   or new.payload->'itens' is distinct from old.payload->'itens' or new.payload->'cotacoes' is distinct from old.payload->'cotacoes' or new.payload->'ordemCompra' is distinct from old.payload->'ordemCompra' then
   raise check_violation using message='Esta SC usa OCs independentes; opere a OC correspondente';end if;
 end if;return case when tg_op='DELETE' then old else new end;
end;$$;
revoke all on function m3_integracao.oc_proteger_sc() from public,anon,authenticated;
create trigger m3_oc_sc before update or delete on public.m3_solicitacoes_compra for each row execute function m3_integracao.oc_proteger_sc();

create function m3_integracao.oc_proteger_proposta() returns trigger language plpgsql security definer set search_path='' as $$begin if exists(select 1 from m3_integracao.ordens_fornecedor o cross join lateral jsonb_array_elements(o.itens)x where x->>'documento_proposta_id'=old.id::text) then raise check_violation using message='Proposta vinculada a OC emitida deve ser preservada';end if;return old;end;$$;
revoke all on function m3_integracao.oc_proteger_proposta() from public,anon,authenticated;
create trigger m3_oc_proposta before delete on public.m3_documentos for each row execute function m3_integracao.oc_proteger_proposta();
