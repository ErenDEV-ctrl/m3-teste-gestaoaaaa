-- Full inventory catalogue and authoritative contract projections for coordinator requests.
begin;
create or replace function m3_integracao.pedido_normalizar(p_texto text) returns text
language sql immutable security invoker set search_path='' as $$
 select trim(regexp_replace(translate(lower(coalesce(p_texto,'')),
 'áàâãäéèêëíìîïóòôõöúùûüçñ','aaaaaeeeeiiiiooooouuuucn'),'[[:space:]]+',' ','g'));
$$;
create or replace function m3_integracao.pedido_catalogo(p_projeto text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not m3_integracao.pedido_permissao('visualizar') or not (
  m3_integracao.pedido_vinculado(p_projeto,'coordenador') or m3_integracao.pedido_vinculado(p_projeto,'gestor')) then
  raise exception 'Sem acesso ao catálogo deste projeto' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',case when m.total=1 then c.item_id else 'EXTRA-INV-'||v.id end,
  'inventarioId',v.id,'nome',v.produto,'categoria',coalesce(nullif(trim(v.categoria),''),'Sem categoria'),
  'unidade',coalesce(nullif(trim(v.unidade),''),'UN'),'foraContrato',m.total<>1,
  'vinculoContrato',case when m.total=1 then 'contrato' when m.total>1 then 'ambiguo' else 'fora' end,
  'cotaContratual',case when m.total=1 then c.cota end,
  'saldoContratual',case when m.total=1 then coalesce(c.saldo,c.cota,0) end
 ) order by v.categoria,v.produto,v.id),'[]'::jsonb) into result
 from public.inv_itens v
 cross join lateral(select count(*) as total,min(i.item_id) as item_id
  from public.gdc_itens_centro i where i.centro_id=p_projeto
   and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true'
   and m3_integracao.pedido_normalizar(i.nome)=m3_integracao.pedido_normalizar(v.produto)
   and m3_integracao.pedido_normalizar(coalesce(nullif(trim(i.unidade),''),'UN'))=
       m3_integracao.pedido_normalizar(coalesce(nullif(trim(v.unidade),''),'UN'))
 ) m
 left join public.gdc_itens_centro c on m.total=1 and c.centro_id=p_projeto and c.item_id=m.item_id;
 return result;
