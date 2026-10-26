begin;
create schema __m3_test_pedidos;
grant usage on schema __m3_test_pedidos to authenticated;
create table __m3_test_pedidos.users(id uuid primary key);
insert into __m3_test_pedidos.users values
 ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222'),
 ('33333333-3333-4333-8333-333333333333'),('44444444-4444-4444-8444-444444444444');
create table __m3_test_pedidos.perfis(id uuid primary key,papel text,nome text,email text,setor text,ativo boolean);
insert into __m3_test_pedidos.perfis values
 ('11111111-1111-4111-8111-111111111111','operador','Coordenador teste','coord@example.invalid','coordenador',true),
 ('22222222-2222-4222-8222-222222222222','operador','Gestor teste','gestor@example.invalid','operacional',true),
 ('33333333-3333-4333-8333-333333333333','admin','Admin teste','admin@example.invalid','operacional',true),
 ('44444444-4444-4444-8444-444444444444','operador','Outro coordenador','outro@example.invalid','coordenador',true);
create table __m3_test_pedidos.gdc_centros_custo(id text primary key,nome text);
insert into __m3_test_pedidos.gdc_centros_custo values('P1','Projeto teste'),('P2','Outro projeto');
create table __m3_test_pedidos.gdc_itens_centro(centro_id text,item_id text,nome text,unidade text,saldo numeric,cota numeric,importacao_dados jsonb);
insert into __m3_test_pedidos.gdc_itens_centro values('P1','I1','Material teste','UN',10,10,'{}');
create table __m3_test_pedidos.permissoes_ext(usuario_id uuid,modulo text,visualizar boolean,inserir boolean,editar boolean);
create table __m3_test_pedidos.m3_requisicoes_estoque(id text primary key,projeto_id text,status text,solicitante_id uuid,
 solicitante_nome text,solicitante_email text,payload jsonb,created_at timestamptz default now(),updated_at timestamptz default now());
-- Copy the current validation routines into the isolated test schema.
do $clone$
declare f record;code text;
begin
 for f in select p.oid from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='private' and p.proname in ('usuario_papel','usuario_setor','usuario_admin'))
   or (n.nspname='m3_integracao' and p.proname in ('ativo','exigir','validar_solicitacao','contrato_item_ativo_guard','solicitacao_prazo_guard'))
 loop
  code:=pg_get_functiondef(f.oid);
  code:=replace(replace(replace(code,'public.','__m3_test_pedidos.'),'private.','__m3_test_pedidos.'),'m3_integracao.','__m3_test_pedidos.');
  execute code;
 end loop;
end;$clone$;
grant execute on all functions in schema __m3_test_pedidos to authenticated;
create trigger stock_validate before insert or update on __m3_test_pedidos.m3_requisicoes_estoque
 for each row execute function __m3_test_pedidos.validar_solicitacao();
create trigger stock_items before insert on __m3_test_pedidos.m3_requisicoes_estoque
 for each row execute function __m3_test_pedidos.contrato_item_ativo_guard();
create trigger stock_dates before insert or update on __m3_test_pedidos.m3_requisicoes_estoque
 for each row execute function __m3_test_pedidos.solicitacao_prazo_guard();
-- Coordinator requests are separate from the stock queue until a manager approves.
-- Apply once after review, in a transaction. Existing requests are untouched.


create table __m3_test_pedidos.m3_pedidos_vinculos (
 usuario_id uuid not null references __m3_test_pedidos.perfis(id) on delete cascade,
 projeto_id text not null references __m3_test_pedidos.gdc_centros_custo(id),
 funcao text not null check (funcao in ('coordenador','gestor')),
 atualizado_por uuid not null references __m3_test_pedidos.users(id),
 atualizado_em timestamptz not null default now(),
 primary key(usuario_id,projeto_id)
);
create table __m3_test_pedidos.m3_pedidos_coordenacao (
 id uuid primary key,
 projeto_id text not null references __m3_test_pedidos.gdc_centros_custo(id),
 coordenador_id uuid not null references __m3_test_pedidos.perfis(id),
 coordenador_nome text not null,
 status text not null default 'aguardando_gestor'
  check(status in ('aguardando_gestor','devolvida','aprovada')),
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 versao integer not null default 1,
 requisicao_id text unique references __m3_test_pedidos.m3_requisicoes_estoque(id),
 criado_em timestamptz not null default now(),
 atualizado_em timestamptz not null default now()
);
create index m3_pedidos_coordenacao_projeto on __m3_test_pedidos.m3_pedidos_coordenacao(projeto_id,status);
create index m3_pedidos_coordenacao_autor on __m3_test_pedidos.m3_pedidos_coordenacao(coordenador_id);
create table __m3_test_pedidos.m3_pedidos_eventos (
 id bigint generated always as identity primary key,
 pedido_id uuid not null references __m3_test_pedidos.m3_pedidos_coordenacao(id),
 usuario_id uuid not null references __m3_test_pedidos.users(id),
 usuario_nome text not null,
 acao text not null check(acao in ('enviada','reenviada','devolvida','aprovada')),
 motivo text not null default '',
 ocorrido_em timestamptz not null default now()
);
create index m3_pedidos_eventos_pedido on __m3_test_pedidos.m3_pedidos_eventos(pedido_id);

create function __m3_test_pedidos.pedido_permissao(p_acao text) returns boolean
language sql stable security definer set search_path='' as $$
 select __m3_test_pedidos.ativo() and (__m3_test_pedidos.usuario_admin() or (
  exists(select 1 from __m3_test_pedidos.perfis where id=auth.uid()
    and setor in ('coordenador','operacional') and (p_acao='visualizar' or papel='operador'))
  and coalesce((select case p_acao when 'visualizar' then visualizar when 'inserir' then inserir
       when 'editar' then editar else false end
       from __m3_test_pedidos.permissoes_ext where usuario_id=auth.uid() and modulo='pedidos_materiais'),
       p_acao in ('visualizar','inserir','editar'))
 ));
