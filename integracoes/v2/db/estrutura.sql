-- Additive integration schema. Validate on huovujsybpvfttsjylvs first.
create schema if not exists m3_integracao;
revoke all on schema m3_integracao from public,anon,authenticated;
grant usage on schema m3_integracao to authenticated;
create table m3_integracao.config (
 id boolean primary key default true check(id), ativo boolean not null default false,
 centro_estoque_id text references public.inv_centros_custo(id),
 limite_baixa_centavos bigint check(limite_baixa_centavos>=0),
 updated_by uuid references auth.users(id),updated_at timestamptz not null default now()
);
insert into m3_integracao.config(id) values(true);
create table m3_integracao.acessos (
 usuario_id uuid references public.perfis(id),projeto_id text references public.gdc_centros_custo(id),
 primary key(usuario_id,projeto_id)
);
create table m3_integracao.responsabilidades (
 usuario_id uuid references public.perfis(id),setor text check(setor in ('patrimonio','frotas','auditoria')),
 global boolean not null default false,primary key(usuario_id,setor)
);
create table m3_integracao.mapa_centros (
 projeto_id text primary key references public.gdc_centros_custo(id),
 centro_inventario_id text not null references public.inv_centros_custo(id)
);
create sequence m3_integracao.pat;
create sequence m3_integracao.frt;
create sequence m3_integracao.ctrl;
create sequence m3_integracao.osm;
create table public.m3_registros_integrados (
 id uuid primary key default gen_random_uuid(),
 tipo text not null check(tipo in ('ativo','emprestimo','manutencao','baixa','inventario','pendencia','operacao','receita','orcamento','nf','recebimento','entrega')),
 projeto_id text not null references public.gdc_centros_custo(id),
 projeto_local_id text references public.gdc_centros_custo(id),
 origem_id uuid references public.m3_registros_integrados(id),
 referencia text unique,codigo text unique,codigo_frota text unique,
 identidade text unique,status text not null,
 dados jsonb not null default '{}'::jsonb check(jsonb_typeof(dados)='object'),
 criado_por uuid not null references auth.users(id),criado_em timestamptz not null default now(),
 atualizado_por uuid not null references auth.users(id),atualizado_em timestamptz not null default now()
);
create unique index m3_emprestimo_ativo_unico on public.m3_registros_integrados((dados->>'ativo_id'))
 where tipo='emprestimo' and status in ('proposto','aceito','liberado');
create unique index m3_baixa_ativa_unica on public.m3_registros_integrados((dados->>'ativo_id'))
 where tipo='baixa' and status='pendente';
create index m3_integrado_projeto on public.m3_registros_integrados(projeto_id,tipo,status);
create index m3_integrado_local on public.m3_registros_integrados(projeto_local_id);
create index m3_integrado_origem on public.m3_registros_integrados(origem_id);
create index m3_integrado_autor on public.m3_registros_integrados(criado_por);
create index m3_integrado_editor on public.m3_registros_integrados(atualizado_por);
create table public.m3_eventos_integrados (
 id bigint generated always as identity primary key,registro_id uuid references public.m3_registros_integrados(id),
 projeto_id text references public.gdc_centros_custo(id),usuario_id uuid references auth.users(id),
 acao text not null,antes jsonb,depois jsonb,evidencia text not null,ocorrido_em timestamptz not null default now()
);
create index m3_evento_projeto on public.m3_eventos_integrados(projeto_id);
create index m3_evento_registro on public.m3_eventos_integrados(registro_id);
create index m3_evento_autor on public.m3_eventos_integrados(usuario_id);
create table m3_integracao.requisicoes (
 usuario_id uuid references auth.users(id),chave uuid not null,acao text not null,parametros jsonb not null,
 resultado jsonb not null,criado_em timestamptz not null default now(),primary key(usuario_id,chave)
);
create table m3_integracao.pareceres (
 registro_id uuid references public.m3_registros_integrados(id),setor text not null check(setor in ('patrimonio','estoque','financeiro','diretoria')),
 usuario_id uuid not null references auth.users(id),evidencia text not null check(length(trim(evidencia))>0),
 criado_em timestamptz not null default now(),primary key(registro_id,setor),unique(registro_id,usuario_id)
);
create index m3_parecer_autor on m3_integracao.pareceres(usuario_id);
create table public.m3_validacoes_tecnicas (
 id uuid primary key default gen_random_uuid(),execucao text not null,ambiente text not null check(ambiente in ('laboratorio','preview','producao','local')),
 versao text not null,modulo text not null,cenario text not null,
 resultado text not null check(resultado in ('aprovado','falhou','pendente')),
 escopo text not null,evidencia text not null,executado_em timestamptz not null default now(),
 unique(execucao,ambiente,modulo,cenario)
);
create function m3_integracao.ativo() returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from public.perfis where id=auth.uid() and ativo);
$$;
create function m3_integracao.setor(p_setores text[]) returns boolean language sql stable security definer set search_path='' as $$
 select m3_integracao.ativo() and exists(select 1 from public.perfis p where p.id=auth.uid() and
 (p.papel='admin' or p.setor=any(p_setores) or exists(select 1 from m3_integracao.responsabilidades r where r.usuario_id=p.id and r.setor=any(p_setores))));
