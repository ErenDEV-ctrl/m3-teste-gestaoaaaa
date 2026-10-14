-- LAB ONLY. Old browser sessions cannot restore data after reset.
do $laboratorio$ begin if not exists(select 1 from auth.users where id='b2000000-0000-4000-8000-000000000001'::uuid and email='m3-hml-1@example.invalid') then raise exception 'Script exclusivo do laboratorio M3; execucao recusada' using errcode='22023';end if;end;$laboratorio$;
create table m3_demo.estado(id boolean primary key default true check(id),geracao uuid not null default gen_random_uuid());
insert into m3_demo.estado(id) values(true);
alter table m3_demo.estado enable row level security;
revoke all on m3_demo.estado from public,anon,authenticated;
create function m3_demo.geracao() returns uuid language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is distinct from 'b2000000-0000-4000-8000-000000000001'::uuid and auth.role() is distinct from 'service_role' then raise exception 'Acesso negado' using errcode='42501';end if;
 return (select geracao from m3_demo.estado where id=true);
end;$$;
revoke all on function m3_demo.geracao() from public,anon;
grant usage on schema m3_demo to service_role;
grant execute on function m3_demo.geracao() to authenticated,service_role;
create function public.m3_demo_estado() returns uuid language sql security invoker set search_path='' as $$select m3_demo.geracao()$$;
revoke all on function public.m3_demo_estado() from public,anon;
grant execute on function public.m3_demo_estado() to authenticated,service_role;
create function m3_demo.sessao_atual() returns boolean language plpgsql volatile security definer set search_path='' as $$
declare atual uuid;
begin
 select geracao into atual from m3_demo.estado where id=true;
 return coalesce(auth.jwt()->'app_metadata'->>'demo_generation','')=atual::text;
end;$$;
revoke all on function m3_demo.sessao_atual() from public,anon;
grant execute on function m3_demo.sessao_atual() to authenticated;
create function m3_demo.proteger_gravacao() returns trigger language plpgsql volatile security definer set search_path='' as $$
begin
 if auth.jwt() is not null and auth.role() is distinct from 'service_role' and coalesce(current_setting('m3_demo.seeding',true),'false')<>'true' and not m3_demo.sessao_atual() then raise exception 'Demonstração reiniciada. Reabra a área de demonstração para continuar.' using errcode='42501';end if;
 if tg_op='DELETE' then return old;end if;return new;
end;$$;
revoke all on function m3_demo.proteger_gravacao() from public,anon,authenticated;
do $install$ declare r record;begin
for r in select n.nspname,c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind='r' and ((n.nspname='public' and c.relname not in ('perfis','permissoes_ext','permissoes_modulo','m3_validacoes_tecnicas') and c.relname not like 'm3_lab_%') or n.nspname='m3_integracao') loop
 execute format('create trigger demo_sessao_atual before insert or update or delete on %I.%I for each row execute function m3_demo.proteger_gravacao()',r.nspname,r.relname);
end loop;
end;$install$;
create policy demo_storage_sessao_atual on storage.objects as restrictive for all to authenticated using(m3_demo.sessao_atual()) with check(m3_demo.sessao_atual());
-- Compatibility with the initial demo controller; skip if the base SQL includes rotation.
do $patch$ declare f text;begin
 select pg_get_functiondef('m3_demo.executar(text)'::regprocedure) into f;
 if strpos(f,'update m3_demo.estado set geracao=')>0 then return;end if;
 f:=replace(f,' if p_acao=''recriar'' then', ' update m3_demo.estado set geracao=gen_random_uuid() where id=true; perform set_config(''m3_demo.seeding'',''true'',true); if p_acao=''recriar'' then');
 f:=replace(f,' perform set_config(''request.jwt.claim.sub'',uid::text,true);',' perform set_config(''m3_demo.seeding'',''false'',true); perform set_config(''request.jwt.claim.sub'',uid::text,true);');
 execute f;
end;$patch$;

