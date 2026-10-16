create function m3_integracao.oc_documento_pode_ler(proj text,tipo text) returns boolean language sql stable security definer set search_path='' as $$
select m3_integracao.oc_ler(proj) and tipo in ('recebimento','nf','pagamento') and (tipo<>'pagamento' or m3_integracao.setor(array['financeiro','diretoria']) or (m3_integracao.setor(array['compras']) and private.usuario_tem_permissao('compras_envio','visualizar')));
$$;
revoke all on function m3_integracao.oc_documento_pode_ler(text,text) from public,anon,authenticated;
