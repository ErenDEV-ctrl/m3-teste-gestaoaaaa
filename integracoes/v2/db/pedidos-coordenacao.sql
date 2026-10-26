-- Coordinator requests are separate from the stock queue until a manager approves.
-- Apply once after review, in a transaction. Existing requests are untouched.
begin;
alter table public.perfis drop constraint perfis_setor_check;
alter table public.perfis add constraint perfis_setor_check check
 (setor in ('diretoria','financeiro','compras','estoque','operacional','coordenador'));

create table public.m3_pedidos_vinculos (
 usuario_id uuid not null references public.perfis(id) on delete cascade,
 projeto_id text not null references public.gdc_centros_custo(id),
 funcao text not null check (funcao in ('coordenador','gestor')),
 atualizado_por uuid not null references auth.users(id),
 atualizado_em timestamptz not null default now(),
 primary key(usuario_id,projeto_id)
);
create table public.m3_pedidos_coordenacao (
 id uuid primary key,
 projeto_id text not null references public.gdc_centros_custo(id),
 coordenador_id uuid not null references public.perfis(id),
 coordenador_nome text not null,
 status text not null default 'aguardando_gestor'
  check(status in ('aguardando_gestor','devolvida','aprovada')),
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 versao integer not null default 1,
 requisicao_id text unique references public.m3_requisicoes_estoque(id),
 criado_em timestamptz not null default now(),
 atualizado_em timestamptz not null default now()
);
create index m3_pedidos_coordenacao_projeto on public.m3_pedidos_coordenacao(projeto_id,status);
create index m3_pedidos_coordenacao_autor on public.m3_pedidos_coordenacao(coordenador_id);
create table public.m3_pedidos_eventos (
 id bigint generated always as identity primary key,
 pedido_id uuid not null references public.m3_pedidos_coordenacao(id),
 usuario_id uuid not null references auth.users(id),
 usuario_nome text not null,
 acao text not null check(acao in ('enviada','reenviada','devolvida','aprovada')),
 motivo text not null default '',
 ocorrido_em timestamptz not null default now()
);
create index m3_pedidos_eventos_pedido on public.m3_pedidos_eventos(pedido_id);

create function m3_integracao.pedido_permissao(p_acao text) returns boolean
language sql stable security definer set search_path='' as $$
 select m3_integracao.ativo() and (private.usuario_admin() or (
  exists(select 1 from public.perfis where id=auth.uid()
    and setor in ('coordenador','operacional') and (p_acao='visualizar' or papel='operador'))
  and coalesce((select case p_acao when 'visualizar' then visualizar when 'inserir' then inserir
       when 'editar' then editar else false end
       from public.permissoes_ext where usuario_id=auth.uid() and modulo='pedidos_materiais'),
       p_acao in ('visualizar','inserir','editar'))
 ));
$$;
create function m3_integracao.pedido_vinculado(p_projeto text,p_funcao text) returns boolean
language sql stable security definer set search_path='' as $$
 select m3_integracao.ativo() and (
  private.usuario_admin() or exists(select 1 from public.m3_pedidos_vinculos v
   join public.perfis p on p.id=v.usuario_id
   where v.usuario_id=auth.uid() and v.projeto_id=p_projeto and v.funcao=p_funcao
    and ((p_funcao='coordenador' and p.setor='coordenador')
      or (p_funcao='gestor' and p.setor='operacional')))
 );
