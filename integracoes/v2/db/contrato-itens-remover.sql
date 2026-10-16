create schema if not exists m3_backup_item_remover_20261016;
revoke all on schema m3_backup_item_remover_20261016 from public,anon,authenticated;
create table if not exists m3_backup_item_remover_20261016.funcoes(nome text primary key,definition text not null);
alter table m3_backup_item_remover_20261016.funcoes enable row level security;
revoke all on m3_backup_item_remover_20261016.funcoes from public,anon,authenticated;
insert into m3_backup_item_remover_20261016.funcoes values('comando',pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure)) on conflict do nothing;

create or replace function m3_integracao.contrato_item_estado(k uuid,acao text,p jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $f$
declare proj text:=p->>'projeto_id';iid text:=p->>'item_id';it public.gdc_itens_centro;oldmeta jsonb;meta jsonb;remover boolean:=acao='contrato_item_remover';motivo text:=trim(coalesce(p->>'motivo',''));ant m3_integracao.requisicoes;resp jsonb;
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and m3_integracao.projeto(proj) and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta' and ativo) and (private.usuario_tem_permissao('contratos','excluir') or private.usuario_tem_permissao('centro_custo','excluir')),'Sem permissão para remover ou restaurar itens deste projeto');
 perform m3_integracao.exigir(acao in ('contrato_item_remover','contrato_item_restaurar') and k is not null and jsonb_typeof(p)='object' and pg_column_size(p)<10000 and length(motivo) between 5 and 500,'Informe o item e uma justificativa de 5 a 500 caracteres');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||k::text,0));
 select * into ant from m3_integracao.requisicoes q where q.usuario_id=auth.uid() and q.chave=k;
 if found then perform m3_integracao.exigir(ant.acao=acao and ant.parametros=p,'Chave reutilizada com dados diferentes');return ant.resultado;end if;
 select * into it from public.gdc_itens_centro where centro_id=proj and item_id=iid for update;
 perform m3_integracao.exigir(found,'Item não encontrado no projeto');
 if remover then
  perform m3_integracao.exigir(not exists(select 1 from public.m3_requisicoes_estoque r cross join lateral jsonb_array_elements(coalesce(r.payload->'itens','[]')) l where r.projeto_id=proj and r.status not in ('atendido','cancelado','rejeitado','finalizado') and (l->>'id'=iid or l->>'itemId'=iid)) and not exists(select 1 from public.m3_solicitacoes_compra c cross join lateral jsonb_array_elements(coalesce(c.payload->'itens','[]')) l where c.projeto_id=proj and c.status not in ('finalizado','cancelado','rejeitado','arquivado') and (l->>'id'=iid or l->>'itemId'=iid)),'Item possui solicitação ou compra em andamento. Conclua ou cancele o fluxo antes de remover');
 end if;
 oldmeta:=it.importacao_dados;meta:=coalesce(oldmeta,'{}');
 if remover then meta:=meta||jsonb_build_object('_m3_removido',true,'_m3_removido_em',now(),'_m3_removido_por',auth.uid(),'_m3_removido_motivo',motivo);
 else meta:=meta-'_m3_removido'-'_m3_removido_em'-'_m3_removido_por'-'_m3_removido_motivo';if meta='{}'::jsonb then meta:=null;end if;end if;
 perform set_config('m3.item_estado_autorizado','on',true);
 update public.gdc_itens_centro set importacao_dados=meta,updated_by=auth.uid(),updated_at=now() where centro_id=proj and item_id=iid;
 perform set_config('m3.item_estado_autorizado','off',true);
 resp:=jsonb_build_object('projeto_id',proj,'item_id',iid,'nome',it.nome,'removido',remover,'historico_preservado',true);
 insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,antes,depois,evidencia) values(proj,auth.uid(),acao,jsonb_build_object('item_id',iid,'importacao_dados',oldmeta),resp,motivo);
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),k,acao,p,resp);
 return resp;
end;$f$;
revoke all on function m3_integracao.contrato_item_estado(uuid,text,jsonb) from public,anon,authenticated;

