-- PDF documents are private and never change fiscal quantities or stock.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('m3-notas-fiscais','m3-notas-fiscais',false,15728640,array['application/pdf']) on conflict(id) do nothing;
create or replace function m3_integracao.nf_documento_acesso(p_id text,p_escrever boolean default false) returns boolean language sql stable security definer set search_path='' as $$
select m3_integracao.ativo() and exists(select 1 from public.m3_registros_integrados r where r.id::text=p_id and r.tipo='nf' and m3_integracao.projeto(r.projeto_id) and m3_integracao.setor(case when p_escrever then array['estoque','compras'] else array['estoque','compras','financeiro','diretoria','operacional'] end) and exists(select 1 from public.perfis p where p.id=auth.uid() and p.papel<>'consulta'));
$$;
revoke all on function m3_integracao.nf_documento_acesso(text,boolean) from public,anon;
grant execute on function m3_integracao.nf_documento_acesso(text,boolean) to authenticated;
create policy nf_pdf_ler on storage.objects for select to authenticated using(bucket_id='m3-notas-fiscais' and split_part(name,'/',1)='nf' and m3_integracao.nf_documento_acesso(split_part(name,'/',2),false));
create policy nf_pdf_inserir on storage.objects for insert to authenticated with check(bucket_id='m3-notas-fiscais' and split_part(name,'/',1)='nf' and split_part(name,'/',3)=auth.uid()::text and split_part(name,'/',4)~'^[a-f0-9]{64}\.pdf$' and m3_integracao.nf_documento_acesso(split_part(name,'/',2),true));
create or replace function m3_integracao.nf_documento(p_id uuid,p_acao text,p_dados jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados; a jsonb; path text:=p_dados->>'path'; h text:=p_dados->>'hash'; doc jsonb;
begin
 perform m3_integracao.exigir(m3_integracao.nf_documento_acesso(p_id::text,p_acao='anexar'),'Nota sem acesso');
 select * into r from public.m3_registros_integrados where id=p_id for update;
 a:=coalesce(r.dados->'anexos_pdf','[]'::jsonb);
 if p_acao='listar' then return a;end if;
 perform m3_integracao.exigir(p_acao='anexar' and h~'^[a-f0-9]{64}$' and path='nf/'||p_id::text||'/'||auth.uid()::text||'/'||h||'.pdf' and length(trim(p_dados->>'nome')) between 1 and 200,'Anexo inválido');
 if exists(select 1 from jsonb_array_elements(a) x where x->>'hash'=h) then return a;end if;
 perform m3_integracao.exigir(jsonb_array_length(a)<10,'Limite de 10 PDFs por nota');
 perform m3_integracao.exigir(exists(select 1 from storage.objects o where o.bucket_id='m3-notas-fiscais' and o.name=path and o.metadata->>'mimetype'='application/pdf' and (o.metadata->>'size')::bigint between 1 and 15728640),'PDF não encontrado ou inválido');
 doc:=jsonb_build_object('path',path,'hash',h,'nome',p_dados->>'nome','autor_id',auth.uid(),'criado_em',now());
 update public.m3_registros_integrados set dados=jsonb_set(dados,'{anexos_pdf}',a||jsonb_build_array(doc)),atualizado_em=now() where id=p_id;
 insert into public.m3_eventos_integrados(registro_id,projeto_id,usuario_id,acao,depois,evidencia) values(p_id,r.projeto_id,auth.uid(),'nf_pdf_anexar',doc,'PDF anexado à NF '||coalesce(r.dados->>'numero',''));
 return a||jsonb_build_array(doc);
end;$$;
revoke all on function m3_integracao.nf_documento(uuid,text,jsonb) from public,anon,authenticated;
create or replace function public.m3_nf_documento(p_id uuid,p_acao text,p_dados jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$select m3_integracao.nf_documento(p_id,p_acao,p_dados)$$;
revoke all on function public.m3_nf_documento(uuid,text,jsonb) from public,anon;
grant execute on function m3_integracao.nf_documento(uuid,text,jsonb),public.m3_nf_documento(uuid,text,jsonb) to authenticated;

