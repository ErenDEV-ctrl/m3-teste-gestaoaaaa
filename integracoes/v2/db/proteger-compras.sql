create function m3_integracao.proteger_compra() returns trigger
language plpgsql security definer set search_path='' as $$
declare p public.perfis; total numeric; itens jsonb;
begin
 if not (select ativo from m3_integracao.config) then return new;end if;
 select * into p from public.perfis where id=auth.uid() and ativo;
 if not found or p.papel='consulta' then raise insufficient_privilege using message='Operação exige usuário ativo com permissão de escrita';end if;
 if not m3_integracao.projeto(new.projeto_id) then raise insufficient_privilege using message='Projeto não autorizado';end if;
 if tg_op='INSERT' then
  if not m3_integracao.setor(array['estoque','compras']) then raise insufficient_privilege using message='Abertura de SC exige Estoque ou Compras';end if;
  return new;
 end if;
 if new.projeto_id is distinct from old.projeto_id or new.solicitante_id is distinct from old.solicitante_id or new.requisicao_origem_id is distinct from old.requisicao_origem_id then
  raise check_violation using message='Origem e solicitante da SC não podem ser reescritos';
 end if;
 if old.status in ('enviado_financeiro','financeiro_programado','aguardando_comprovante','pagamento_comprovado','finalizado') and (
  new.payload->'ordemCompra'->'itensConsolidados' is distinct from old.payload->'ordemCompra'->'itensConsolidados' or
  new.payload->'ordemCompra'->'valorTotal' is distinct from old.payload->'ordemCompra'->'valorTotal') then
  raise check_violation using message='Valores e itens aprovados exigem revisão formal; edição direta negada';
 end if;
 if old.status='oc_gerada' and new.status in ('enviado_financeiro','recusado_diretoria') then
  if not m3_integracao.setor(array['diretoria']) then raise insufficient_privilege using message='Parecer da OC exige Diretoria';end if;
 elsif old.status in ('enviado_financeiro','aguardando_comprovante','financeiro_programado','pagamento_comprovado','finalizado') then
  if not m3_integracao.setor(array['financeiro']) then raise insufficient_privilege using message='Etapa financeira exige Financeiro';end if;
 else
  if not m3_integracao.setor(array['compras']) then raise insufficient_privilege using message='Cotação e geração de OC exigem Compras';end if;
 end if;
 if new.status in ('oc_gerada','enviado_financeiro') then
  itens:=new.payload->'ordemCompra'->'itensConsolidados';
  if jsonb_typeof(itens) is distinct from 'array' or jsonb_array_length(itens)=0 then raise check_violation using message='OC sem itens';end if;
  if exists(select 1 from jsonb_array_elements(itens)i where coalesce((i->>'qtd')::numeric,0)<=0 or coalesce((i->>'precoUnitario')::numeric,0)<0 or nullif(i->>'itemId','') is null) then
   raise check_violation using message='Item da OC sem quantidade, preço ou referência válidos';
  end if;
  select sum(round((i->>'qtd')::numeric*(i->>'precoUnitario')::numeric*100)) into total from jsonb_array_elements(itens)i;
  if total<=0 or total is distinct from round((new.payload->'ordemCompra'->>'valorTotal')::numeric*100) then
   raise check_violation using message='Total da OC não corresponde aos itens';
  end if;
 end if;
 return new;
end;$$;
revoke all on function m3_integracao.proteger_compra() from public,anon,authenticated;
create trigger m3_proteger_compra before insert or update on public.m3_solicitacoes_compra for each row execute function m3_integracao.proteger_compra();