$$;
create function __m3_test_pedidos.pedido_vinculado(p_projeto text,p_funcao text) returns boolean
language sql stable security definer set search_path='' as $$
 select __m3_test_pedidos.ativo() and (
  __m3_test_pedidos.usuario_admin() or exists(select 1 from __m3_test_pedidos.m3_pedidos_vinculos v
   join __m3_test_pedidos.perfis p on p.id=v.usuario_id
   where v.usuario_id=auth.uid() and v.projeto_id=p_projeto and v.funcao=p_funcao
    and ((p_funcao='coordenador' and p.setor='coordenador')
      or (p_funcao='gestor' and p.setor='operacional')))
 );
$$;
create function __m3_test_pedidos.pedido_ler(p_projeto text,p_autor uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select __m3_test_pedidos.pedido_permissao('visualizar') and (
  __m3_test_pedidos.usuario_admin()
  or __m3_test_pedidos.pedido_vinculado(p_projeto,'gestor')
  or (auth.uid()=p_autor and __m3_test_pedidos.pedido_vinculado(p_projeto,'coordenador'))
 );
$$;
alter table __m3_test_pedidos.m3_pedidos_vinculos enable row level security;
alter table __m3_test_pedidos.m3_pedidos_coordenacao enable row level security;
alter table __m3_test_pedidos.m3_pedidos_eventos enable row level security;
revoke all on __m3_test_pedidos.m3_pedidos_vinculos,__m3_test_pedidos.m3_pedidos_coordenacao,__m3_test_pedidos.m3_pedidos_eventos
 from public,anon,authenticated;
grant select on __m3_test_pedidos.m3_pedidos_vinculos,__m3_test_pedidos.m3_pedidos_coordenacao,__m3_test_pedidos.m3_pedidos_eventos to authenticated;
create policy pedidos_vinculos_ler on __m3_test_pedidos.m3_pedidos_vinculos for select to authenticated
 using(__m3_test_pedidos.ativo() and (__m3_test_pedidos.usuario_admin() or usuario_id=auth.uid()));
create policy pedidos_coordenacao_ler on __m3_test_pedidos.m3_pedidos_coordenacao for select to authenticated
 using(__m3_test_pedidos.pedido_ler(projeto_id,coordenador_id));
create policy pedidos_eventos_ler on __m3_test_pedidos.m3_pedidos_eventos for select to authenticated
 using(exists(select 1 from __m3_test_pedidos.m3_pedidos_coordenacao p where p.id=pedido_id
  and __m3_test_pedidos.pedido_ler(p.projeto_id,p.coordenador_id)));

create function __m3_test_pedidos.pedido_listar() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare resp jsonb;
begin
 if not __m3_test_pedidos.pedido_permissao('visualizar') then
  raise exception 'Sem acesso aos pedidos de materiais' using errcode='42501'; end if;
 select jsonb_build_object(
  'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,
   'pode_solicitar',__m3_test_pedidos.usuario_setor()='coordenador' and __m3_test_pedidos.pedido_vinculado(p.id,'coordenador'),
   'pode_aprovar',__m3_test_pedidos.pedido_vinculado(p.id,'gestor'),
   'itens',(select coalesce(jsonb_agg(jsonb_build_object('id',i.item_id,'nome',i.nome,'unidade',i.unidade,
    'saldo',i.saldo,'cota',i.cota) order by i.nome),'[]'::jsonb)
    from __m3_test_pedidos.gdc_itens_centro i where i.centro_id=p.id
    and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true')) order by p.nome),'[]'::jsonb)
    from __m3_test_pedidos.gdc_centros_custo p where __m3_test_pedidos.pedido_vinculado(p.id,'coordenador')
     or __m3_test_pedidos.pedido_vinculado(p.id,'gestor')),
  'pedidos',(select coalesce(jsonb_agg(to_jsonb(p) order by p.criado_em desc),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_coordenacao p where __m3_test_pedidos.pedido_ler(p.projeto_id,p.coordenador_id)),
  'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.ocorrido_em,e.id),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_eventos e join __m3_test_pedidos.m3_pedidos_coordenacao p on p.id=e.pedido_id
    where __m3_test_pedidos.pedido_ler(p.projeto_id,p.coordenador_id)),
  'usuarios',case when __m3_test_pedidos.usuario_admin() then (select coalesce(jsonb_agg(
    jsonb_build_object('id',id,'nome',coalesce(nome,email),'setor',setor,'papel',papel) order by nome),'[]'::jsonb)
    from __m3_test_pedidos.perfis where ativo and setor in ('operacional','coordenador')) else '[]'::jsonb end,
  'vinculos',case when __m3_test_pedidos.usuario_admin() then (select coalesce(jsonb_agg(to_jsonb(v)),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_vinculos v) else '[]'::jsonb end,
  'permissoes',jsonb_build_object('inserir',__m3_test_pedidos.pedido_permissao('inserir'),
    'editar',__m3_test_pedidos.pedido_permissao('editar'))
 ) into resp;
 return resp;
end; $$;

create function __m3_test_pedidos.pedido_operar(p_id uuid,p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare ator __m3_test_pedidos.perfis; r __m3_test_pedidos.m3_pedidos_coordenacao; i jsonb; itens jsonb:='[]';
 produto __m3_test_pedidos.gdc_itens_centro; projeto text; req text; conteudo jsonb; motivo text;
begin
 if not __m3_test_pedidos.ativo() then raise exception 'Sessão ativa necessária' using errcode='42501';end if;
 select * into ator from __m3_test_pedidos.perfis where id=auth.uid() for share;
 perform __m3_test_pedidos.exigir(p_id is not null and jsonb_typeof(p_dados)='object'
  and pg_column_size(p_dados)<200000,'Pedido inválido');
 if p_acao='vincular' then
  if not __m3_test_pedidos.usuario_admin() then raise exception 'Administração necessária' using errcode='42501';end if;
  perform __m3_test_pedidos.exigir(p_dados->>'funcao' in ('coordenador','gestor')
   and exists(select 1 from __m3_test_pedidos.perfis where id=p_id and ativo
    and setor=case p_dados->>'funcao' when 'coordenador' then 'coordenador' else 'operacional' end),
   'Selecione um usuário ativo com o setor correspondente');
  if coalesce((p_dados->>'remover')::boolean,false) then
   delete from __m3_test_pedidos.m3_pedidos_vinculos where usuario_id=p_id and projeto_id=p_dados->>'projeto_id';
  else
   insert into __m3_test_pedidos.m3_pedidos_vinculos(usuario_id,projeto_id,funcao,atualizado_por)
    values(p_id,p_dados->>'projeto_id',p_dados->>'funcao',auth.uid())
    on conflict(usuario_id,projeto_id) do update set funcao=excluded.funcao,atualizado_por=auth.uid(),atualizado_em=now();
  end if;
  return jsonb_build_object('ok',true);
 end if;
 -- A persistent UUID makes retries safe, including concurrent first submissions.
 perform pg_advisory_xact_lock(hashtextextended('pedido-coordenacao:'||p_id::text,0));
 select * into r from __m3_test_pedidos.m3_pedidos_coordenacao where id=p_id for update;
 if p_acao='enviar' then
  if ator.setor<>'coordenador' or not __m3_test_pedidos.pedido_permissao('inserir') then
   raise exception 'Perfil de coordenador com permissão de inserir necessário' using errcode='42501';end if;
  projeto:=p_dados->>'projeto_id';
  if not __m3_test_pedidos.pedido_vinculado(projeto,'coordenador') then
   raise exception 'Coordenador sem vínculo com este projeto' using errcode='42501';end if;
  if r.id is not null then
   perform __m3_test_pedidos.exigir(r.coordenador_id=auth.uid() and r.projeto_id=projeto,'Pedido de outro usuário ou projeto');
   if r.status='aguardando_gestor' and r.payload->'entrada'=p_dados then return to_jsonb(r);end if;
   perform __m3_test_pedidos.exigir(r.status='devolvida' and r.versao=(p_dados->>'versao')::int,
    'O pedido já foi enviado ou alterado; atualize a lista');
  end if;
  perform __m3_test_pedidos.exigir(length(trim(p_dados->>'justificativa')) between 10 and 2000,
   'Informe uma justificativa de 10 a 2.000 caracteres');
  perform __m3_test_pedidos.exigir(jsonb_typeof(p_dados->'itens')='array'
   and jsonb_array_length(p_dados->'itens') between 1 and 100,'Informe de 1 a 100 materiais');
  for i in select value from jsonb_array_elements(p_dados->'itens') loop
   perform __m3_test_pedidos.exigir(jsonb_typeof(i->'qtdSolicitada')='number'
    and (i->>'qtdSolicitada')::numeric between 0.001 and 1000000,'Quantidade inválida');
   if coalesce((i->>'foraContrato')::boolean,false) then
    perform __m3_test_pedidos.exigir(i->>'id' like 'EXTRA-%' and length(trim(i->>'nome')) between 1 and 200
     and length(trim(i->>'unidade')) between 1 and 20,'Material fora do contrato inválido');
    itens:=itens||jsonb_build_array(jsonb_build_object('id',i->>'id','nome',trim(i->>'nome'),
     'unidade',trim(i->>'unidade'),'qtdSolicitada',i->'qtdSolicitada','foraContrato',true,'ultrapassouCota',false));
   else
    select * into produto from __m3_test_pedidos.gdc_itens_centro
      where centro_id=projeto and item_id=i->>'id' for key share;
    perform __m3_test_pedidos.exigir(found and coalesce(produto.importacao_dados->>'_m3_removido','false')<>'true',
     'Material indisponível neste contrato');
    itens:=itens||jsonb_build_array(jsonb_build_object('id',produto.item_id,'nome',produto.nome,
     'unidade',coalesce(produto.unidade,'UN'),'qtdSolicitada',i->'qtdSolicitada',
     'ultrapassouCota',(i->>'qtdSolicitada')::numeric>coalesce(produto.saldo,0)));
   end if;
  end loop;
  perform __m3_test_pedidos.exigir(jsonb_array_length(itens)=(select count(distinct value->>'id')
   from jsonb_array_elements(itens)),'Materiais duplicados');
  conteudo:=jsonb_build_object('itens',itens,'justificativa',trim(p_dados->>'justificativa'),'entrada',p_dados);
  if r.id is null then
   insert into __m3_test_pedidos.m3_pedidos_coordenacao(id,projeto_id,coordenador_id,coordenador_nome,payload)
    values(p_id,projeto,auth.uid(),coalesce(ator.nome,ator.email,''),conteudo) returning * into r;
   p_acao:='enviada';
  else
   update __m3_test_pedidos.m3_pedidos_coordenacao set payload=conteudo,status='aguardando_gestor',
    versao=versao+1,atualizado_em=now() where id=p_id returning * into r;
   p_acao:='reenviada';
  end if;
 else
  perform __m3_test_pedidos.exigir(r.id is not null,'Pedido não encontrado');
  if not __m3_test_pedidos.pedido_permissao('editar') or not __m3_test_pedidos.pedido_vinculado(r.projeto_id,'gestor') then
   raise exception 'Gestor sem permissão neste projeto' using errcode='42501';end if;
  perform __m3_test_pedidos.exigir(r.coordenador_id<>auth.uid(),'O solicitante não pode aprovar o próprio pedido');
  if p_acao='aprovar' and r.status='aprovada' then return to_jsonb(r);end if;
  perform __m3_test_pedidos.exigir(r.status='aguardando_gestor' and r.versao=(p_dados->>'versao')::int,
   'Pedido já analisado ou alterado; atualize a lista');
  motivo:=trim(coalesce(p_dados->>'motivo',''));
  perform __m3_test_pedidos.exigir(length(motivo)<=2000,'Motivo muito longo');
  if p_acao='devolver' then
   perform __m3_test_pedidos.exigir(length(motivo)>=10,'Informe um motivo de ao menos 10 caracteres');
   update __m3_test_pedidos.m3_pedidos_coordenacao set status='devolvida',versao=versao+1,atualizado_em=now()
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
   insert into __m3_test_pedidos.m3_requisicoes_estoque(id,projeto_id,status,solicitante_id,solicitante_nome,solicitante_email,payload)
    values(req,r.projeto_id,'pendente',ator.id,coalesce(ator.nome,ator.email,''),ator.email,conteudo);
   update __m3_test_pedidos.m3_pedidos_coordenacao set status='aprovada',versao=versao+1,requisicao_id=req,atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='aprovada';
  else raise exception 'Ação desconhecida';end if;
 end if;
 insert into __m3_test_pedidos.m3_pedidos_eventos(pedido_id,usuario_id,usuario_nome,acao,motivo)
  values(r.id,auth.uid(),coalesce(ator.nome,ator.email,''),p_acao,coalesce(motivo,''));
 return to_jsonb(r);
end; $$;

-- Prevent bypass through existing permissive stock policies or legacy clients.
create function __m3_test_pedidos.pedido_bloquear_atalho() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if __m3_test_pedidos.usuario_setor()='coordenador' and not __m3_test_pedidos.usuario_admin() then
  raise exception 'Coordenadores devem enviar o pedido para aprovação do gestor' using errcode='42501';
 end if;
 if tg_op='DELETE' then return old;end if;return new;
end; $$;
create trigger m3_pedido_sem_atalho before insert or update or delete
 on __m3_test_pedidos.m3_requisicoes_estoque for each row execute function __m3_test_pedidos.pedido_bloquear_atalho();

create function __m3_test_pedidos.m3_pedidos_listar() returns jsonb
 language sql security invoker set search_path='' as $$ select __m3_test_pedidos.pedido_listar(); $$;
create function __m3_test_pedidos.m3_pedidos_operar(p_id uuid,p_acao text,p_dados jsonb) returns jsonb
 language sql security invoker set search_path='' as $$ select __m3_test_pedidos.pedido_operar(p_id,p_acao,p_dados); $$;
revoke all on function __m3_test_pedidos.pedido_permissao(text),__m3_test_pedidos.pedido_vinculado(text,text),
 __m3_test_pedidos.pedido_ler(text,uuid),__m3_test_pedidos.pedido_listar(),
 __m3_test_pedidos.pedido_operar(uuid,text,jsonb),__m3_test_pedidos.pedido_bloquear_atalho(),
 __m3_test_pedidos.m3_pedidos_listar(),__m3_test_pedidos.m3_pedidos_operar(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function __m3_test_pedidos.pedido_permissao(text),__m3_test_pedidos.pedido_vinculado(text,text),
 __m3_test_pedidos.pedido_ler(text,uuid),__m3_test_pedidos.pedido_listar(),
 __m3_test_pedidos.pedido_operar(uuid,text,jsonb),__m3_test_pedidos.m3_pedidos_listar(),
 __m3_test_pedidos.m3_pedidos_operar(uuid,text,jsonb) to authenticated;


create table __m3_test_pedidos.inv_itens(id text primary key,produto text,categoria text,unidade text);
insert into __m3_test_pedidos.inv_itens values
 ('INV-C1','MATERIAL TÉSTE','Construção','UN'),
 ('INV-X2','Produto fora do contrato','Outros','UN'),
 ('INV-U3','Material teste','Construção','KG'),
 ('INV-D4','Ambíguo','Outros','UN');
insert into __m3_test_pedidos.gdc_itens_centro values
 ('P1','D1','Ambíguo','UN',5,5,'{}'),('P1','D2','Ambíguo','UN',8,8,'{}');
-- Full inventory catalogue and authoritative contract projections for coordinator requests.

create or replace function __m3_test_pedidos.pedido_normalizar(p_texto text) returns text
language sql immutable security invoker set search_path='' as $$
 select trim(regexp_replace(translate(lower(coalesce(p_texto,'')),
 'áàâãäéèêëíìîïóòôõöúùûüçñ','aaaaaeeeeiiiiooooouuuucn'),'[[:space:]]+',' ','g'));
$$;
create or replace function __m3_test_pedidos.pedido_catalogo(p_projeto text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not __m3_test_pedidos.pedido_permissao('visualizar') or not (
  __m3_test_pedidos.pedido_vinculado(p_projeto,'coordenador') or __m3_test_pedidos.pedido_vinculado(p_projeto,'gestor')) then
  raise exception 'Sem acesso ao catálogo deste projeto' using errcode='42501';end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',case when m.total=1 then c.item_id else 'EXTRA-INV-'||v.id end,
  'inventarioId',v.id,'nome',v.produto,'categoria',coalesce(nullif(trim(v.categoria),''),'Sem categoria'),
  'unidade',coalesce(nullif(trim(v.unidade),''),'UN'),'foraContrato',m.total<>1,
  'vinculoContrato',case when m.total=1 then 'contrato' when m.total>1 then 'ambiguo' else 'fora' end,
  'cotaContratual',case when m.total=1 then c.cota end,
  'saldoContratual',case when m.total=1 then coalesce(c.saldo,c.cota,0) end
 ) order by v.categoria,v.produto,v.id),'[]'::jsonb) into result
 from __m3_test_pedidos.inv_itens v
 cross join lateral(select count(*) as total,min(i.item_id) as item_id
  from __m3_test_pedidos.gdc_itens_centro i where i.centro_id=p_projeto
   and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true'
   and __m3_test_pedidos.pedido_normalizar(i.nome)=__m3_test_pedidos.pedido_normalizar(v.produto)
   and __m3_test_pedidos.pedido_normalizar(coalesce(nullif(trim(i.unidade),''),'UN'))=
       __m3_test_pedidos.pedido_normalizar(coalesce(nullif(trim(v.unidade),''),'UN'))
 ) m
 left join __m3_test_pedidos.gdc_itens_centro c on m.total=1 and c.centro_id=p_projeto and c.item_id=m.item_id;
 return result;
end; $$;
create or replace function __m3_test_pedidos.pedido_projetar(p_projeto text,p_itens jsonb,p_estrito boolean default true)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare entrada jsonb;item jsonb;catalogo jsonb;result jsonb:='[]';produto __m3_test_pedidos.gdc_itens_centro;q numeric;
begin
 catalogo:=__m3_test_pedidos.pedido_catalogo(p_projeto);
 perform __m3_test_pedidos.exigir(jsonb_typeof(p_itens)='array' and jsonb_array_length(p_itens) between 1 and 100,
  'Informe de 1 a 100 materiais');
 for entrada in select value from jsonb_array_elements(p_itens) loop
  perform __m3_test_pedidos.exigir(jsonb_typeof(entrada->'qtdSolicitada')='number'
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
   perform __m3_test_pedidos.exigir(entrada->>'id' like 'EXTRA-%'
    and length(trim(entrada->>'nome')) between 1 and 200
    and length(trim(entrada->>'unidade')) between 1 and 20,'Material avulso inválido');
   item:=jsonb_build_object('id',entrada->>'id','nome',trim(entrada->>'nome'),
    'unidade',trim(entrada->>'unidade'),'categoria','Não cadastrada',
    'foraContrato',true,'vinculoContrato','fora','cotaContratual',null,'saldoContratual',null);
  else
   select * into produto from __m3_test_pedidos.gdc_itens_centro where centro_id=p_projeto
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
 perform __m3_test_pedidos.exigir(jsonb_array_length(result)=(select count(distinct value->>'id')
   from jsonb_array_elements(result)),'O mesmo material foi selecionado mais de uma vez');
 return result;
end; $$;
revoke all on function __m3_test_pedidos.pedido_normalizar(text),__m3_test_pedidos.pedido_catalogo(text),
 __m3_test_pedidos.pedido_projetar(text,jsonb,boolean) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION __m3_test_pedidos.pedido_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare resp jsonb;
begin
 if not __m3_test_pedidos.pedido_permissao('visualizar') then
  raise exception 'Sem acesso aos pedidos de materiais' using errcode='42501'; end if;
 select jsonb_build_object(
  'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,
   'pode_solicitar',__m3_test_pedidos.usuario_setor()='coordenador' and __m3_test_pedidos.pedido_vinculado(p.id,'coordenador'),
   'pode_aprovar',__m3_test_pedidos.pedido_vinculado(p.id,'gestor'),
   'catalogo',__m3_test_pedidos.pedido_catalogo(p.id),
   'itens',(select coalesce(jsonb_agg(jsonb_build_object('id',i.item_id,'nome',i.nome,'unidade',i.unidade,
    'saldo',i.saldo,'cota',i.cota) order by i.nome),'[]'::jsonb)
    from __m3_test_pedidos.gdc_itens_centro i where i.centro_id=p.id
    and coalesce(i.importacao_dados->>'_m3_removido','false')<>'true')) order by p.nome),'[]'::jsonb)
    from __m3_test_pedidos.gdc_centros_custo p where __m3_test_pedidos.pedido_vinculado(p.id,'coordenador')
     or __m3_test_pedidos.pedido_vinculado(p.id,'gestor')),
  'pedidos',(select coalesce(jsonb_agg((to_jsonb(p)||jsonb_build_object('analiseVersao',case when p.status<>'aprovada' then md5(__m3_test_pedidos.pedido_projetar(p.projeto_id,p.payload->'itens',false)::text) end,'analiseAtual',case when p.status='aprovada' then p.payload->'itens' else __m3_test_pedidos.pedido_projetar(p.projeto_id,p.payload->'itens',false) end)) order by p.criado_em desc),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_coordenacao p where __m3_test_pedidos.pedido_ler(p.projeto_id,p.coordenador_id)),
  'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.ocorrido_em,e.id),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_eventos e join __m3_test_pedidos.m3_pedidos_coordenacao p on p.id=e.pedido_id
    where __m3_test_pedidos.pedido_ler(p.projeto_id,p.coordenador_id)),
  'usuarios',case when __m3_test_pedidos.usuario_admin() then (select coalesce(jsonb_agg(
    jsonb_build_object('id',id,'nome',coalesce(nome,email),'setor',setor,'papel',papel) order by nome),'[]'::jsonb)
    from __m3_test_pedidos.perfis where ativo and setor in ('operacional','coordenador')) else '[]'::jsonb end,
  'vinculos',case when __m3_test_pedidos.usuario_admin() then (select coalesce(jsonb_agg(to_jsonb(v)),'[]'::jsonb)
    from __m3_test_pedidos.m3_pedidos_vinculos v) else '[]'::jsonb end,
  'permissoes',jsonb_build_object('inserir',__m3_test_pedidos.pedido_permissao('inserir'),
    'editar',__m3_test_pedidos.pedido_permissao('editar'))
 ) into resp;
 return resp;
