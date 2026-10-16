-- Adds validation only; existing requests, balances and movements are unchanged.
create or replace function m3_integracao.solicitacao_prazo_guard()
returns trigger language plpgsql security invoker set search_path='' as $$
declare ds date; de date;
begin
 if tg_op='UPDATE' then
  if (new.payload->'dataSolicitacao') is distinct from (old.payload->'dataSolicitacao')
   or (new.payload->'dataPrevistaEntrega') is distinct from (old.payload->'dataPrevistaEntrega')
   or (new.payload->'observacao') is distinct from (old.payload->'observacao') then
   raise exception using errcode='23514',message='Datas e observações da solicitação original são imutáveis';
  end if;
  return new;
 end if;
 -- Compatibility with earlier clients and uniform requests, which use their own workflow.
 if not (new.payload ?| array['dataSolicitacao','dataPrevistaEntrega','observacao']) then return new;end if;
 if coalesce(jsonb_typeof(new.payload->'dataSolicitacao'),'')<>'string'
 or coalesce(jsonb_typeof(new.payload->'dataPrevistaEntrega'),'')<>'string'
 or coalesce(new.payload->>'dataSolicitacao','')!~'^\d{4}-\d{2}-\d{2}$'
 or coalesce(new.payload->>'dataPrevistaEntrega','')!~'^\d{4}-\d{2}-\d{2}$'
 or coalesce(jsonb_typeof(new.payload->'observacao'),'string')<>'string'
 or length(coalesce(new.payload->>'observacao',''))>2000 then
 raise exception using errcode='23514',message='Informe datas válidas e observação de até 2.000 caracteres';end if;
 begin ds:=(new.payload->>'dataSolicitacao')::date;de:=(new.payload->>'dataPrevistaEntrega')::date;
 exception when datetime_field_overflow or invalid_datetime_format then
 raise exception using errcode='23514',message='Data da solicitação ou previsão de entrega inválida';end;
 if de<ds then raise exception using errcode='23514',message='A previsão de entrega não pode anteceder a solicitação';end if;
 return new;
end;$$;
revoke all on function m3_integracao.solicitacao_prazo_guard() from public,anon,authenticated;
create trigger m3_solicitacao_prazo before insert or update on public.m3_requisicoes_estoque
for each row execute function m3_integracao.solicitacao_prazo_guard();

