create function m3_integracao.financeiro_comando(p_acao text,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;a public.m3_registros_integrados;v uuid;d jsonb;linha jsonb;c bigint;x bigint;y bigint;soma bigint:=0;chaves text[]:=array[]::text[];periodo date;s text;
begin
 if p_acao in ('operacao_registrar','receita_registrar','orcamento_registrar') then
  perform m3_integracao.autorizar(array['financeiro'],p->>'projeto_id');
  perform m3_integracao.exigir(length(trim(p->>'referencia'))>0 and length(trim(p->>'evidencia'))>0,'Referência e documentação obrigatórias');
  periodo:=(p->>'periodo')::date;
  perform m3_integracao.exigir(periodo=date_trunc('month',periodo)::date,'Use o primeiro dia do mês de referência');
  if p_acao='operacao_registrar' then
   perform m3_integracao.exigir(p->>'natureza' in ('operacional','depreciacao','estoque','ativo'),'Classificação financeira inválida');
   c:=m3_integracao.centavos(p->'comprometido');x:=m3_integracao.centavos(p->'realizado');y:=m3_integracao.centavos(p->'pago');
   perform m3_integracao.exigir((p->>'natureza'='depreciacao' and c=0 and y=0) or (x<=c and y<=x),'Estágios inconsistentes; registre adiantamentos separadamente');
   if p->>'ativo_id' is not null then
    select * into a from public.m3_registros_integrados where id=(p->>'ativo_id')::uuid for update;
    perform m3_integracao.exigir(found and a.tipo='ativo' and a.codigo is not null,'Bem não homologado');
    perform m3_integracao.exigir(p->>'projeto_id'=case when p->>'natureza'='depreciacao' then a.projeto_id else a.dados->>'pagador_id' end,'Projeto pagador/origem diverge da responsabilidade registrada');
   end if;
   if p->>'natureza'='depreciacao' then perform m3_integracao.exigir(a.id is not null and a.dados->>'propriedade'='proprio' and a.dados->>'valor_validado_por' is not null,'Depreciação exige patrimônio próprio e valor validado');end if;
   d:=jsonb_build_object('natureza',p->>'natureza','comprometido',c,'realizado',x,'pago',y,'ativo_id',p->>'ativo_id','periodo',periodo,'evidencia',p->>'evidencia','pendente_atribuicao',coalesce((p->>'compartilhada')::boolean,false));
   return m3_integracao.criar('operacao',p->>'projeto_id','validada',d,a.id,case when p->>'natureza'='depreciacao' then 'DEP:'||a.id||':'||periodo else 'DESPESA:'||trim(p->>'referencia') end);
  elsif p_acao='receita_registrar' then
   d:=jsonb_build_object('prevista',m3_integracao.centavos(p->'prevista'),'realizada',m3_integracao.centavos(p->'realizada'),'faturada',m3_integracao.centavos(p->'faturada'),'recebida',m3_integracao.centavos(p->'recebida'),'periodo',periodo,'evidencia',p->>'evidencia','validada_por',auth.uid());
   return m3_integracao.criar('receita',p->>'projeto_id','validada',d,null,'RECEITA:'||(p->>'projeto_id')||':'||trim(p->>'referencia'));
  else
   d:=jsonb_build_object('valor_centavos',m3_integracao.centavos(p->'valor_centavos'),'periodo',periodo,'evidencia',p->>'evidencia');
   return m3_integracao.criar('orcamento',p->>'projeto_id','aprovado',d,null,'ORCAMENTO:'||(p->>'projeto_id')||':'||periodo);
  end if;
 end if;
 select * into r from public.m3_registros_integrados where id=(p->>'id')::uuid for update;
 perform m3_integracao.exigir(found and r.tipo='operacao','Selecione uma operação financeira');
 perform m3_integracao.autorizar(array['financeiro'],r.projeto_id);
 perform m3_integracao.exigir(length(trim(p->>'evidencia'))>0,'Evidência financeira obrigatória');
 if p_acao='operacao_classificar' then
  perform m3_integracao.exigir(r.referencia like 'OC:%','Esta classificação é exclusiva da obrigação de uma OC');
  select coalesce(round(sum((linha->>'quantidade')::numeric*(fiscal->>'valor_unitario')::numeric*100)),0)::bigint into soma
  from public.m3_registros_integrados re join public.m3_registros_integrados nf on nf.id=re.origem_id
  cross join lateral jsonb_array_elements(re.dados->'itens') linha
  join lateral jsonb_array_elements(nf.dados->'itens') fiscal on fiscal->>'id'=linha->>'id'
  where re.tipo='recebimento' and re.dados->>'sc_id'=r.dados->>'sc_id' and fiscal->>'classificacao'='servico';
  perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('natureza','misto','custo_operacional_centavos',soma,'classificacao_evidencia',p->>'evidencia','classificacao_validada_por',auth.uid()));
 elsif p_acao='operacao_ratear' then
  perform m3_integracao.exigir(r.dados->>'ativo_id' is null and r.dados->>'natureza' in ('operacional','misto') and jsonb_typeof(p->'linhas')='array' and jsonb_array_length(p->'linhas')>=2,'Rateio exige operação compartilhada e ao menos dois beneficiários');
  for linha in select value from jsonb_array_elements(p->'linhas') loop
   perform m3_integracao.exigir(m3_integracao.projeto(linha->>'projeto_id') and exists(select 1 from public.gdc_centros_custo where id=linha->>'projeto_id'),'Projeto de rateio não autorizado');
   s:=(linha->>'projeto_id')||':'||coalesce(linha->>'ativo_id','');
   perform m3_integracao.exigir(not s=any(chaves),'Beneficiário repetido');chaves:=array_append(chaves,s);
   soma:=soma+m3_integracao.centavos(linha->'valor_centavos');
   if linha->>'ativo_id' is not null then
    select * into a from public.m3_registros_integrados where id=(linha->>'ativo_id')::uuid;
    perform m3_integracao.exigir(found and a.tipo='ativo' and a.codigo is not null and linha->>'projeto_id'=a.dados->>'pagador_id','Bem/projeto pagador de rateio inválido');
   end if;
  end loop;
  perform m3_integracao.exigir(soma=case when r.dados->>'natureza'='misto' then (r.dados->>'custo_operacional_centavos')::bigint else (r.dados->>'realizado')::bigint end,'O rateio deve reconciliar exatamente o custo operacional distribuível');
  perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('rateio',p->'linhas','rateio_evidencia',p->>'evidencia','rateio_autorizado_por',auth.uid(),'pendente_atribuicao',false));
 elsif p_acao='operacao_pagar' then
  perform m3_integracao.exigir(r.referencia not like 'OC:%','Pagamentos de OC usam as parcelas e comprovantes do Financeiro existente');
  y:=m3_integracao.centavos(p->'valor_centavos');
  perform m3_integracao.exigir(y>0 and y+coalesce((r.dados->>'pago')::bigint,0)<=(r.dados->>'realizado')::bigint,'Pagamento acima da obrigação realizada');
  perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('pago',y+coalesce((r.dados->>'pago')::bigint,0),'ultimo_comprovante',p->>'evidencia'));
 else raise exception 'Ação financeira desconhecida';end if;
 return r.id;