end; $function$

;
CREATE OR REPLACE FUNCTION __m3_test_pedidos.pedido_operar(p_id uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ator __m3_test_pedidos.perfis; r __m3_test_pedidos.m3_pedidos_coordenacao; i jsonb; itens jsonb:='[]';
 produto __m3_test_pedidos.gdc_itens_centro; projeto text; req text; conteudo jsonb; motivo text;
begin
 if not __m3_test_pedidos.ativo() then raise exception 'Sessão ativa necessária' using errcode='42501';end if;
 select * into ator from __m3_test_pedidos.perfis where id=auth.uid() for share;
 perform __m3_test_pedidos.exigir(p_id is not null and jsonb_typeof(p_dados)='object'
  and pg_column_size(p_dados)<200000,'Pedido inválido');
 if p_acao='vincular' then
  if not __m3_test_pedidos.usuario_admin() then raise exception 'Administração necessária' using errcode='42501';end if;
  perform __m3_test_pedidos.exigir(p_dados->>'funcao' in ('coordenador','gestor')
   and exists(select 1 from __m3_test_pedidos.perfis where id=p_id and ativo
    and setor=case p_dados->>'funcao' when 'coordenador' then 'coordenador' else 'operacional' end),
   'Selecione um usuário ativo com o setor correspondente');
  if coalesce((p_dados->>'remover')::boolean,false) then
   delete from __m3_test_pedidos.m3_pedidos_vinculos where usuario_id=p_id and projeto_id=p_dados->>'projeto_id';
  else
   insert into __m3_test_pedidos.m3_pedidos_vinculos(usuario_id,projeto_id,funcao,atualizado_por)
    values(p_id,p_dados->>'projeto_id',p_dados->>'funcao',auth.uid())
    on conflict(usuario_id,projeto_id) do update set funcao=excluded.funcao,atualizado_por=auth.uid(),atualizado_em=now();
  end if;
  return jsonb_build_object('ok',true);
 end if;
 -- A persistent UUID makes retries safe, including concurrent first submissions.
 perform pg_advisory_xact_lock(hashtextextended('pedido-coordenacao:'||p_id::text,0));
 select * into r from __m3_test_pedidos.m3_pedidos_coordenacao where id=p_id for update;
 if p_acao='enviar' then
  if ator.setor<>'coordenador' or not __m3_test_pedidos.pedido_permissao('inserir') then
   raise exception 'Perfil de coordenador com permissão de inserir necessário' using errcode='42501';end if;
  projeto:=p_dados->>'projeto_id';
  if not __m3_test_pedidos.pedido_vinculado(projeto,'coordenador') then
   raise exception 'Coordenador sem vínculo com este projeto' using errcode='42501';end if;
  if r.id is not null then
   perform __m3_test_pedidos.exigir(r.coordenador_id=auth.uid() and r.projeto_id=projeto,'Pedido de outro usuário ou projeto');
   if r.status='aguardando_gestor' and r.payload->'entrada'=p_dados then return to_jsonb(r);end if;
   perform __m3_test_pedidos.exigir(r.status='devolvida' and r.versao=(p_dados->>'versao')::int,
    'O pedido já foi enviado ou alterado; atualize a lista');
  end if;
  perform __m3_test_pedidos.exigir(length(trim(p_dados->>'justificativa')) between 10 and 2000,
   'Informe uma justificativa de 10 a 2.000 caracteres');
  perform __m3_test_pedidos.exigir(jsonb_typeof(p_dados->'itens')='array'
   and jsonb_array_length(p_dados->'itens') between 1 and 100,'Informe de 1 a 100 materiais');
  itens:=__m3_test_pedidos.pedido_projetar(projeto,p_dados->'itens',true);
  perform __m3_test_pedidos.exigir(jsonb_array_length(itens)=(select count(distinct value->>'id')
   from jsonb_array_elements(itens)),'Materiais duplicados');
  conteudo:=jsonb_build_object('itens',itens,'justificativa',trim(p_dados->>'justificativa'),'entrada',p_dados);
  if r.id is null then
   insert into __m3_test_pedidos.m3_pedidos_coordenacao(id,projeto_id,coordenador_id,coordenador_nome,payload)
    values(p_id,projeto,auth.uid(),coalesce(ator.nome,ator.email,''),conteudo) returning * into r;
   p_acao:='enviada';
  else
   update __m3_test_pedidos.m3_pedidos_coordenacao set payload=conteudo,status='aguardando_gestor',
    versao=versao+1,atualizado_em=now() where id=p_id returning * into r;
   p_acao:='reenviada';
  end if;
 else
  perform __m3_test_pedidos.exigir(r.id is not null,'Pedido não encontrado');
  if not __m3_test_pedidos.pedido_permissao('editar') or not __m3_test_pedidos.pedido_vinculado(r.projeto_id,'gestor') then
   raise exception 'Gestor sem permissão neste projeto' using errcode='42501';end if;
  perform __m3_test_pedidos.exigir(r.coordenador_id<>auth.uid(),'O solicitante não pode aprovar o próprio pedido');
  if p_acao='aprovar' and r.status='aprovada' then return to_jsonb(r);end if;
  perform __m3_test_pedidos.exigir(r.status='aguardando_gestor' and r.versao=(p_dados->>'versao')::int,
   'Pedido já analisado ou alterado; atualize a lista');
  motivo:=trim(coalesce(p_dados->>'motivo',''));
  perform __m3_test_pedidos.exigir(length(motivo)<=2000,'Motivo muito longo');
  if p_acao='devolver' then
   perform __m3_test_pedidos.exigir(length(motivo)>=10,'Informe um motivo de ao menos 10 caracteres');
   update __m3_test_pedidos.m3_pedidos_coordenacao set status='devolvida',versao=versao+1,atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='devolvida';
  elsif p_acao='aprovar' then
   -- Existing stock validation requires the approving manager as solicitante_id.
   -- The coordinator and original request remain traceable in payload and audit events.
   itens:=__m3_test_pedidos.pedido_projetar(r.projeto_id,r.payload->'itens',true);
   if p_dados ? 'analiseVersao' then
    perform __m3_test_pedidos.exigir(p_dados->>'analiseVersao'=md5(itens::text),'O saldo ou o catálogo mudou; atualize e confira a projeção antes de aprovar');
   end if;
   req:='REQ-COORD-'||p_id::text;
   conteudo:=jsonb_build_object('id',req,'projetoId',r.projeto_id,'data',now(),'status','pendente',
    'solicitante',jsonb_build_object('id',ator.id,'nome',coalesce(ator.nome,ator.email,''),'email',ator.email),
    'itens',itens,'justificativa',r.payload->>'justificativa',
    'pedidoCoordenacaoId',r.id,'coordenadorOrigem',jsonb_build_object('id',r.coordenador_id,'nome',r.coordenador_nome),
    'aprovacaoGestor',jsonb_build_object('id',ator.id,'nome',ator.nome,'data',now(),'motivo',motivo));
   insert into __m3_test_pedidos.m3_requisicoes_estoque(id,projeto_id,status,solicitante_id,solicitante_nome,solicitante_email,payload)
    values(req,r.projeto_id,'pendente',ator.id,coalesce(ator.nome,ator.email,''),ator.email,conteudo);
   update __m3_test_pedidos.m3_pedidos_coordenacao set status='aprovada',versao=versao+1,requisicao_id=req,payload=jsonb_set(payload,'{itens}',itens),atualizado_em=now()
    where id=p_id returning * into r;
   p_acao:='aprovada';
  else raise exception 'Ação desconhecida';end if;
 end if;
 insert into __m3_test_pedidos.m3_pedidos_eventos(pedido_id,usuario_id,usuario_nome,acao,motivo)
  values(r.id,auth.uid(),coalesce(ator.nome,ator.email,''),p_acao,coalesce(motivo,''));
 return to_jsonb(r);
end; $function$

;
grant select on __m3_test_pedidos.gdc_itens_centro to authenticated;
grant select,insert,update,delete on __m3_test_pedidos.m3_requisicoes_estoque to authenticated;
-- All test writes and fixtures are rolled back; no real profiles or requests are touched.
select set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',true);
set local role authenticated;
select __m3_test_pedidos.m3_pedidos_operar('11111111-1111-4111-8111-111111111111','vincular','{"projeto_id":"P1","funcao":"coordenador"}');
select __m3_test_pedidos.m3_pedidos_operar('22222222-2222-4222-8222-222222222222','vincular','{"projeto_id":"P1","funcao":"gestor"}');
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $tests$
declare req uuid:='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'; r jsonb; bad boolean; input jsonb;
begin
 input:='{"projeto_id":"P1","justificativa":"Materiais para execução do projeto","itens":[{"id":"I1","qtdSolicitada":2}]}';
 r:=__m3_test_pedidos.m3_pedidos_operar(req,'enviar',input);
 assert r->>'status'='aguardando_gestor','Submission state';
 assert (select count(*) from __m3_test_pedidos.m3_requisicoes_estoque)=0,'No stock before approval';
 perform __m3_test_pedidos.m3_pedidos_operar(req,'enviar',input);
 assert (select count(*) from __m3_test_pedidos.m3_pedidos_eventos)=1,'Idempotent submission';
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar(gen_random_uuid(),'enviar',jsonb_set(input,'{projeto_id}','"P2"'));
 exception when insufficient_privilege then bad:=true;end;assert bad,'Unlinked project denied';
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar(gen_random_uuid(),'enviar',jsonb_set(input,'{itens,0,qtdSolicitada}','-1'));
 exception when check_violation then bad:=true;end;assert bad,'Negative quantity denied';
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar(req,'aprovar','{"versao":1}');
 exception when insufficient_privilege then bad:=true;end;assert bad,'Coordinator cannot approve';
 bad:=false;begin
  insert into __m3_test_pedidos.m3_requisicoes_estoque values('BYPASS','P1','pendente',auth.uid(),'','','{}',now(),now());
 exception when insufficient_privilege then bad:=true;end;assert bad,'Stock bypass denied';
 perform set_config('request.jwt.claim.sub','44444444-4444-4444-8444-444444444444',true);
 assert (select count(*) from __m3_test_pedidos.m3_pedidos_coordenacao)=0,'Other coordinator cannot see request (RLS)';
 r:=__m3_test_pedidos.m3_pedidos_listar();
 assert jsonb_array_length(r->'pedidos')=0,'Other coordinator cannot list request (RPC)';
 perform set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
 assert (select count(*) from __m3_test_pedidos.m3_pedidos_coordenacao)=1,'Linked manager sees request';
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar(req,'devolver','{"versao":1,"motivo":"curto"}');
 exception when check_violation then bad:=true;end;assert bad,'Return reason required';
 r:=__m3_test_pedidos.m3_pedidos_operar(req,'devolver','{"versao":1,"motivo":"Corrigir a quantidade solicitada"}');
 assert r->>'status'='devolvida','Returned state';
 perform set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
 input:=input||'{"versao":2}';
 r:=__m3_test_pedidos.m3_pedidos_operar(req,'enviar',input);
 assert (r->>'versao')::int=3,'Resubmission version';
 perform set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar(req,'aprovar','{"versao":1}');
 exception when check_violation then bad:=true;end;assert bad,'Stale approval denied';
 r:=__m3_test_pedidos.m3_pedidos_operar(req,'aprovar','{"versao":3,"motivo":"De acordo"}');
 assert r->>'status'='aprovada','Approved state';
 assert (select count(*) from __m3_test_pedidos.m3_requisicoes_estoque)=1,'Exactly one stock request';
 assert (select payload->'coordenadorOrigem'->>'id' from __m3_test_pedidos.m3_requisicoes_estoque)='11111111-1111-4111-8111-111111111111','Original coordinator retained';
 perform __m3_test_pedidos.m3_pedidos_operar(req,'aprovar','{"versao":3}');
 assert (select count(*) from __m3_test_pedidos.m3_requisicoes_estoque)=1,'Idempotent approval';
 assert (select count(*) from __m3_test_pedidos.m3_pedidos_eventos)=4,'Audit preserves send, return, resend, approval';
 bad:=false;begin
  update __m3_test_pedidos.m3_pedidos_coordenacao set status='devolvida' where id=req;
 exception when insufficient_privilege then bad:=true;end;assert bad,'Direct DML denied';
end;$tests$;

select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
do $tests$
declare r jsonb; item jsonb; req uuid:='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
begin
 r:=__m3_test_pedidos.m3_pedidos_listar();
 assert jsonb_array_length(r->'projetos'->0->'catalogo')=4,'Full inventory catalogue';
 r:=__m3_test_pedidos.m3_pedidos_operar(req,'enviar',
 '{"projeto_id":"P1","justificativa":"Materiais necessários para a execução","itens":[
 {"id":"FORGED","inventarioId":"INV-C1","nome":"Nome forjado","foraContrato":true,"qtdSolicitada":12},
 {"inventarioId":"INV-X2","qtdSolicitada":4},
 {"inventarioId":"INV-U3","qtdSolicitada":3},
 {"inventarioId":"INV-D4","qtdSolicitada":1}]}');
 item:=r->'payload'->'itens'->0;
 assert item->>'id'='I1','Inventory linked to contract ID by name and unit';
 assert item->>'nome'='MATERIAL TÉSTE','Canonical inventory name; spoof ignored';
 assert item->>'categoria'='Construção','Category preserved';
 assert item->>'unidade'='UN','Inventory unit preserved';
 assert (item->>'saldoContratual')::numeric=10,'Current contractual balance';
 assert (item->>'saldoProjetado')::numeric=-2,'Projected subtraction';
 assert (item->>'excedente')::numeric=2 and (item->>'ultrapassouCota')::boolean,'Excess detected';
 item:=r->'payload'->'itens'->1;
 assert (item->>'foraContrato')::boolean and item->>'id'='EXTRA-INV-INV-X2','Outside item canonicalized for existing stock validator';
 assert item->'saldoProjetado'='null'::jsonb,'No fictitious balance for outside item';
 assert (r->'payload'->'itens'->2->>'foraContrato')::boolean,'Different unit does not match contract';
 assert r->'payload'->'itens'->3->>'vinculoContrato'='ambiguo','Ambiguous contract matching signaled';
 assert (select saldo from __m3_test_pedidos.gdc_itens_centro where item_id='I1')=10,'Projection does not debit real contract';
