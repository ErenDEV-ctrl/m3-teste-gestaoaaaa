insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('m3-ordens-compra','m3-ordens-compra',false,10485760,array['application/pdf','image/jpeg','image/png']) on conflict(id) do nothing;
create function m3_integracao.oc_arquivo_acesso(path text,escrever boolean) returns boolean language plpgsql stable security definer set search_path='' as $$
declare o m3_integracao.ordens_fornecedor;tipo text:=split_part(path,'/',2);
begin
 if split_part(path,'/',1)!~'^[a-f0-9-]{36}$' then return false;end if;
 select * into o from m3_integracao.ordens_fornecedor where id::text=split_part(path,'/',1);
 if not found or not m3_integracao.oc_ler(o.projeto_id) then return false;end if;
 if not escrever then return m3_integracao.oc_documento_pode_ler(o.projeto_id,tipo);end if;
 return o.status='aprovada' and split_part(path,'/',3)=auth.uid()::text and split_part(path,'/',4)~'^[a-f0-9]{64}\.(pdf|jpg|png)$'
 and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta')
 and case when tipo='pagamento' then m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','editar')
 when tipo in ('recebimento','nf') then (m3_integracao.setor(array['estoque']) and private.usuario_tem_permissao('inventario','inserir')) or (m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','editar')) else false end;
end;$$;
revoke all on function m3_integracao.oc_arquivo_acesso(text,boolean) from public,anon;grant execute on function m3_integracao.oc_arquivo_acesso(text,boolean) to authenticated;
create policy oc_arquivo_ler on storage.objects for select to authenticated using(bucket_id='m3-ordens-compra' and m3_integracao.oc_arquivo_acesso(name,false));
create policy oc_arquivo_inserir on storage.objects for insert to authenticated with check(bucket_id='m3-ordens-compra' and m3_integracao.oc_arquivo_acesso(name,true));
