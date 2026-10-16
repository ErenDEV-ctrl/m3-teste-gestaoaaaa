create unique index oc_comprovante_pagamento_unico on m3_integracao.oc_documentos(hash) where tipo='pagamento';
create function m3_integracao.oc_proposta_deletavel(path text) returns boolean language sql stable security definer set search_path='' as $$
select m3_integracao.ativo() and not exists(select 1 from m3_integracao.ordens_fornecedor o cross join lateral jsonb_array_elements(o.itens)x join public.m3_documentos d on d.id::text=x->>'documento_proposta_id' where d.storage_path=path);
$$;
revoke all on function m3_integracao.oc_proposta_deletavel(text) from public,anon;grant execute on function m3_integracao.oc_proposta_deletavel(text) to authenticated;
create policy oc_preservar_proposta on storage.objects as restrictive for delete to authenticated using(bucket_id<>'m3-documentos' or m3_integracao.oc_proposta_deletavel(name));
