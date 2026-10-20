begin;
update m3_integracao.config set compras_manual_ativo=true;
create temporary table manual_results(cenario text primary key);
create function pg_temp.check_case(ok boolean,label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'TEST FAILED: %',label;end if;insert into manual_results values(label);end;$$;
create function pg_temp.user_as(n integer) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub','b2000000-0000-4000-8000-'||lpad(n::text,12,'0'),true);end;$$;
create function pg_temp.cmd(a text,p jsonb,k uuid default gen_random_uuid()) returns jsonb language sql as $$ select public.m3_integracao_operar(k,a,p) $$;
create function pg_temp.denied(a text,p jsonb,label text) returns void language plpgsql as $$
begin
 begin perform pg_temp.cmd(a,p);exception when check_violation or insufficient_privilege then insert into manual_results values(label);return;end;
 raise exception 'ACTION SHOULD HAVE FAILED: %',label;
end;$$;
create function pg_temp.new_order(tag text) returns uuid language plpgsql as $$
declare doc uuid:=gen_random_uuid();r jsonb;oid uuid;
begin
 perform pg_temp.user_as(2);
 insert into public.m3_solicitacoes_compra(id,projeto_id,solicitante_id,status,codigo_sc,payload)
 values('MANUAL-'||tag,'M3T-A',auth.uid(),'em_cotacao','SC-'||tag,jsonb_build_object('itens',jsonb_build_array(jsonb_build_object('id','EXTRA-A','nome','Material fictício','unidade','UN','qtdComprar',2)),
 'cotacoes',jsonb_build_array(jsonb_build_object('id','COT-A','fornecedor','Fornecedor fictício','docId',doc,'precos','{"EXTRA-A":100}'::jsonb))));
 insert into storage.objects(bucket_id,name,metadata) values('m3-documentos','manual/'||tag||'.pdf','{"size":100,"mimetype":"application/pdf"}');
 insert into public.m3_documentos values(doc,'cotacao','MANUAL-'||tag||'::COT-A','Orçamento fictício.pdf','application/pdf',100,'manual/'||tag||'.pdf',auth.uid());
 r:=pg_temp.cmd('oc_previa',jsonb_build_object('sc_id','MANUAL-'||tag,'criterio','menor_preco','escolhas','[]'::jsonb));
 r:=pg_temp.cmd('oc_emitir',jsonb_build_object('sc_id','MANUAL-'||tag,'criterio','menor_preco','escolhas','[]'::jsonb,'assinatura',r->>'assinatura'));
 oid:=(r->'ordens'->0->>'id')::uuid;return oid;
end;$$;
create function pg_temp.document(o uuid,t text,tag text) returns uuid language plpgsql as $$
declare path text;h text:=md5(tag)||md5(tag||'-2');r jsonb;
begin
 path:=o||'/'||t||'/'||auth.uid()||'/'||h||'.pdf';
 perform m3_integracao.exigir(m3_integracao.oc_arquivo_acesso(path,true),'Política de upload deve autorizar este documento fictício');
 insert into storage.objects(bucket_id,name,metadata) values('m3-ordens-compra',path,'{"size":100,"mimetype":"application/pdf"}');
 r:=pg_temp.cmd('oc_documento',jsonb_build_object('oc_id',o,'tipo',t,'nome','Documento fictício.pdf','path',path,'hash',h,'ext','pdf'));return (r->>'documento_id')::uuid;
end;$$;
create function pg_temp.approve(o uuid) returns void language plpgsql as $$
begin perform pg_temp.user_as(3);perform pg_temp.cmd('oc_aprovar',jsonb_build_object('oc_id',o,'motivo','Contrato e preços conferidos','conferido_contrato',true,'conferido_precos',true));end;$$;
create function pg_temp.formalize(o uuid,advance bigint default 0,method text default 'PIX') returns jsonb language plpgsql as $$
begin
 perform pg_temp.user_as(2);return pg_temp.cmd('oc_formalizar',jsonb_build_object('oc_id',o,'referencia_fornecedor','Pedido fictício confirmado','forma_pagamento',method,'exige_antecipacao',advance>0,'antecipacao_centavos',advance,'previsao_entrega',current_date+5,'responsavel_entrega','Comprador fictício'));
end;$$;
create function pg_temp.receive(o uuid,q numeric,tag text) returns void language plpgsql as $$
declare d uuid;
begin
 perform pg_temp.user_as(5);d:=pg_temp.document(o,'recebimento',tag);
 perform pg_temp.cmd('oc_receber',jsonb_build_object('oc_id',o,'responsavel','Recebedor fictício','nota_numero',tag,'documento_id',d,'itens',jsonb_build_array(jsonb_build_object('item_id','EXTRA-A','quantidade',q,'classificacao','estoque','inventario_id','DEMO-UNI-CAM-P'))));
end;$$;
do $$
declare a uuid;b uuid;c uuid;legacy uuid;d uuid;rd uuid;key uuid:=gen_random_uuid();r jsonb;r2 jsonb;p jsonb;path text;cnt bigint;
begin
 a:=pg_temp.new_order('ANTECIPACAO');
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=a and processo_manual and etapa_compra='aprovacao'),'Nova OC inicia em aprovação com orçamento');
 perform pg_temp.denied('oc_aprovar',jsonb_build_object('oc_id',a,'motivo','Compras tentando aprovar','conferido_contrato',true,'conferido_precos',true),'Compras não aprova');
 perform pg_temp.user_as(3);
 perform pg_temp.denied('oc_aprovar',jsonb_build_object('oc_id',a,'motivo','Sem conferência explícita'),'Aprovação exige conferência do contrato e dos preços');
 delete from storage.objects where name='manual/ANTECIPACAO.pdf';
 perform pg_temp.denied('oc_aprovar',jsonb_build_object('oc_id',a,'motivo','Sem documento anexado','conferido_contrato',true,'conferido_precos',true),'Aprovação sem arquivo de orçamento bloqueada');
 insert into storage.objects(bucket_id,name,metadata) values('m3-documentos','manual/ANTECIPACAO.pdf','{"size":100,"mimetype":"application/pdf"}');
 perform pg_temp.approve(a);
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=a and status='aprovada' and etapa_compra='compra'),'Diretoria aprova e encaminha para compra');
 perform pg_temp.user_as(2);
 perform pg_temp.denied('oc_solicitar_pagamento',jsonb_build_object('oc_id',a),'Pagamento não solicitado sem formalização');
 perform pg_temp.formalize(a,10000);
 perform pg_temp.cmd('oc_solicitar_pagamento',jsonb_build_object('oc_id',a,'motivo','Compra confirmada com fornecedor'));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=a and etapa_compra='solicitacao_pagamento' and solicitacao_pagamento_em is not null),'Antecipação pendente aguarda Financeiro');
 perform pg_temp.user_as(5);
 perform pg_temp.denied('oc_receber',jsonb_build_object('oc_id',a),'Recebimento bloqueado antes de liberação do envio');
 perform pg_temp.user_as(4);d:=pg_temp.document(a,'pagamento','ANTECIPACAO');
 perform pg_temp.denied('oc_pagar',jsonb_build_object('oc_id',a,'valor_centavos',10001,'data_pagamento',current_date,'documento_id',d),'Adiantamento acima do autorizado bloqueado');
 perform pg_temp.denied('oc_pagar',jsonb_build_object('oc_id',a,'valor_centavos',10000,'data_pagamento',current_date+1,'documento_id',d),'Data futura bloqueada');
 p:=jsonb_build_object('oc_id',a,'valor_centavos',10000,'data_pagamento',current_date,'documento_id',d);
 r:=pg_temp.cmd('oc_pagar',p,key);r2:=pg_temp.cmd('oc_pagar',p,key);
 perform pg_temp.check_case(r=r2 and exists(select 1 from m3_integracao.ordens_fornecedor where id=a and pago_centavos=10000 and realizado_centavos=0 and etapa_compra='entrega'),'Antecipação comprovada libera envio sem inventar recebimento e sem duplicar pagamento');
 perform pg_temp.denied('oc_pagar',p,'Mesmo comprovante não gera segundo pagamento');
 perform pg_temp.check_case(exists(select 1 from public.m3_registros_integrados where referencia='OC-FORNECEDOR:'||a and dados->>'pago'='10000' and dados->>'realizado'='0' and dados->>'adiantamento_pendente_centavos'='10000'),'Financeiro registra adiantamento a conciliar');
 perform pg_temp.receive(a,1,'NF-PARCIAL');
 perform pg_temp.user_as(2);
 perform pg_temp.denied('oc_concluir_entrega',jsonb_build_object('oc_id',a,'motivo','Tentativa antes de receber tudo'),'Entrega parcial não conclui processo');
 perform pg_temp.receive(a,1,'NF-RESTANTE');
 perform pg_temp.user_as(2);
 p:=jsonb_build_object('oc_id',a,'motivo','Recebimento integral conferido e disponível');key:=gen_random_uuid();r:=pg_temp.cmd('oc_concluir_entrega',p,key);r2:=pg_temp.cmd('oc_concluir_entrega',p,key);
 perform pg_temp.check_case(r=r2 and exists(select 1 from m3_integracao.ordens_fornecedor where id=a and etapa_compra='concluida' and entrega_concluida_em is not null and pago_centavos<total_centavos and status='aprovada'),'Entrega concluída mantém dívida e repetição é idempotente');
 perform pg_temp.user_as(4);
 perform pg_temp.denied('oc_finalizar',jsonb_build_object('oc_id',a),'Encerramento financeiro bloqueado com saldo pendente');
 d:=pg_temp.document(a,'pagamento','SALDO');perform pg_temp.cmd('oc_pagar',jsonb_build_object('oc_id',a,'valor_centavos',10000,'data_pagamento',current_date,'documento_id',d));
 perform pg_temp.cmd('oc_finalizar',jsonb_build_object('oc_id',a));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=a and status='finalizada' and pago_centavos=20000 and realizado_centavos=20000),'Encerramento financeiro somente após entrega e quitação');
 b:=pg_temp.new_order('BOLETO');perform pg_temp.approve(b);perform pg_temp.formalize(b,0,'Boleto');
 perform pg_temp.cmd('oc_solicitar_pagamento',jsonb_build_object('oc_id',b));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=b and boleto_pendente and solicitacao_pagamento_em is not null and etapa_compra='entrega'),'Boleto físico pode chegar depois e fica como pendência visível ao Financeiro');
 d:=pg_temp.document(b,'boleto','BOLETO');
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=b and etapa_compra='entrega' and pago_centavos=0 and not boleto_pendente),'Boleto anexado depois encerra a pendência sem quitar a dívida');
 perform pg_temp.user_as(4);
 perform pg_temp.check_case(m3_integracao.oc_documento_pode_ler('M3T-A','boleto'),'Financeiro pode ler boleto');
 d:=pg_temp.document(b,'boleto','BOLETO-FINANCEIRO');
 perform pg_temp.check_case(exists(select 1 from m3_integracao.oc_documentos where id=d and oc_id=b and tipo='boleto'),'Financeiro também pode anexar boleto recebido posteriormente');
 perform pg_temp.user_as(5);
 perform pg_temp.check_case(not m3_integracao.oc_documento_pode_ler('M3T-A','boleto'),'Estoque não lê cobrança financeira');
 perform pg_temp.user_as(2);key:=gen_random_uuid();p:=jsonb_build_object('oc_id',b,'previsao_entrega',current_date+7,'responsavel_entrega','Compras e logística','motivo','Fornecedor atualizou prazo');r:=pg_temp.cmd('oc_acompanhar',p,key);r2:=pg_temp.cmd('oc_acompanhar',p,key);
 perform pg_temp.check_case(r=r2 and exists(select 1 from m3_integracao.ordens_fornecedor where id=b and previsao_entrega=current_date+7),'Previsão e responsável atualizados com histórico');
 begin perform pg_temp.cmd('oc_acompanhar',p||'{"motivo":"Outro motivo diferente"}',key);raise exception 'Reutilização aceita';exception when check_violation then insert into manual_results values('Reutilização de chave com payload diferente bloqueada');end;
 c:=pg_temp.new_order('AJUSTES');perform pg_temp.user_as(3);
 perform pg_temp.cmd('oc_ajustes',jsonb_build_object('oc_id',c,'motivo','Rever os preços com fornecedor'));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=c and status='alteracoes_solicitadas' and etapa_compra='cotacao'),'Pedido de alterações sai da fila da Diretoria');
 perform pg_temp.user_as(2);rd:=pg_temp.document(c,'orcamento','REVISAO');
 perform pg_temp.denied('oc_revisar',jsonb_build_object('oc_id',c,'documento_id',d,'motivo','Documento de outra OC','itens','[{"item_id":"EXTRA-A","unitario_centavos":9000}]'::jsonb),'Revisão rejeita documento de outra OC');
 perform pg_temp.cmd('oc_revisar',jsonb_build_object('oc_id',c,'documento_id',rd,'motivo','Orçamento revisado pelo fornecedor','itens','[{"item_id":"EXTRA-A","unitario_centavos":9000}]'::jsonb));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=c and status='aguardando_aprovacao' and total_centavos=18000 and etapa_compra='aprovacao') and (select count(*) from m3_integracao.oc_eventos where oc_id=c and acao in ('oc_ajustes','oc_revisar'))=2,'Revisão altera valor e retorna à Diretoria preservando histórico');
 perform pg_temp.approve(c);
 perform pg_temp.check_case(exists(select 1 from public.m3_registros_integrados where referencia='OC-FORNECEDOR:'||c and dados->>'comprometido'='18000'),'Compromisso usa total aprovado após revisão');
 c:=pg_temp.new_order('REPROVADA');perform pg_temp.user_as(3);
 perform pg_temp.cmd('oc_recusar',jsonb_build_object('oc_id',c,'motivo','Compra não autorizada pela Diretoria'));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=c and status='reprovada') and not exists(select 1 from public.m3_registros_integrados where referencia='OC-FORNECEDOR:'||c),'Reprovação não cria compromisso');
 perform pg_temp.user_as(2);perform pg_temp.denied('oc_reenviar',jsonb_build_object('oc_id',c,'motivo','Reenvio sem nova análise'),'Reprovação não vira reenvio automático');
 rd:=pg_temp.document(c,'orcamento','REVISAO-REPROVADA');
 perform pg_temp.cmd('oc_revisar',jsonb_build_object('oc_id',c,'documento_id',rd,'motivo','Nova proposta após reprovação','itens','[{"item_id":"EXTRA-A","unitario_centavos":8000}]'::jsonb));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=c and status='aguardando_aprovacao' and total_centavos=16000),'Reprovação retorna à cotação e só volta à Diretoria com revisão explícita');
 legacy:=pg_temp.new_order('LEGADO');update m3_integracao.ordens_fornecedor set processo_manual=false,etapa_compra=null where id=legacy;
 perform pg_temp.user_as(3);perform pg_temp.cmd('oc_aprovar',jsonb_build_object('oc_id',legacy,'motivo','Aprovação no fluxo anterior'));
 perform pg_temp.receive(legacy,2,'NF-LEGADO');perform pg_temp.user_as(4);d:=pg_temp.document(legacy,'pagamento','PG-LEGADO');
 perform pg_temp.cmd('oc_pagar',jsonb_build_object('oc_id',legacy,'valor_centavos',20000,'data_pagamento',current_date,'documento_id',d));
 perform pg_temp.cmd('oc_finalizar',jsonb_build_object('oc_id',legacy));
 perform pg_temp.check_case(exists(select 1 from m3_integracao.ordens_fornecedor where id=legacy and status='finalizada' and not processo_manual and etapa_compra is null),'OC do fluxo anterior preserva recebimento, pagamento e finalização');
 perform pg_temp.user_as(7);perform pg_temp.denied('oc_formalizar',jsonb_build_object('oc_id',b),'Perfil de consulta não altera compra');
 perform pg_temp.user_as(2);perform set_config('test.permission_denied','yes',true);
 perform pg_temp.denied('oc_acompanhar',jsonb_build_object('oc_id',b),'Permissão revogada bloqueia ação');perform set_config('test.permission_denied','',true);
 perform pg_temp.user_as(4);perform pg_temp.denied('oc_formalizar',jsonb_build_object('oc_id',b),'Financeiro não formaliza compra');
 perform pg_temp.check_case(not has_table_privilege('authenticated','m3_integracao.ordens_fornecedor','UPDATE') and not has_function_privilege('authenticated','m3_integracao.oc_manual_mutar(text,jsonb)','EXECUTE'),'Tabelas e helper não expostos para escrita direta');
 perform pg_temp.check_case((select count(*) from public.inv_movimentacoes where id like 'OCF:%')=3,'Recebimentos geram somente as três entradas físicas previstas');
end;$$;
select count(*) as cenarios_aprovados from manual_results;
select cenario from manual_results order by cenario;
rollback;