create or replace function m3_integracao.contrato_item_proteger() returns trigger language plpgsql security definer set search_path='' as $f$
begin
 if tg_op='DELETE' then
  if coalesce((old.importacao_dados->>'_m3_removido')::boolean,false) or exists(select 1 from public.gdc_lancamentos where centro_id=old.centro_id and item_id=old.item_id) or exists(select 1 from public.m3_requisicoes_estoque r where r.projeto_id=old.centro_id and (r.payload->'itens') @> jsonb_build_array(jsonb_build_object('id',old.item_id))) or exists(select 1 from public.m3_solicitacoes_compra c where c.projeto_id=old.centro_id and (c.payload->'itens') @> jsonb_build_array(jsonb_build_object('itemId',old.item_id))) then raise exception 'Item com histórico ou removido: use Remover do projeto para preservar os registros' using errcode='23514';end if;
  return old;
 end if;
 if current_setting('m3.item_estado_autorizado',true) is distinct from 'on' then
  new.importacao_dados:=coalesce(new.importacao_dados,'{}')-'_m3_removido'-'_m3_removido_em'-'_m3_removido_por'-'_m3_removido_motivo';
  if old.importacao_dados->>'_m3_removido'='true' then new.importacao_dados:=new.importacao_dados||jsonb_build_object('_m3_removido',true,'_m3_removido_em',old.importacao_dados->'_m3_removido_em','_m3_removido_por',old.importacao_dados->'_m3_removido_por','_m3_removido_motivo',old.importacao_dados->'_m3_removido_motivo');end if;
  if new.importacao_dados='{}'::jsonb then new.importacao_dados:=null;end if;
 end if;
 return new;
end;$f$;
revoke all on function m3_integracao.contrato_item_proteger() from public,anon,authenticated;
drop trigger if exists m3_contrato_item_proteger on public.gdc_itens_centro;
create trigger m3_contrato_item_proteger before update or delete on public.gdc_itens_centro for each row execute function m3_integracao.contrato_item_proteger();

create or replace function m3_integracao.contrato_item_ativo_guard() returns trigger language plpgsql security definer set search_path='' as $f$
declare it record;meta jsonb;
begin
 if tg_table_name='gdc_lancamentos' then
  select importacao_dados into meta from public.gdc_itens_centro where centro_id=new.centro_id and item_id=new.item_id for key share;
  if meta->>'_m3_removido'='true' then raise exception 'Item removido do projeto; restaure antes de registrar nova movimentação' using errcode='23514';end if;
 else
  for it in select value from jsonb_array_elements(coalesce(new.payload->'itens','[]')) loop
   for meta in select importacao_dados from public.gdc_itens_centro where centro_id=new.projeto_id and (item_id=it.value->>'id' or item_id=it.value->>'itemId') for key share loop
    if meta->>'_m3_removido'='true' then raise exception 'Item removido do projeto; atualize os itens da solicitação' using errcode='23514';end if;
   end loop;
  end loop;
 end if;
 return new;
end;$f$;
revoke all on function m3_integracao.contrato_item_ativo_guard() from public,anon,authenticated;
drop trigger if exists m3_item_ativo on public.gdc_lancamentos;
create trigger m3_item_ativo before insert on public.gdc_lancamentos for each row execute function m3_integracao.contrato_item_ativo_guard();
drop trigger if exists m3_item_ativo on public.m3_requisicoes_estoque;
create trigger m3_item_ativo before insert on public.m3_requisicoes_estoque for each row execute function m3_integracao.contrato_item_ativo_guard();
drop trigger if exists m3_item_ativo on public.m3_solicitacoes_compra;
create trigger m3_item_ativo before insert on public.m3_solicitacoes_compra for each row execute function m3_integracao.contrato_item_ativo_guard();

do $p$ declare src text;begin
 src:=pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure);
 if position('contrato_item_remover' in src)=0 then
  if position('if p_acao=''uniforme_listar''' in src)=0 then raise exception 'Rota base diferente';end if;
  src:=replace(src,'if p_acao=''uniforme_listar''','if p_acao in (''contrato_item_remover'',''contrato_item_restaurar'') then return m3_integracao.contrato_item_estado(p_chave,p_acao,p);end if;'||chr(10)||' if p_acao=''uniforme_listar''');execute src;
 end if;
end;$p$;
-- A removed contract item may still be requested as an extra uniform item.
insert into m3_backup_item_remover_20261016.funcoes values('uniformes_enviar',pg_get_functiondef('m3_integracao.uniformes_enviar(jsonb)'::regprocedure)) on conflict do nothing;
do $u$ declare src text;before text:='where gc.centro_id=proj and lower(trim(gc.nome))';begin
 src:=pg_get_functiondef('m3_integracao.uniformes_enviar(jsonb)'::regprocedure);
 if position('_m3_removido' in src)=0 then
  if position(before in src)=0 then raise exception 'Vínculo de uniforme diferente da base revisada';end if;
  src:=replace(src,before,'where gc.centro_id=proj and coalesce(gc.importacao_dados->>''_m3_removido'',''false'')<>''true'' and lower(trim(gc.nome))');execute src;
 end if;
end;$u$;