$$;
create function m3_integracao.projeto(p_id text) returns boolean language sql stable security definer set search_path='' as $$
 select m3_integracao.ativo() and exists(select 1 from public.perfis p where p.id=auth.uid() and
 (p.papel='admin' or p.setor in ('estoque','compras','financeiro','diretoria')
 or exists(select 1 from m3_integracao.responsabilidades r where r.usuario_id=p.id and r.global)
 or exists(select 1 from m3_integracao.acessos a where a.usuario_id=p.id and a.projeto_id=p_id)));
$$;
create function m3_integracao.ler(p_tipo text,p_projeto text,p_local text) returns boolean language sql stable security definer set search_path='' as $$
 select (m3_integracao.projeto(p_projeto) or m3_integracao.projeto(p_local)) and
 (p_tipo not in ('operacao','receita','orcamento') or m3_integracao.setor(array['financeiro','diretoria','auditoria']));
$$;
create function m3_integracao.exigir(p_ok boolean,p_mensagem text) returns void language plpgsql security invoker set search_path='' as $$
 begin if p_ok is distinct from true then raise exception '%',p_mensagem using errcode='23514'; end if; end;
$$;
create function m3_integracao.centavos(p_valor jsonb) returns bigint language plpgsql immutable security invoker set search_path='' as $$
 declare v numeric; begin
 perform m3_integracao.exigir(jsonb_typeof(p_valor)='number','Valor deve ser numérico em centavos');
 v:=p_valor::text::numeric;
 perform m3_integracao.exigir(v>=0 and v=trunc(v) and v<=9007199254740991,'Valor em centavos inválido');return v::bigint;
 end;
$$;
create function m3_integracao.auditar() returns trigger language plpgsql security definer set search_path='' as $$
 begin
 new.atualizado_por:=auth.uid();new.atualizado_em:=now();
 insert into public.m3_eventos_integrados(registro_id,projeto_id,usuario_id,acao,antes,depois,evidencia)
 values(new.id,new.projeto_id,auth.uid(),coalesce(current_setting('m3.acao',true),tg_op),case when tg_op='UPDATE' then to_jsonb(old) else null end,to_jsonb(new),coalesce(nullif(current_setting('m3.evidencia',true),''),'Registro de operação autenticada'));
 return new;end;
$$;
create trigger m3_integracao_auditoria after insert or update on public.m3_registros_integrados for each row execute function m3_integracao.auditar();
-- AFTER trigger records the saved row; actor/time are assigned by the only writer RPC.
do $$ declare t text; begin
 foreach t in array array['config','acessos','responsabilidades','mapa_centros','requisicoes','pareceres'] loop
 execute format('alter table m3_integracao.%I enable row level security',t);
 execute format('revoke all on m3_integracao.%I from public,anon,authenticated',t);
 end loop;
end $$;
alter table public.m3_registros_integrados enable row level security;
alter table public.m3_eventos_integrados enable row level security;
alter table public.m3_validacoes_tecnicas enable row level security;
revoke all on public.m3_registros_integrados,public.m3_eventos_integrados,public.m3_validacoes_tecnicas from public,anon,authenticated;
grant select on public.m3_registros_integrados,public.m3_eventos_integrados,public.m3_validacoes_tecnicas to authenticated;
create policy m3_integracao_leitura on public.m3_registros_integrados for select to authenticated using(m3_integracao.ler(tipo,projeto_id,projeto_local_id));
create policy m3_integracao_eventos on public.m3_eventos_integrados for select to authenticated using(
 exists(select 1 from public.m3_registros_integrados r where r.id=registro_id and m3_integracao.ler(r.tipo,r.projeto_id,r.projeto_local_id)));
create policy m3_validacoes_leitura on public.m3_validacoes_tecnicas for select to authenticated using(m3_integracao.ativo());
revoke all on all sequences in schema m3_integracao from public,anon,authenticated;
revoke all on all functions in schema m3_integracao from public,anon,authenticated;
grant execute on function m3_integracao.ativo(),m3_integracao.projeto(text),m3_integracao.setor(text[]),m3_integracao.ler(text,text,text) to authenticated;