end; $$;
create or replace function m3_integracao.pedido_projetar(p_projeto text,p_itens jsonb,p_estrito boolean default true)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare entrada jsonb;item jsonb;catalogo jsonb;result jsonb:='[]';produto public.gdc_itens_centro;q numeric;
begin
 catalogo:=m3_integracao.pedido_catalogo(p_projeto);
 perform m3_integracao.exigir(jsonb_typeof(p_itens)='array' and jsonb_array_length(p_itens) between 1 and 100,
  'Informe de 1 a 100 materiais');
 for entrada in select value from jsonb_array_elements(p_itens) loop
  perform m3_integracao.exigir(jsonb_typeof(entrada->'qtdSolicitada')='number'
    and (entrada->>'qtdSolicitada')::numeric between 0.001 and 1000000,'Quantidade inválida');
  q:=(entrada->>'qtdSolicitada')::numeric;
  if nullif(entrada->>'inventarioId','') is not null then
   select value into item from jsonb_array_elements(catalogo)
    where value->>'inventarioId'=entrada->>'inventarioId';
   if not found then
    if p_estrito then raise check_violation using message='Material removido do inventário; atualize o pedido';end if;
    result:=result||jsonb_build_array(entrada||'{"disponivel":false,"vinculoContrato":"indisponivel"}'::jsonb);
    continue;
   end if;
  elsif coalesce((entrada->>'foraContrato')::boolean,false) then
   perform m3_integracao.exigir(entrada->>'id' like 'EXTRA-%'
    and length(trim(entrada->>'nome')) between 1 and 200
    and length(trim(entrada->>'unidade')) between 1 and 20,'Material avulso inválido');
   item:=jsonb_build_object('id',entrada->>'id','nome',trim(entrada->>'nome'),
    'unidade',trim(entrada->>'unidade'),'categoria','Não cadastrada',
    'foraContrato',true,'vinculoContrato','fora','cotaContratual',null,'saldoContratual',null);
  else
   select * into produto from public.gdc_itens_centro where centro_id=p_projeto
    and item_id=entrada->>'id' and coalesce(importacao_dados->>'_m3_removido','false')<>'true';
   if not found then
    if p_estrito then raise check_violation using message='Material indisponível neste contrato';end if;
    result:=result||jsonb_build_array(entrada||'{"disponivel":false,"vinculoContrato":"indisponivel"}'::jsonb);
    continue;
   end if;
   item:=jsonb_build_object('id',produto.item_id,'nome',produto.nome,'unidade',coalesce(produto.unidade,'UN'),
    'categoria',coalesce(entrada->>'categoria','Não cadastrada'),'foraContrato',false,'vinculoContrato','contrato',
    'cotaContratual',produto.cota,'saldoContratual',coalesce(produto.saldo,produto.cota,0));
  end if;
  item:=item||jsonb_build_object('qtdSolicitada',q,'disponivel',true,
   'saldoProjetado',case when item->>'vinculoContrato'='contrato' then (item->>'saldoContratual')::numeric-q end,
   'excedente',case when item->>'vinculoContrato'='contrato' then greatest(q-(item->>'saldoContratual')::numeric,0) end,
   'ultrapassouCota',case when item->>'vinculoContrato'='contrato' then q>(item->>'saldoContratual')::numeric else false end);
  result:=result||jsonb_build_array(item);
 end loop;
 perform m3_integracao.exigir(jsonb_array_length(result)=(select count(distinct value->>'id')
   from jsonb_array_elements(result)),'O mesmo material foi selecionado mais de uma vez');
 return result;
end; $$;
revoke all on function m3_integracao.pedido_normalizar(text),m3_integracao.pedido_catalogo(text),
 m3_integracao.pedido_projetar(text,jsonb,boolean) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION m3_integracao.pedido_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare resp jsonb;
begin
 if not m3_integracao.pedido_permissao('visualizar') then
  raise exception 'Sem acesso aos pedidos de materiais' using errcode='42501'; end if;
 select jsonb_build_object(
  'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,
   'pode_solicitar',private.usuario_setor()='coordenador' and m3_integracao.pedido_vinculado(p.id,'coordenador'),
   'pode_aprovar',m3_integracao.pedido_vinculado(p.id,'gestor'),
   'catalogo',m3_integracao.pedido_catalogo(p.id),
   'itens',(select coalesce(jsonb_agg(jsonb_build_object('id',i.item_id,'nome',i.nome,'unidade',i.unidade,
    'saldo',i.saldo,'cota',i.cota) order by i.nome),'[]'::jsonb)
    from public.gdc_itens_centro i where i.centro_id=p.id
    and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true')) order by p.nome),'[]'::jsonb)
    from public.gdc_centros_custo p where m3_integracao.pedido_vinculado(p.id,'coordenador')
     or m3_integracao.pedido_vinculado(p.id,'gestor')),
  'pedidos',(select coalesce(jsonb_agg((to_jsonb(p)||jsonb_build_object('analiseVersao',case when p.status<>'aprovada' then md5(m3_integracao.pedido_projetar(p.projeto_id,p.payload->'itens',false)::text) end,'analiseAtual',case when p.status='aprovada' then p.payload->'itens' else m3_integracao.pedido_projetar(p.projeto_id,p.payload->'itens',false) end)) order by p.criado_em desc),'[]'::jsonb)
    from public.m3_pedidos_coordenacao p where m3_integracao.pedido_ler(p.projeto_id,p.coordenador_id)),
  'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.ocorrido_em,e.id),'[]'::jsonb)
    from public.m3_pedidos_eventos e join public.m3_pedidos_coordenacao p on p.id=e.pedido_id
    where m3_integracao.pedido_ler(p.projeto_id,p.coordenador_id)),
  'usuarios',case when private.usuario_admin() then (select coalesce(jsonb_agg(
    jsonb_build_object('id',id,'nome',coalesce(nome,email),'setor',setor,'papel',papel) order by nome),'[]'::jsonb)
    from public.perfis where ativo and setor in ('operacional','coordenador')) else '[]'::jsonb end,
  'vinculos',case when private.usuario_admin() then (select coalesce(jsonb_agg(to_jsonb(v)),'[]'::jsonb)
    from public.m3_pedidos_vinculos v) else '[]'::jsonb end,
  'permissoes',jsonb_build_object('inserir',m3_integracao.pedido_permissao('inserir'),
    'editar',m3_integracao.pedido_permissao('editar'))
 ) into resp;
 return resp;
