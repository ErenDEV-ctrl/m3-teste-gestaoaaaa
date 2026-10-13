create function m3_integracao.compras_comando(p_acao text,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;n public.m3_registros_integrados;sc public.m3_solicitacoes_compra;
 v uuid;a_id uuid;it jsonb;oc_it jsonb;linha jsonb;ids text[]:=array[]::text[];q numeric;ja numeric;valor bigint:=0;central text;destino text;mapa text;saldo numeric;reservado numeric;d jsonb;unit integer;s text;bem public.m3_registros_integrados;patrimonial boolean;
begin
 select centro_estoque_id into central from m3_integracao.config;
 if p_acao='nf_importar' then
  select * into sc from public.m3_solicitacoes_compra where id=p->>'sc_id' for update;
  perform m3_integracao.exigir(found and sc.status in ('enviado_financeiro','aguardando_comprovante','financeiro_programado','pagamento_comprovado','finalizado'),'A NF exige uma OC aprovada');
  perform m3_integracao.autorizar(array['estoque','compras'],sc.projeto_id);
  perform m3_integracao.exigir(p->>'chave' ~ '^\d{44}$' and length(trim(p->>'numero'))>0 and length(trim(p->>'fornecedor'))>0 and jsonb_typeof(p->'itens')='array' and jsonb_array_length(p->'itens')>0,'NF incompleta');
  for it in select value from jsonb_array_elements(p->'itens') loop
   perform m3_integracao.exigir(length(it->>'id')>0 and not it->>'id'=any(ids),'Linhas fiscais repetidas');ids:=array_append(ids,it->>'id');
   select value into oc_it from jsonb_array_elements(sc.payload->'ordemCompra'->'itensConsolidados') where value->>'itemId'=it->>'oc_item_id';
   perform m3_integracao.exigir(found and lower(trim(oc_it->>'fornecedor'))=lower(trim(p->>'fornecedor')),'Item/fornecedor não corresponde à OC; concilie antes de receber');
   q:=(it->>'quantidade')::numeric;
   perform m3_integracao.exigir(q>0 and q<=(oc_it->>'qtd')::numeric and it->>'classificacao' in ('estoque','patrimonio','servico'),'Quantidade ou classificação inválida');
   perform m3_integracao.exigir(abs((it->>'valor_unitario')::numeric-(oc_it->>'precoUnitario')::numeric)<=0.01 and abs((it->>'total_centavos')::numeric-round(q*(it->>'valor_unitario')::numeric*100))<=1,'Preço/total fiscal diverge da OC');
   perform m3_integracao.centavos(it->'total_centavos');
   select coalesce(sum((x->>'quantidade')::numeric),0) into ja from public.m3_registros_integrados f cross join lateral jsonb_array_elements(f.dados->'itens') x where f.tipo='nf' and f.dados->>'sc_id'=sc.id and x->>'oc_item_id'=it->>'oc_item_id';
   select sum((x->>'quantidade')::numeric) into q from jsonb_array_elements(p->'itens') x where x->>'oc_item_id'=it->>'oc_item_id';
   perform m3_integracao.exigir(ja+q<=(oc_it->>'qtd')::numeric,'Notas vinculadas ultrapassam a quantidade aprovada');
   if it->>'classificacao'<>'servico' then
    perform m3_integracao.exigir(exists(select 1 from public.inv_itens where id=it->>'inventario_item_id'),'Mapeie a linha fiscal a um item do Inventário Dinâmico');
   end if;
   if it->>'classificacao'='patrimonio' then perform m3_integracao.exigir(q=trunc(q) and q<=100 and it->>'tipo_bem' in ('maquina','veiculo'),'Cada patrimônio deve representar uma unidade física');end if;
  end loop;
  return m3_integracao.criar('nf',sc.projeto_id,'aguardando_conferencia',jsonb_build_object('sc_id',sc.id,'chave',p->>'chave','numero',p->>'numero','serie_documento',p->>'serie_documento','fornecedor',p->>'fornecedor','cnpj',p->>'cnpj','itens',p->'itens','assinatura_verificada',false),null,'NFE:'||(p->>'chave'));
 end if;
 if p_acao='entrega_propor' then
  perform m3_integracao.autorizar(array['operacional','estoque'],p->>'projeto_id');
  perform m3_integracao.exigir((p->>'quantidade')::numeric>0 and exists(select 1 from public.inv_itens where id=p->>'inventario_item_id') and exists(select 1 from public.gdc_itens_centro where centro_id=p->>'projeto_id' and item_id=p->>'contrato_item_id'),'Material/quantidade não corresponde ao contrato');
  select lower(categoria) ~ '(equipamento|maquina|veiculo)' into patrimonial from public.inv_itens where id=p->>'inventario_item_id';
  if patrimonial then
   perform m3_integracao.exigir((p->>'quantidade')::numeric=trunc((p->>'quantidade')::numeric) and jsonb_typeof(p->'ativos_ids')='array' and jsonb_array_length(p->'ativos_ids')=(p->>'quantidade')::integer,'Identifique cada unidade PAT/FRT da entrega');
   for s in select jsonb_array_elements_text(p->'ativos_ids') loop
    perform m3_integracao.exigir(not s=any(ids),'Patrimônio repetido na distribuição');ids:=array_append(ids,s);
    select * into bem from public.m3_registros_integrados where id=s::uuid for update;
    perform m3_integracao.exigir(found and bem.tipo='ativo' and bem.status='disponivel' and bem.codigo is not null and bem.dados->>'local_tipo'='central' and bem.projeto_id=p->>'projeto_id' and bem.dados->>'inventario_item_id'=p->>'inventario_item_id','Bem indisponível, de outro projeto ou sem vínculo físico');
   end loop;
  end if;
  return m3_integracao.criar('entrega',p->>'projeto_id','proposta',jsonb_build_object('inventario_item_id',p->>'inventario_item_id','contrato_item_id',p->>'contrato_item_id','quantidade',(p->>'quantidade')::numeric,'quantidade_confirmada',0,'requisicao_id',p->>'requisicao_id','ativos_ids',coalesce(p->'ativos_ids','[]'::jsonb),'ativos_confirmados','[]'::jsonb));
 end if;
 select * into r from public.m3_registros_integrados where id=(p->>'id')::uuid for update;
 perform m3_integracao.exigir(found,'Registro não encontrado');
 if p_acao in ('nf_receber','servico_validar') then
  perform m3_integracao.autorizar(case when p_acao='servico_validar' then array['operacional','financeiro'] else array['estoque'] end,r.projeto_id);
  perform m3_integracao.exigir(r.tipo='nf' and length(trim(p->>'evidencia'))>0 and length(trim(p->>'recebedor'))>0 and jsonb_array_length(p->'itens')>0,'Conferência, recebedor e comprovante obrigatórios');
  select * into sc from public.m3_solicitacoes_compra where id=r.dados->>'sc_id' for update;
  perform m3_integracao.exigir(sc.status in ('enviado_financeiro','aguardando_comprovante','financeiro_programado','pagamento_comprovado','finalizado'),'OC não está aprovada');
  if p_acao='nf_receber' then perform m3_integracao.exigir(central is not null and exists(select 1 from public.inv_centros_custo where id=central and ativo),'Configure o Almoxarifado Central antes de receber');end if;
  v:=m3_integracao.criar('recebimento',r.projeto_id,'confirmado',jsonb_build_object('nf_id',r.id,'sc_id',sc.id,'itens',p->'itens','recebedor',p->>'recebedor','comprovante',p->>'evidencia','modalidade',p_acao),r.id);
  for linha in select value from jsonb_array_elements(p->'itens') loop
   perform m3_integracao.exigir(not linha->>'id'=any(ids),'Linha repetida no recebimento');ids:=array_append(ids,linha->>'id');
   select value into it from jsonb_array_elements(r.dados->'itens') where value->>'id'=linha->>'id';
   perform m3_integracao.exigir(found,'Linha não pertence à NF');
   perform m3_integracao.exigir((p_acao='servico_validar')=(it->>'classificacao'='servico'),'Serviço exige validação de execução; material exige recebimento físico');
   q:=(linha->>'quantidade')::numeric;
   select coalesce(sum((x->>'quantidade')::numeric),0) into ja from public.m3_registros_integrados re cross join lateral jsonb_array_elements(re.dados->'itens') x where re.tipo='recebimento' and re.origem_id=r.id and re.id<>v and x->>'id'=linha->>'id';
   perform m3_integracao.exigir(q>0 and ja+q<=(it->>'quantidade')::numeric,'Recebimento excede a quantidade fiscal');
   valor:=valor+round(q*(it->>'valor_unitario')::numeric*100)::bigint;
   if p_acao='nf_receber' then
    insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por)
    values('M3R:'||v::text||':'||(linha->>'id'),it->>'inventario_item_id',central,'entrada',q,(it->>'valor_unitario')::numeric,current_date,p->>'recebedor');
    if it->>'classificacao'='patrimonio' then
     perform m3_integracao.exigir(q=trunc(q) and q<=100,'Quantidade patrimonial inválida');
     for unit in 1..q::integer loop
      a_id:=m3_integracao.criar('ativo',r.projeto_id,'disponivel',jsonb_build_object('descricao',it->>'descricao','tipo_bem',it->>'tipo_bem','propriedade','proprio','valor_centavos',round((it->>'valor_unitario')::numeric*100)::bigint,'pagador_id',r.projeto_id,'local_tipo','central','documentacao_pendente',true,'recebimento_id',v,'nf_id',r.id,'origem_cadastro','compra_recebida','inventario_item_id',it->>'inventario_item_id'),v,'UNIDADE:'||v||':'||(linha->>'id')||':'||unit);
      update public.m3_registros_integrados set codigo=m3_integracao.codigo('PAT'),codigo_frota=case when it->>'tipo_bem'='veiculo' then m3_integracao.codigo('FRT') end where id=a_id;
     end loop;
    end if;
   end if;
  end loop;
  select * into n from public.m3_registros_integrados where referencia='OC:'||sc.id for update;
  perform m3_integracao.exigir(found,'Compromisso financeiro da OC não foi conciliado');
  perform m3_integracao.exigir(coalesce((n.dados->>'realizado')::bigint,0)+valor<=(n.dados->>'comprometido')::bigint,'Recebimento ultrapassa o compromisso financeiro');
  perform m3_integracao.alterar(n.id,n.status,n.dados||jsonb_build_object('realizado',coalesce((n.dados->>'realizado')::bigint,0)+valor));
  s:='recebida'; -- Determine completion from all fiscal lines, not the presence of a document.
  for it in select value from jsonb_array_elements(r.dados->'itens') loop
   select coalesce(sum((x->>'quantidade')::numeric),0) into ja from public.m3_registros_integrados re cross join lateral jsonb_array_elements(re.dados->'itens') x where re.tipo='recebimento' and re.origem_id=r.id and x->>'id'=it->>'id';
   if ja<(it->>'quantidade')::numeric then s:='recebida_parcial';end if;
  end loop;
  perform m3_integracao.alterar(r.id,s,r.dados);return v;
 elsif p_acao='entrega_aceitar' then
  perform m3_integracao.autorizar(array['operacional'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='entrega' and r.status='proposta','Entrega sem proposta');
  perform m3_integracao.alterar(r.id,'aceita',r.dados||jsonb_build_object('aceito_por',auth.uid()));
 elsif p_acao='entrega_liberar' then
  perform m3_integracao.autorizar(array['estoque'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='entrega' and r.status='aceita' and central is not null,'Aceite do projeto e Central configurado são obrigatórios');
  perform 1 from public.inv_itens where id=r.dados->>'inventario_item_id' for update;
  select coalesce(sum(case when tipo='entrada' then quantidade else -quantidade end),0) into saldo from public.inv_movimentacoes where item_id=r.dados->>'inventario_item_id' and centro_id=central;
  select coalesce(sum((dados->>'quantidade')::numeric),0) into reservado from public.m3_registros_integrados where tipo='entrega' and status='reservada' and dados->>'inventario_item_id'=r.dados->>'inventario_item_id';
  perform m3_integracao.exigir(saldo-reservado>=(r.dados->>'quantidade')::numeric,'Saldo físico central insuficiente após reservas');
  select i.saldo into saldo from public.gdc_itens_centro i where i.centro_id=r.projeto_id and i.item_id=r.dados->>'contrato_item_id' for update;
  select coalesce(sum((dados->>'quantidade')::numeric-coalesce((dados->>'quantidade_confirmada')::numeric,0)),0) into reservado from public.m3_registros_integrados where tipo='entrega' and status in ('reservada','em_transito','parcial') and projeto_id=r.projeto_id and dados->>'contrato_item_id'=r.dados->>'contrato_item_id';
  perform m3_integracao.exigir(saldo-reservado>=(r.dados->>'quantidade')::numeric,'Saldo contratual insuficiente após reservas');
  for s in select jsonb_array_elements_text(coalesce(r.dados->'ativos_ids','[]'::jsonb)) loop
   select * into bem from public.m3_registros_integrados where id=s::uuid for update;
   perform m3_integracao.exigir(bem.status='disponivel' and bem.dados->>'local_tipo'='central','Unidade já reservada ou indisponível');
   perform m3_integracao.alterar(bem.id,'reservado',bem.dados||jsonb_build_object('entrega_id',r.id));
  end loop;
  perform m3_integracao.alterar(r.id,'reservada',r.dados||jsonb_build_object('liberado_por',auth.uid()));
 elsif p_acao='entrega_expedir' then
  perform m3_integracao.autorizar(array['estoque'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='entrega' and r.status='reservada' and length(trim(p->>'evidencia'))>0,'Entrega sem reserva/liberação/comprovante');
  perform 1 from public.inv_itens where id=r.dados->>'inventario_item_id' for update;
  select coalesce(sum(case when tipo='entrada' then quantidade else -quantidade end),0) into saldo from public.inv_movimentacoes where item_id=r.dados->>'inventario_item_id' and centro_id=central;
  perform m3_integracao.exigir(saldo>=(r.dados->>'quantidade')::numeric,'O saldo físico mudou depois da reserva; concilie antes de expedir');
  insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por)
  values('M3E:'||r.id,r.dados->>'inventario_item_id',central,'saida',(r.dados->>'quantidade')::numeric,0,current_date,p->>'evidencia');
  for s in select jsonb_array_elements_text(coalesce(r.dados->'ativos_ids','[]'::jsonb)) loop
   select * into bem from public.m3_registros_integrados where id=s::uuid for update;
   perform m3_integracao.exigir(bem.status='reservado' and bem.dados->>'entrega_id'=r.id::text,'Reserva individual divergente');
   perform m3_integracao.alterar(bem.id,'em_transito',bem.dados||jsonb_build_object('local_tipo','transito'));
  end loop;
  perform m3_integracao.alterar(r.id,'em_transito',r.dados||jsonb_build_object('expedicao_evidencia',p->>'evidencia','expedido_em',now()));
 elsif p_acao='entrega_confirmar' then
  perform m3_integracao.autorizar(array['estoque'],r.projeto_id);
  q:=(p->>'quantidade')::numeric;
  perform m3_integracao.exigir(r.tipo='entrega' and r.status in ('em_transito','parcial') and q>0 and q+coalesce((r.dados->>'quantidade_confirmada')::numeric,0)<=(r.dados->>'quantidade')::numeric and length(trim(p->>'evidencia'))>0 and length(trim(p->>'recebedor'))>0,'Recebedor, comprovante e quantidade válida são obrigatórios');
  if jsonb_array_length(coalesce(r.dados->'ativos_ids','[]'::jsonb))>0 then
   perform m3_integracao.exigir(q=trunc(q) and jsonb_typeof(p->'ativos_recebidos')='array' and jsonb_array_length(p->'ativos_recebidos')=q::integer,'Confirme quais patrimônios foram recebidos');
   for s in select jsonb_array_elements_text(p->'ativos_recebidos') loop
    perform m3_integracao.exigir(not s=any(ids) and (r.dados->'ativos_ids') ? s and not (r.dados->'ativos_confirmados') ? s,'Patrimônio repetido ou fora da entrega');ids:=array_append(ids,s);
    select * into bem from public.m3_registros_integrados where id=s::uuid for update;
    perform m3_integracao.exigir(bem.status='em_transito' and bem.dados->>'entrega_id'=r.id::text,'Bem não está em trânsito nesta entrega');
    update public.m3_registros_integrados set status='disponivel',projeto_local_id=r.projeto_id,dados=bem.dados||jsonb_build_object('local_tipo','projeto'),atualizado_por=auth.uid(),atualizado_em=now() where id=bem.id;
   end loop;
  end if;
  select centro_inventario_id into mapa from m3_integracao.mapa_centros where projeto_id=r.projeto_id;
  perform m3_integracao.exigir(mapa is not null,'Mapeie o projeto ao centro do Inventário');
  a_id:=gen_random_uuid();
  insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por)
  values('M3D:'||a_id,r.dados->>'inventario_item_id',mapa,'entrada',q,0,current_date,p->>'recebedor');
  insert into public.gdc_lancamentos(id,centro_id,item_id,tipo,quantidade,valor_unitario,data)
  values('M3D:'||a_id,r.projeto_id,r.dados->>'contrato_item_id','saida',q,0,current_date);
  ja:=q+coalesce((r.dados->>'quantidade_confirmada')::numeric,0);
  perform m3_integracao.alterar(r.id,case when ja=(r.dados->>'quantidade')::numeric then 'confirmada' else 'parcial' end,r.dados||jsonb_build_object('quantidade_confirmada',ja,'ultimo_comprovante',p->>'evidencia','ultimo_recebedor',p->>'recebedor','ativos_confirmados',coalesce(r.dados->'ativos_confirmados','[]'::jsonb)||coalesce(p->'ativos_recebidos','[]'::jsonb)));
 else raise exception 'Ação de recebimento/distribuição desconhecida';end if;
 return r.id;
end;$$;
