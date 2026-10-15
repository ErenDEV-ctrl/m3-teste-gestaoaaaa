-- LAB ONLY: huovujsybpvfttsjylvs. Retain pre-demo private files as backup.
do $laboratorio$ begin if not exists(select 1 from auth.users where id='b2000000-0000-4000-8000-000000000001'::uuid and email='m3-hml-1@example.invalid') then raise exception 'Script exclusivo do laboratorio M3; execucao recusada' using errcode='22023';end if;end;$laboratorio$;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('financeiro-documentos','financeiro-documentos',false,15728640,array['application/pdf','image/png','image/jpeg','image/webp','application/octet-stream']) on conflict(id) do nothing;
create policy demo_financeiro_select on storage.objects for select to authenticated using(bucket_id='financeiro-documentos' and private.usuario_admin());
create policy demo_financeiro_insert on storage.objects for insert to authenticated with check(bucket_id='financeiro-documentos' and private.usuario_admin());
create policy demo_financeiro_delete on storage.objects for delete to authenticated using(bucket_id='financeiro-documentos' and private.usuario_admin());
create table m3_demo.arquivos_anteriores as select bucket_id,name from storage.objects;
alter table m3_demo.arquivos_anteriores enable row level security;
revoke all on m3_demo.arquivos_anteriores from public,anon,authenticated;
create function m3_demo.arquivos() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is distinct from 'b2000000-0000-4000-8000-000000000001'::uuid or not private.usuario_admin() then raise exception 'Acesso negado' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('bucket_id',o.bucket_id,'name',o.name)) from storage.objects o where o.bucket_id in ('m3-documentos','financeiro-documentos','m3-solicitacoes') and not exists(select 1 from m3_demo.arquivos_anteriores a where a.bucket_id=o.bucket_id and a.name=o.name)),'[]');
end;$$;
revoke all on function m3_demo.arquivos() from public,anon;
grant execute on function m3_demo.arquivos() to authenticated;
create function public.m3_demo_arquivos() returns jsonb language sql security invoker set search_path='' as $$select m3_demo.arquivos()$$;
revoke all on function public.m3_demo_arquivos() from public,anon;
grant execute on function public.m3_demo_arquivos() to authenticated;


CREATE OR REPLACE FUNCTION m3_demo.arquivos()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$begin if auth.uid() is distinct from 'b2000000-0000-4000-8000-000000000001'::uuid or not private.usuario_admin() then raise exception 'Acesso negado' using errcode='42501';end if;return coalesce((select jsonb_agg(jsonb_build_object('bucket_id',o.bucket_id,'name',o.name)) from storage.objects o where o.bucket_id in ('m3-documentos','financeiro-documentos','m3-solicitacoes','m3-notas-fiscais') and not exists(select 1 from m3_demo.arquivos_anteriores a where a.bucket_id=o.bucket_id and a.name=o.name)),'[]');end;$function$

