-- Private conversations: only the two participants may read their messages.
create table public.m3_chat_mensagens (
 sequencia bigint generated always as identity primary key,chave uuid not null unique,
 remetente_id uuid not null references public.perfis(id),destinatario_id uuid not null references public.perfis(id),
 texto text not null check(length(trim(texto)) between 1 and 2000),criado_em timestamptz not null default now(),
 check(remetente_id<>destinatario_id)
);
create index m3_chat_remetente on public.m3_chat_mensagens(remetente_id,destinatario_id,sequencia desc);
create index m3_chat_destinatario on public.m3_chat_mensagens(destinatario_id,remetente_id,sequencia desc);
alter table public.m3_chat_mensagens enable row level security;
revoke all on public.m3_chat_mensagens from public,anon,authenticated;
grant select on public.m3_chat_mensagens to authenticated;
create policy m3_chat_participantes on public.m3_chat_mensagens for select to authenticated using(m3_integracao.ativo() and (remetente_id=(select auth.uid()) or destinatario_id=(select auth.uid())));
revoke all on sequence public.m3_chat_mensagens_sequencia_seq from public,anon,authenticated;
create function m3_integracao.chat_direto(p_acao text,p_destinatario uuid,p_chave uuid,p_texto text,p_antes bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();m public.m3_chat_mensagens;resp jsonb;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if p_acao='usuarios' then
 return jsonb_build_object('usuarios',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'nome',coalesce(nullif(p.nome,''),'Usuário'),'setor',p.setor,'ativo',p.ativo) order by p.nome) from public.perfis p where p.id<>u and (p.ativo or exists(select 1 from public.m3_chat_mensagens cm where (cm.remetente_id=u and cm.destinatario_id=p.id) or (cm.destinatario_id=u and cm.remetente_id=p.id)))),'[]'::jsonb),'conversas',coalesce((select jsonb_agg(to_jsonb(x) order by x.sequencia desc) from (select distinct on(parceiro) case when remetente_id=u then destinatario_id else remetente_id end as parceiro,sequencia,texto,criado_em from public.m3_chat_mensagens where remetente_id=u or destinatario_id=u order by parceiro,sequencia desc) x),'[]'::jsonb));
 end if;
 if p_destinatario is null or p_destinatario=u then raise exception 'Selecione outro usuário';end if;
 if not exists(select 1 from public.perfis where id=p_destinatario and (ativo or p_acao='listar')) then raise exception 'Usuário destinatário indisponível';end if;
 if p_acao='listar' then
 select coalesce(jsonb_agg(to_jsonb(x) order by x.sequencia),'[]'::jsonb) into resp from (select * from public.m3_chat_mensagens where ((remetente_id=u and destinatario_id=p_destinatario) or (destinatario_id=u and remetente_id=p_destinatario)) and (p_antes is null or sequencia<p_antes) order by sequencia desc limit 200) x;return resp;
 elsif p_acao='enviar' then
 if not exists(select 1 from public.perfis where id=u and papel<>'consulta') then raise exception 'Perfil de consulta não pode enviar mensagens' using errcode='42501';end if;
 perform m3_integracao.exigir(p_chave is not null and length(trim(p_texto)) between 1 and 2000,'Mensagem de 1 a 2.000 caracteres');
 perform pg_advisory_xact_lock(hashtextextended(p_chave::text,0));select * into m from public.m3_chat_mensagens where chave=p_chave;
 if found then perform m3_integracao.exigir(m.remetente_id=u and m.destinatario_id=p_destinatario and m.texto=trim(p_texto),'Chave já usada para outra mensagem');return to_jsonb(m);end if;
 insert into public.m3_chat_mensagens(chave,remetente_id,destinatario_id,texto) values(p_chave,u,p_destinatario,trim(p_texto)) returning * into m;return to_jsonb(m);
 else raise exception 'Ação de conversa inválida';end if;
end;$$;
revoke all on function m3_integracao.chat_direto(text,uuid,uuid,text,bigint) from public,anon;
grant execute on function m3_integracao.chat_direto(text,uuid,uuid,text,bigint) to authenticated;
create function public.m3_chat_direto(p_acao text,p_destinatario uuid default null,p_chave uuid default null,p_texto text default null,p_antes bigint default null) returns jsonb language sql security invoker set search_path='' as $$ select m3_integracao.chat_direto(p_acao,p_destinatario,p_chave,p_texto,p_antes);$$;
revoke all on function public.m3_chat_direto(text,uuid,uuid,text,bigint) from public,anon;
grant execute on function public.m3_chat_direto(text,uuid,uuid,text,bigint) to authenticated;