$$;
create function m3_integracao.pedido_ler(p_projeto text,p_autor uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select m3_integracao.pedido_permissao('visualizar') and (
  private.usuario_admin()
  or m3_integracao.pedido_vinculado(p_projeto,'gestor')
  or (auth.uid()=p_autor and m3_integracao.pedido_vinculado(p_projeto,'coordenador'))
 );
$$;
alter table public.m3_pedidos_vinculos enable row level security;
alter table public.m3_pedidos_coordenacao enable row level security;
alter table public.m3_pedidos_eventos enable row level security;
revoke all on public.m3_pedidos_vinculos,public.m3_pedidos_coordenacao,public.m3_pedidos_eventos
 from public,anon,authenticated;
grant select on public.m3_pedidos_vinculos,public.m3_pedidos_coordenacao,public.m3_pedidos_eventos to authenticated;
create policy pedidos_vinculos_ler on public.m3_pedidos_vinculos for select to authenticated
 using(m3_integracao.ativo() and (private.usuario_admin() or usuario_id=auth.uid()));
create policy pedidos_coordenacao_ler on public.m3_pedidos_coordenacao for select to authenticated
 using(m3_integracao.pedido_ler(projeto_id,coordenador_id));
create policy pedidos_eventos_ler on public.m3_pedidos_eventos for select to authenticated
 using(exists(select 1 from public.m3_pedidos_coordenacao p where p.id=pedido_id
  and m3_integracao.pedido_ler(p.projeto_id,p.coordenador_id)));

create function m3_integracao.pedido_listar() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare resp jsonb;
begin
 if not m3_integracao.pedido_permissao('visualizar') then
  raise exception 'Sem acesso aos pedidos de materiais' using errcode='42501'; end if;
 select jsonb_build_object(
  'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,
   'pode_solicitar',private.usuario_setor()='coordenador' and m3_integracao.pedido_vinculado(p.id,'coordenador'),
   'pode_aprovar',m3_integracao.pedido_vinculado(p.id,'gestor'),
   'itens',(select coalesce(jsonb_agg(jsonb_build_object('id',i.item_id,'nome',i.nome,'unidade',i.unidade,
    'saldo',i.saldo,'cota',i.cota) order by i.nome),'[]'::jsonb)
    from public.gdc_itens_centro i where i.centro_id=p.id
    and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true')) order by p.nome),'[]'::jsonb)
    from public.gdc_centros_custo p where m3_integracao.pedido_vinculado(p.id,'coordenador')
     or m3_integracao.pedido_vinculado(p.id,'gestor')),
  'pedidos',(select coalesce(jsonb_agg(to_jsonb(p) order by p.criado_em desc),'[]'::jsonb)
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
end; $$;

create function m3_integracao.pedido_operar(p_id uuid,p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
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
  for i in select value from jsonb_array_elements(p_dados->'itens') loop
   perform m3_integracao.exigir(jsonb_typeof(i->'qtdSolicitada')='number'
    and (i->>'qtdSolicitada')::numeric between 0.001 and 1000000,'Quantidade inválida');
   if coalesce((i->>'foraContrato')::boolean,false) then
    perform m3_integracao.exigir(i->>'id' like 'EXTRA-%' and length(trim(i->>'nome')) between 1 and 200
     and length(trim(i->>'unidade')) between 1 and 20,'Material fora do contrato inválido');
    itens:=itens||jsonb_build_array(jsonb_build_object('id',i->>'id','nome',trim(i->>'nome'),
     'unidade',trim(i->>'unidade'),'qtdSolicitada',i->'qtdSolicitada','foraContrato',true,'ultrapassouCota',false));
   else
    select * into produto from public.gdc_itens_centro
      where centro_id=projeto and item_id=i->>'id' for key share;
    perform m3_integracao.exigir(found and coalesce(produto.importacao_dados->>'_m3_removido','false')<>'true',
     'Material indisponível neste contrato');
    itens:=itens||jsonb_build_array(jsonb_build_object('id',produto.item_id,'nome',produto.nome,
     'unidade',coalesce(produto.unidade,'UN'),'qtdSolicitada',i->'qtdSolicitada',
     'ultrapassouCota',(i->>'qtdSolicitada')::numeric>coalesce(produto.saldo,0)));
   end if;
  end loop;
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
   req:='REQ-COORD-'||p_id::text;
   conteudo:=jsonb_build_object('id',req,'projetoId',r.projeto_id,'data',now(),'status','pendente',
    'solicitante',jsonb_build_object('id',ator.id,'nome',coalesce(ator.nome,ator.email,''),'email',ator.email),
    'itens',r.payload->'itens','justificativa',r.payload->>'justificativa',
    'pedidoCoordenacaoId',r.id,'coordenadorOrigem',jsonb_build_object('id',r.coordenador_id,'nome',r.coordenador_nome),
    'aprovacaoGestor',jsonb_build_object('id',ator.id,'nome',ator.nome,'data',now(),'motivo',motivo));
   insert into public.m3_requisicoes_estoque(id,projeto_id,status,solicitante_id,solicitante_nome,solicitante_email,payload)
    values(req,r.projeto_id,'pendente',ator.id,coalesce(ator.nome,ator.email,''),ator.email,conteudo);
   update public.m3_pedidos_coordenacao set status='aprovada',versao=versao+1,requisicao_id=req,atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='aprovada';
  else raise exception 'Ação desconhecida';end if;
 end if;
 insert into public.m3_pedidos_eventos(pedido_id,usuario_id,usuario_nome,acao,motivo)
  values(r.id,auth.uid(),coalesce(ator.nome,ator.email,''),p_acao,coalesce(motivo,''));
 return to_jsonb(r);
end; $$;

-- Prevent bypass through existing permissive stock policies or legacy clients.
create function m3_integracao.pedido_bloquear_atalho() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if private.usuario_setor()='coordenador' and not private.usuario_admin() then
  raise exception 'Coordenadores devem enviar o pedido para aprovação do gestor' using errcode='42501';
 end if;
 if tg_op='DELETE' then return old;end if;return new;
end; $$;
create trigger m3_pedido_sem_atalho before insert or update or delete
 on public.m3_requisicoes_estoque for each row execute function m3_integracao.pedido_bloquear_atalho();

create function public.m3_pedidos_listar() returns jsonb
 language sql security invoker set search_path='' as $$ select m3_integracao.pedido_listar(); $$;
create function public.m3_pedidos_operar(p_id uuid,p_acao text,p_dados jsonb) returns jsonb
 language sql security invoker set search_path='' as $$ select m3_integracao.pedido_operar(p_id,p_acao,p_dados); $$;
revoke all on function m3_integracao.pedido_permissao(text),m3_integracao.pedido_vinculado(text,text),
 m3_integracao.pedido_ler(text,uuid),m3_integracao.pedido_listar(),
 m3_integracao.pedido_operar(uuid,text,jsonb),m3_integracao.pedido_bloquear_atalho(),
 public.m3_pedidos_listar(),public.m3_pedidos_operar(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function m3_integracao.pedido_permissao(text),m3_integracao.pedido_vinculado(text,text),
 m3_integracao.pedido_ler(text,uuid),m3_integracao.pedido_listar(),
 m3_integracao.pedido_operar(uuid,text,jsonb),public.m3_pedidos_listar(),
 public.m3_pedidos_operar(uuid,text,jsonb) to authenticated;
commit;