end; $function$

;
CREATE OR REPLACE FUNCTION m3_integracao.pedido_operar(p_id uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ator public.perfis; r public.m3_pedidos_coordenacao; i jsonb; itens jsonb:='[]';
 produto public.gdc_itens_centro; projeto text; req text; conteudo jsonb; motivo text;
begin
 if not m3_integracao.ativo() then raise exception 'Sessão ativa necessária' using errcode='42501';end if;
 select * into ator from public.perfis where id=auth.uid() for share;
 perform m3_integracao.exigir(p_id is not null and jsonb_typeof(p_dados)='object'
  and pg_column_size(p_dados)<200000,'Pedido inválido');
 if p_acao='vincular' then
  if not private.usuario_admin() then raise exception 'Administração necessária' using errcode='42501';end if;
  perform m3_integracao.exigir(p_dados->>'funcao' in ('coordenador','gestor')
   and exists(select 1 from public.perfis where id=p_id and ativo
    and setor=case p_dados->>'funcao' when 'coordenador' then 'coordenador' else 'operacional' end),
   'Selecione um usuário ativo com o setor correspondente');
  if coalesce((p_dados->>'remover')::boolean,false) then
   delete from public.m3_pedidos_vinculos where usuario_id=p_id and projeto_id=p_dados->>'projeto_id';
  else
   insert into public.m3_pedidos_vinculos(usuario_id,projeto_id,funcao,atualizado_por)
    values(p_id,p_dados->>'projeto_id',p_dados->>'funcao',auth.uid())
    on conflict(usuario_id,projeto_id) do update set funcao=excluded.funcao,atualizado_por=auth.uid(),atualizado_em=now();
  end if;
  return jsonb_build_object('ok',true);
 end if;
 -- A persistent UUID makes retries safe, including concurrent first submissions.
 perform pg_advisory_xact_lock(hashtextextended('pedido-coordenacao:'||p_id::text,0));
 select * into r from public.m3_pedidos_coordenacao where id=p_id for update;
 if p_acao='enviar' then
  if ator.setor<>'coordenador' or not m3_integracao.pedido_permissao('inserir') then
   raise exception 'Perfil de coordenador com permissão de inserir necessário' using errcode='42501';end if;
  projeto:=p_dados->>'projeto_id';
  if not m3_integracao.pedido_vinculado(projeto,'coordenador') then
   raise exception 'Coordenador sem vínculo com este projeto' using errcode='42501';end if;
  if r.id is not null then
   perform m3_integracao.exigir(r.coordenador_id=auth.uid() and r.projeto_id=projeto,'Pedido de outro usuário ou projeto');
   if r.status='aguardando_gestor' and r.payload->'entrada'=p_dados then return to_jsonb(r);end if;
   perform m3_integracao.exigir(r.status='devolvida' and r.versao=(p_dados->>'versao')::int,
    'O pedido já foi enviado ou alterado; atualize a lista');
  end if;
  perform m3_integracao.exigir(length(trim(p_dados->>'justificativa')) between 10 and 2000,
   'Informe uma justificativa de 10 a 2.000 caracteres');
  perform m3_integracao.exigir(jsonb_typeof(p_dados->'itens')='array'
   and jsonb_array_length(p_dados->'itens') between 1 and 100,'Informe de 1 a 100 materiais');
  itens:=m3_integracao.pedido_projetar(projeto,p_dados->'itens',true);
  perform m3_integracao.exigir(jsonb_array_length(itens)=(select count(distinct value->>'id')
   from jsonb_array_elements(itens)),'Materiais duplicados');
  conteudo:=jsonb_build_object('itens',itens,'justificativa',trim(p_dados->>'justificativa'),'entrada',p_dados);
  if r.id is null then
   insert into public.m3_pedidos_coordenacao(id,projeto_id,coordenador_id,coordenador_nome,payload)
    values(p_id,projeto,auth.uid(),coalesce(ator.nome,ator.email,''),conteudo) returning * into r;
   p_acao:='enviada';
  else
   update public.m3_pedidos_coordenacao set payload=conteudo,status='aguardando_gestor',
    versao=versao+1,atualizado_em=now() where id=p_id returning * into r;
   p_acao:='reenviada';
  end if;
 else
  perform m3_integracao.exigir(r.id is not null,'Pedido não encontrado');
  if not m3_integracao.pedido_permissao('editar') or not m3_integracao.pedido_vinculado(r.projeto_id,'gestor') then
   raise exception 'Gestor sem permissão neste projeto' using errcode='42501';end if;
  perform m3_integracao.exigir(r.coordenador_id<>auth.uid(),'O solicitante não pode aprovar o próprio pedido');
  if p_acao='aprovar' and r.status='aprovada' then return to_jsonb(r);end if;
  perform m3_integracao.exigir(r.status='aguardando_gestor' and r.versao=(p_dados->>'versao')::int,
   'Pedido já analisado ou alterado; atualize a lista');
  motivo:=trim(coalesce(p_dados->>'motivo',''));
  perform m3_integracao.exigir(length(motivo)<=2000,'Motivo muito longo');
  if p_acao='devolver' then
   perform m3_integracao.exigir(length(motivo)>=10,'Informe um motivo de ao menos 10 caracteres');
   update public.m3_pedidos_coordenacao set status='devolvida',versao=versao+1,atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='devolvida';
  elsif p_acao='aprovar' then
   -- Existing stock validation requires the approving manager as solicitante_id.
   -- The coordinator and original request remain traceable in payload and audit events.
   itens:=m3_integracao.pedido_projetar(r.projeto_id,r.payload->'itens',true);
   if p_dados ? 'analiseVersao' then
    perform m3_integracao.exigir(p_dados->>'analiseVersao'=md5(itens::text),'O saldo ou o catálogo mudou; atualize e confira a projeção antes de aprovar');
   end if;
   req:='REQ-COORD-'||p_id::text;
   conteudo:=jsonb_build_object('id',req,'projetoId',r.projeto_id,'data',now(),'status','pendente',
    'solicitante',jsonb_build_object('id',ator.id,'nome',coalesce(ator.nome,ator.email,''),'email',ator.email),
    'itens',itens,'justificativa',r.payload->>'justificativa',
    'pedidoCoordenacaoId',r.id,'coordenadorOrigem',jsonb_build_object('id',r.coordenador_id,'nome',r.coordenador_nome),
    'aprovacaoGestor',jsonb_build_object('id',ator.id,'nome',ator.nome,'data',now(),'motivo',motivo));
   insert into public.m3_requisicoes_estoque(id,projeto_id,status,solicitante_id,solicitante_nome,solicitante_email,payload)
    values(req,r.projeto_id,'pendente',ator.id,coalesce(ator.nome,ator.email,''),ator.email,conteudo);
   update public.m3_pedidos_coordenacao set status='aprovada',versao=versao+1,requisicao_id=req,payload=jsonb_set(payload,'{itens}',itens),atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='aprovada';
  else raise exception 'Ação desconhecida';end if;
 end if;
 insert into public.m3_pedidos_eventos(pedido_id,usuario_id,usuario_nome,acao,motivo)
  values(r.id,auth.uid(),coalesce(ator.nome,ator.email,''),p_acao,coalesce(motivo,''));
 return to_jsonb(r);
end; $function$

;
commit;
