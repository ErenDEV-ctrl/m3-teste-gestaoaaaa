create function m3_integracao.oc_ler(proj text) returns boolean language sql stable security definer set search_path='' as $$
select m3_integracao.ativo() and m3_integracao.projeto(proj) and (
 (m3_integracao.setor(array['compras']) and (private.usuario_tem_permissao('compras_cotacoes','visualizar') or private.usuario_tem_permissao('compras_aberto','visualizar')))
 or (m3_integracao.setor(array['diretoria']) and (private.usuario_tem_permissao('diretoria_pendentes','visualizar') or private.usuario_tem_permissao('diretoria_historico','visualizar')))
 or (m3_integracao.setor(array['estoque']) and private.usuario_tem_permissao('inventario','visualizar'))
 or (m3_integracao.setor(array['financeiro']) and private.usuario_tem_permissao('financeiro_contas','visualizar'))
 or (m3_integracao.setor(array['operacional']) and private.usuario_tem_permissao('solicitacao','visualizar')));
$$;
revoke all on function m3_integracao.oc_ler(text) from public,anon,authenticated;

create function m3_integracao.oc_comando(k uuid,acao text,p jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
#variable_conflict use_column
<<oc_ctx>>
declare o m3_integracao.ordens_fornecedor;sc public.m3_solicitacoes_compra;anterior m3_integracao.requisicoes;plano jsonb;grupo jsonb;linha jsonb;it jsonb;resp jsonb;antes jsonb;docs jsonb;rid uuid;op public.m3_registros_integrados;doc m3_integracao.oc_documentos;cod record;
 ids text[]:='{}';q numeric;ja numeric;valor bigint:=0;v bigint;central text;tipo text;inv text;unit integer;aid uuid;docid uuid;assinatura text;mes date;
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and (select ativo from m3_integracao.config),'Autenticação e integração ativas necessárias');
 if acao='oc_listar' then
  return jsonb_build_object('ordens',(select coalesce(jsonb_agg(to_jsonb(x)||jsonb_build_object('codigo_sc',s.codigo_sc,'projeto_nome',c.nome,'recebimentos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.criado_em),'[]') from m3_integracao.oc_recebimentos r where r.oc_id=x.id),'pagamentos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.criado_em),'[]') from m3_integracao.oc_pagamentos r where r.oc_id=x.id),'documentos',(select coalesce(jsonb_agg(to_jsonb(d) order by d.criado_em),'[]') from m3_integracao.oc_documentos d where d.oc_id=x.id and m3_integracao.oc_documento_pode_ler(x.projeto_id,d.tipo)),'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.criado_em),'[]') from m3_integracao.oc_eventos e where e.oc_id=x.id and m3_integracao.setor(array['compras','diretoria','financeiro']))) order by x.criado_em desc),'[]') from m3_integracao.ordens_fornecedor x join public.m3_solicitacoes_compra s on s.id=x.sc_id join public.gdc_centros_custo c on c.id=x.projeto_id where m3_integracao.oc_ler(x.projeto_id)),
  'catalogo',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',produto,'unidade',unidade,'categoria',categoria) order by produto),'[]') from public.inv_itens where m3_integracao.setor(array['estoque','financeiro','compras'])));
 end if;
 perform m3_integracao.exigir(jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Parâmetros inválidos');
 if acao in ('oc_previa','oc_emitir') then
  select * into sc from public.m3_solicitacoes_compra where id=p->>'sc_id' for update;perform m3_integracao.exigir(found,'SC não encontrada');
  perform m3_integracao.oc_autorizar(sc.projeto_id,'compras_cotacoes','editar',array['compras']);
 else
  select * into o from m3_integracao.ordens_fornecedor where id=(p->>'oc_id')::uuid for update;perform m3_integracao.exigir(found and m3_integracao.oc_ler(o.projeto_id),'OC sem acesso');
  if acao in ('oc_aprovar','oc_recusar') then perform m3_integracao.oc_autorizar(o.projeto_id,'diretoria_pendentes','editar',array['diretoria']);
  elsif acao='oc_reenviar' then perform m3_integracao.oc_autorizar(o.projeto_id,'compras_cotacoes','editar',array['compras']);
  elsif acao='oc_receber' then
   if coalesce(p->>'modalidade','material')='servico' then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
   else perform m3_integracao.oc_autorizar(o.projeto_id,'inventario','inserir',array['estoque']);end if;
  elsif acao in ('oc_pagar','oc_finalizar') then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
  elsif acao='oc_documento' then
   if p->>'tipo'='pagamento' then perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);
   elsif m3_integracao.setor(array['estoque']) then perform m3_integracao.oc_autorizar(o.projeto_id,'inventario','inserir',array['estoque']);
   else perform m3_integracao.oc_autorizar(o.projeto_id,'financeiro_contas','editar',array['financeiro']);end if;
  else raise exception 'Ação de OC não reconhecida';end if;
 end if;
 if acao='oc_previa' then return m3_integracao.oc_planejar(sc.id,p->>'criterio',p->'escolhas');end if;
 perform m3_integracao.exigir(k is not null and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Chave e perfil de escrita necessários');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||k::text,0));select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=k;
 if found then perform m3_integracao.exigir(anterior.acao=acao and anterior.parametros=p,'Chave reutilizada com outros dados');return anterior.resultado;end if;
 perform set_config('m3.acao',acao,true);perform set_config('m3.evidencia',coalesce(p->>'motivo','Operação da OC'),true);antes:=to_jsonb(o);
 if acao='oc_emitir' then
  perform m3_integracao.exigir(p->>'assinatura'~'^[a-f0-9]{32}$','Confira a prévia antes de emitir');
  -- A lock on the SC serializes all issuances, including different idempotency keys.
  if exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id) then
   perform m3_integracao.exigir(not exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id and assinatura_origem<>p->>'assinatura'),'A SC mudou ou possui emissão anterior diferente');
   perform m3_integracao.exigir(not exists(select 1 from m3_integracao.ordens_fornecedor where sc_id=sc.id and criterio<>p->>'criterio'),'Já foram emitidas OCs com outro critério. Consulte as OCs da SC');
   if p->>'criterio' in ('manual_item','preco_global') then
    perform m3_integracao.exigir(jsonb_typeof(p->'escolhas')='array' and not exists(select 1 from m3_integracao.ordens_fornecedor z cross join lateral jsonb_array_elements(z.itens)i where z.sc_id=sc.id and (select x->>'cotacao_id' from jsonb_array_elements(p->'escolhas')x where x->>'item_id'=i->>'item_id') is distinct from i->>'cotacao_id'),'Já foram emitidas OCs com outra seleção. Atualize e consulte a emissão anterior');
   end if;
   resp:=jsonb_build_object('sc_id',sc.id,'ja_emitida',true,'ordens',(select jsonb_agg(jsonb_build_object('id',id,'codigo',codigo)) from m3_integracao.ordens_fornecedor where sc_id=sc.id));
  else
   plano:=m3_integracao.oc_planejar(sc.id,p->>'criterio',p->'escolhas');perform m3_integracao.exigir(plano->>'assinatura'=p->>'assinatura','As cotações mudaram. Confira uma nova prévia');docs:='[]';
   for grupo in select value from jsonb_array_elements(plano->'grupos') loop
    select * into cod from private.m3_reservar_codigo(sc.projeto_id,'OC');
    insert into m3_integracao.ordens_fornecedor(sc_id,projeto_id,codigo,fornecedor,fornecedor_chave,criterio,itens,total_centavos,assinatura_origem,criado_por)
    values(sc.id,sc.projeto_id,cod.codigo,grupo->>'fornecedor',grupo->>'fornecedor_chave',p->>'criterio',grupo->'itens',(grupo->>'total_centavos')::bigint,plano->>'assinatura',auth.uid()) returning * into o;
    insert into m3_integracao.oc_eventos(oc_id,acao,depois,motivo,autor_id) values(o.id,'emitida',to_jsonb(o),'OC emitida a partir das propostas selecionadas',auth.uid());docs:=docs||jsonb_build_array(jsonb_build_object('id',o.id,'codigo',o.codigo));
   end loop;
   resp:=jsonb_build_object('sc_id',sc.id,'ordens',docs);
  end if;
 elsif acao='oc_documento' then
  perform m3_integracao.exigir(o.status='aprovada' and p->>'tipo' in ('recebimento','pagamento','nf'),'Anexo exige OC aprovada e tipo válido');
  perform m3_integracao.exigir(p->>'hash'~'^[a-f0-9]{64}$' and p->>'path'=o.id::text||'/'||(p->>'tipo')||'/'||auth.uid()::text||'/'||(p->>'hash')||'.'||(p->>'ext') and p->>'ext' in ('pdf','jpg','png') and length(p->>'nome') between 1 and 200,'Documento inválido');
  perform m3_integracao.exigir(exists(select 1 from storage.objects where bucket_id='m3-ordens-compra' and name=p->>'path' and (metadata->>'size')::bigint between 1 and 10485760 and metadata->>'mimetype' in ('application/pdf','image/jpeg','image/png')),'Arquivo privado não encontrado ou inválido');
  if p->>'tipo'='pagamento' then perform m3_integracao.exigir(not exists(select 1 from m3_integracao.oc_documentos d where d.tipo='pagamento' and d.hash=p->>'hash' and d.oc_id<>o.id),'Este comprovante já foi vinculado a outra OC');end if;
  insert into m3_integracao.oc_documentos(oc_id,tipo,nome,path,hash,autor_id) values(o.id,p->>'tipo',p->>'nome',p->>'path',p->>'hash',auth.uid()) on conflict(oc_id,tipo,hash) do nothing;
  select id into docid from m3_integracao.oc_documentos where oc_id=o.id and tipo=p->>'tipo' and hash=p->>'hash';resp:=jsonb_build_object('oc_id',o.id,'documento_id',docid);
 elsif acao in ('oc_aprovar','oc_recusar','oc_reenviar') then
  perform m3_integracao.exigir(length(trim(p->>'motivo')) between 5 and 2000,'Registre uma observação de 5 a 2.000 caracteres');
  if acao='oc_reenviar' then perform m3_integracao.exigir(o.status='recusada','Somente OC recusada pode ser reenviada');update m3_integracao.ordens_fornecedor set status='aguardando_aprovacao',atualizado_em=now() where id=o.id;
  else perform m3_integracao.exigir(o.status='aguardando_aprovacao','Esta OC já recebeu decisão');update m3_integracao.ordens_fornecedor set status=case when acao='oc_aprovar' then 'aprovada' else 'recusada' end,atualizado_em=now() where id=o.id;
   if acao='oc_aprovar' then
    rid:=m3_integracao.criar('operacao',o.projeto_id,'comprometida',jsonb_build_object('oc_independente_id',o.id,'sc_id',o.sc_id,'sc_codigo',(select codigo_sc from public.m3_solicitacoes_compra where id=o.sc_id),'oc_codigo',o.codigo,'natureza','pendente_classificacao','comprometido',o.total_centavos,'realizado',0,'pago',0,'periodo',date_trunc('month',now())::date),null,'OC-FORNECEDOR:'||o.id);
   end if;
  end if;resp:=jsonb_build_object('oc_id',o.id,'acao',acao);
 elsif acao='oc_receber' then
  perform m3_integracao.exigir(o.status='aprovada' and length(trim(p->>'responsavel')) between 2 and 200 and length(trim(p->>'nota_numero')) between 1 and 100 and jsonb_typeof(p->'itens')='array' and jsonb_array_length(p->'itens') between 1 and 100,'OC, responsável, nota e linhas obrigatórios');
  docid:=(p->>'documento_id')::uuid;select * into doc from m3_integracao.oc_documentos where id=docid;
  perform m3_integracao.exigir(found and doc.oc_id=o.id and doc.tipo in ('recebimento','nf'),'Vincule o comprovante desta OC');
  assinatura:=md5(jsonb_build_array(p->>'nota_numero',doc.hash,(select jsonb_agg(x order by x->>'item_id') from jsonb_array_elements(p->'itens')x))::text);
  select id into rid from m3_integracao.oc_recebimentos where oc_id=o.id and oc_recebimentos.assinatura=oc_ctx.assinatura;
  if not found then
   rid:=gen_random_uuid();select centro_estoque_id into central from m3_integracao.config;
   perform m3_integracao.exigir(exists(select 1 from public.inv_centros_custo where id=central and ativo),'Configure o almoxarifado central');
   for linha in select value from jsonb_array_elements(p->'itens') loop
    perform m3_integracao.exigir(not (linha->>'item_id')=any(ids),'Item repetido');ids:=array_append(ids,linha->>'item_id');select x into it from jsonb_array_elements(o.itens)x where x->>'item_id'=linha->>'item_id';perform m3_integracao.exigir(found,'Item não pertence à OC');q:=(linha->>'quantidade')::numeric;
    select coalesce(sum((x->>'quantidade')::numeric),0) into ja from m3_integracao.oc_recebimentos r cross join lateral jsonb_array_elements(r.itens)x where r.oc_id=o.id and x->>'item_id'=linha->>'item_id';
    perform m3_integracao.exigir(q>0 and q=round(q,3) and ja+q<=(it->>'quantidade')::numeric,'Recebimento ultrapassa o aprovado');
    tipo:=linha->>'classificacao';inv:=linha->>'inventario_id';
    perform m3_integracao.exigir(tipo in ('estoque','patrimonio','servico') and (tipo='servico')=(coalesce(p->>'modalidade','material')='servico'),'Use o recebimento físico para materiais e a validação para serviços');
    if tipo<>'servico' then
     perform m3_integracao.exigir(exists(select 1 from public.inv_itens where id=inv and upper(trim(unidade))=upper(trim(it->>'unidade'))),'Item do inventário ou unidade incompatível');
     perform 1 from public.inv_itens where id=inv for update;
     insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por) values('OCF:'||rid||':'||(linha->>'item_id'),inv,central,'entrada',q,(it->>'unitario_centavos')::numeric/100,current_date,p->>'responsavel');
     if tipo='patrimonio' then
      perform m3_integracao.exigir(q=trunc(q) and q<=100 and linha->>'tipo_bem' in ('maquina','veiculo'),'Identifique cada bem patrimonial');
      for unit in 1..q::integer loop
       aid:=m3_integracao.criar('ativo',o.projeto_id,'disponivel',jsonb_build_object('descricao',it->>'nome','tipo_bem',linha->>'tipo_bem','propriedade','proprio','valor_centavos',(it->>'unitario_centavos')::bigint,'pagador_id',o.projeto_id,'local_tipo','central','documentacao_pendente',true,'oc_id',o.id,'recebimento_oc_id',rid,'origem_cadastro','compra_recebida','inventario_item_id',inv),null,'UNIDADE-OCF:'||rid||':'||(linha->>'item_id')||':'||unit);
       update public.m3_registros_integrados set codigo=m3_integracao.codigo('PAT'),codigo_frota=case when linha->>'tipo_bem'='veiculo' then m3_integracao.codigo('FRT') end where id=aid;
      end loop;
     end if;
    end if;
    valor:=valor+round((ja+q)*(it->>'unitario_centavos')::numeric)::bigint-round(ja*(it->>'unitario_centavos')::numeric)::bigint;
   end loop;
   perform m3_integracao.exigir(valor>0 and o.realizado_centavos+valor<=o.total_centavos,'Valor excede o compromisso da OC');
   insert into m3_integracao.oc_recebimentos(id,oc_id,itens,nota_numero,responsavel,comprovante_id,valor_centavos,assinatura,autor_id) values(rid,o.id,p->'itens',trim(p->>'nota_numero'),trim(p->>'responsavel'),docid,valor,assinatura,auth.uid());
   update m3_integracao.ordens_fornecedor set realizado_centavos=realizado_centavos+valor,atualizado_em=now() where id=o.id;
  end if;resp:=jsonb_build_object('oc_id',o.id,'recebimento_id',rid);
 elsif acao='oc_pagar' then
  perform m3_integracao.exigir(o.status='aprovada','Pagamento exige OC aprovada');v:=m3_integracao.centavos(p->'valor_centavos');docid:=(p->>'documento_id')::uuid;
  perform m3_integracao.exigir(v>0 and o.pago_centavos+v<=o.realizado_centavos and (p->>'data_pagamento')::date<=current_date,'Valor deve corresponder ao recebido e data não pode ser futura');
  perform m3_integracao.exigir(exists(select 1 from m3_integracao.oc_documentos where id=docid and oc_id=o.id and tipo='pagamento'),'Comprovante de pagamento deve corresponder a esta OC');
  perform m3_integracao.exigir(not exists(select 1 from m3_integracao.oc_pagamentos where oc_id=o.id and comprovante_id=docid),'Este comprovante já foi utilizado nesta OC');
  insert into m3_integracao.oc_pagamentos(oc_id,valor_centavos,data_pagamento,comprovante_id,autor_id) values(o.id,v,(p->>'data_pagamento')::date,docid,auth.uid());
  update m3_integracao.ordens_fornecedor set pago_centavos=pago_centavos+v,atualizado_em=now() where id=o.id;resp:=jsonb_build_object('oc_id',o.id,'pago_centavos',o.pago_centavos+v);
 elsif acao='oc_finalizar' then
  perform m3_integracao.exigir(o.status='aprovada' and o.realizado_centavos=o.total_centavos and o.pago_centavos=o.total_centavos and exists(select 1 from m3_integracao.oc_pagamentos where oc_id=o.id),'Finalização exige recebimento e pagamento integral com comprovante da OC');
  update m3_integracao.ordens_fornecedor set status='finalizada',atualizado_em=now() where id=o.id;resp:=jsonb_build_object('oc_id',o.id,'status','finalizada');
 end if;
 if acao not in ('oc_emitir','oc_documento') then
  select * into o from m3_integracao.ordens_fornecedor where id=o.id;
  if o.status in ('aprovada','finalizada') then
   select * into op from public.m3_registros_integrados where referencia='OC-FORNECEDOR:'||o.id for update;perform m3_integracao.exigir(found,'Compromisso financeiro não encontrado');
   perform set_config('m3.oc_integridade','on',true);perform m3_integracao.alterar(op.id,op.status,op.dados||jsonb_build_object('comprometido',o.total_centavos,'realizado',o.realizado_centavos,'pago',o.pago_centavos));perform set_config('m3.oc_integridade','off',true);
  end if;
  insert into m3_integracao.oc_eventos(oc_id,acao,antes,depois,motivo,autor_id) values(o.id,acao,antes,to_jsonb(o),coalesce(p->>'motivo',p->>'responsavel','Operação da OC'),auth.uid());
 end if;
 insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia) values(coalesce(o.projeto_id,sc.projeto_id),auth.uid(),acao,resp,coalesce(p->>'motivo','Operação transacional da OC'));
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),k,acao,p,resp);return resp;
end;$$;
revoke all on function m3_integracao.oc_comando(uuid,text,jsonb) from public,anon,authenticated;

create function m3_integracao.oc_proteger_operacao() returns trigger language plpgsql security invoker set search_path='' as $$
begin if old.dados->>'oc_independente_id' is not null and (new.dados->'comprometido' is distinct from old.dados->'comprometido' or new.dados->'realizado' is distinct from old.dados->'realizado' or new.dados->'pago' is distinct from old.dados->'pago' or new.projeto_id<>old.projeto_id or new.dados->>'oc_independente_id' is distinct from old.dados->>'oc_independente_id') and current_setting('m3.oc_integridade',true) is distinct from 'on' then raise check_violation using message='Valores desta operação são controlados pela OC independente';end if;return new;end;$$;
revoke all on function m3_integracao.oc_proteger_operacao() from public,anon,authenticated;
create trigger m3_oc_operacao before update on public.m3_registros_integrados for each row execute function m3_integracao.oc_proteger_operacao();
