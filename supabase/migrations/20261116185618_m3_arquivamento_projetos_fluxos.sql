-- Archived projects remain visible in history but cannot receive new coordinator requests.
do $m3_archive$
declare
  v_definition text;
  v_before text;
  v_after text;
begin
  select pg_get_functiondef('m3_integracao.pedido_listar()'::regprocedure)
    into v_definition;
  v_before := $old$'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,
   'pode_solicitar',private.usuario_setor()='coordenador' and m3_integracao.pedido_vinculado(p.id,'coordenador'),$old$;
  v_after := $new$'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'ativo',p.ativo,
   'pode_solicitar',p.ativo is distinct from false and private.usuario_setor()='coordenador' and m3_integracao.pedido_vinculado(p.id,'coordenador'),$new$;
  if position(v_before in v_definition)=0 then
    raise exception 'Expected project list fragment not found in m3_integracao.pedido_listar';
  end if;
  v_definition := replace(v_definition,v_before,v_after);
  execute v_definition;

  select pg_get_functiondef('m3_integracao.pedido_operar(uuid,text,jsonb)'::regprocedure)
    into v_definition;
  v_before := $old$  projeto:=p_dados->>'projeto_id';
  if not m3_integracao.pedido_vinculado(projeto,'coordenador') then$old$;
  v_after := $new$  projeto:=p_dados->>'projeto_id';
  if not exists (
    select 1 from public.gdc_centros_custo c
    where c.id=projeto and c.ativo is distinct from false
  ) then
    raise exception 'Projeto arquivado; novas solicitacoes nao sao permitidas' using errcode='23514';
  end if;
  if not m3_integracao.pedido_vinculado(projeto,'coordenador') then$new$;
  if position(v_before in v_definition)=0 then
    raise exception 'Expected request validation fragment not found in m3_integracao.pedido_operar';
  end if;
  v_definition := replace(v_definition,v_before,v_after);
  execute v_definition;
end;
$m3_archive$;