end;$tests$;
reset role;
update __m3_test_pedidos.gdc_itens_centro set saldo=7 where item_id='I1';
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
do $tests$
declare r jsonb; p jsonb; key text; bad boolean;
begin
 r:=__m3_test_pedidos.m3_pedidos_listar();
 select value into p from jsonb_array_elements(r->'pedidos') where value->>'id'='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
 assert (p->'analiseAtual'->0->>'saldoProjetado')::numeric=-5,'Manager sees updated projection';
 key:=p->>'analiseVersao';
 bad:=false;begin
  perform __m3_test_pedidos.m3_pedidos_operar('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','aprovar',
   '{"versao":1,"analiseVersao":"stale"}');
 exception when check_violation then bad:=true;end;assert bad,'Stale projection approval blocked';
 r:=__m3_test_pedidos.m3_pedidos_operar('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','aprovar',
  jsonb_build_object('versao',1,'analiseVersao',key));
 assert r->>'status'='aprovada','Inventory request approved';
 assert (select payload->'itens'->0->>'saldoProjetado' from __m3_test_pedidos.m3_requisicoes_estoque where id=r->>'requisicao_id')='-5','Approval projection propagated to stock';
 assert (select payload->'itens'->1->>'categoria' from __m3_test_pedidos.m3_requisicoes_estoque where id=r->>'requisicao_id')='Outros','Outside item category reaches stock';
 assert (select count(*) from __m3_test_pedidos.m3_requisicoes_estoque)=2,'Existing and new requests coexist';
 assert (select saldo from __m3_test_pedidos.gdc_itens_centro where item_id='I1')=7,'Approval does not debit contract twice';
end;$tests$;
reset role;
do $dimensions$
begin
 assert __m3_test_pedidos.pedido_normalizar('Tubo 1/2')<>__m3_test_pedidos.pedido_normalizar('Tubo 12'),'Fraction size remains distinct';
 assert __m3_test_pedidos.pedido_normalizar('Tubo 1.5')<>__m3_test_pedidos.pedido_normalizar('Tubo 15'),'Decimal size remains distinct';
end;$dimensions$;
select '42 verificações de regressão, catálogo e projeção aprovadas; teste isolado revertido' as resultado;
rollback;