end;$$;

create function m3_integracao.compromisso_oc() returns trigger language plpgsql security definer set search_path='' as $$
declare v uuid;c bigint;begin
 if not (select ativo from m3_integracao.config) then return new;end if;
 if new.status='enviado_financeiro' and old.status='oc_gerada' then
  c:=round((new.payload->'ordemCompra'->>'valorTotal')::numeric*100)::bigint;
  perform m3_integracao.exigir(c>0 and jsonb_array_length(new.payload->'ordemCompra'->'itensConsolidados')>0,'OC sem itens/valor aprovados');
  if not exists(select 1 from public.m3_registros_integrados where referencia='OC:'||new.id) then
   perform set_config('m3.acao','oc_aprovada',true);perform set_config('m3.evidencia','Aprovação da OC '||new.codigo_oc,true);
   v:=m3_integracao.criar('operacao',new.projeto_id,'comprometida',jsonb_build_object('sc_id',new.id,'sc_codigo',new.codigo_sc,'oc_codigo',new.codigo_oc,'natureza','pendente_classificacao','comprometido',c,'realizado',0,'pago',0,'periodo',date_trunc('month',now())::date),null,'OC:'||new.id);
  end if;
 end if;
 return new;end;$$;
create trigger m3_compromisso_oc after update on public.m3_solicitacoes_compra for each row execute function m3_integracao.compromisso_oc();

create function m3_integracao.pagamento_legado() returns trigger language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;total bigint;begin
 if not (select ativo from m3_integracao.config) then return new;end if;
 select * into r from public.m3_registros_integrados where tipo='operacao' and dados->>'sc_codigo'=new.sc_codigo for update;
 if not found then return new;end if;
 if new.status='paga' then
  perform m3_integracao.exigir(new.data_pagamento is not null and exists(select 1 from public.financeiro_documentos where parcela_id=new.id and lower(tipo) like '%comprovante%'),'Parcela exige data e comprovante de pagamento');
 end if;
 select coalesce(round(sum(valor)*100),0)::bigint into total from public.financeiro_parcelas where sc_codigo=new.sc_codigo and status='paga';
 perform m3_integracao.exigir(total<=coalesce((r.dados->>'realizado')::bigint,0),'Pagamento acima do recebimento/serviço validado');
 perform set_config('m3.acao','pagamento_conciliado',true);perform set_config('m3.evidencia','Parcelas e documentos da conta '||new.sc_codigo,true);
 perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('pago',total));return new;end;$$;
create trigger m3_pagamento_integrado after insert or update on public.financeiro_parcelas for each row execute function m3_integracao.pagamento_legado();

create function m3_integracao.finalizacao_compra() returns trigger language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;begin
 if new.status='finalizado' and old.status<>'finalizado' and (select ativo from m3_integracao.config) then
  select * into r from public.m3_registros_integrados where referencia='OC:'||new.id;
  if found then perform m3_integracao.exigir((r.dados->>'realizado')::bigint=(r.dados->>'comprometido')::bigint and (r.dados->>'pago')::bigint=(r.dados->>'realizado')::bigint,'Compra exige recebimento/execução e quitação integral antes da finalização');end if;
 end if;return new;end;$$;
create trigger m3_finalizacao_integrada before update on public.m3_solicitacoes_compra for each row execute function m3_integracao.finalizacao_compra();
