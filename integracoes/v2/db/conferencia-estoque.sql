create table m3_integracao.conferencias_estoque(
 requisicao_id text primary key references public.m3_requisicoes_estoque(id) on delete cascade,
 projeto_id text not null references public.gdc_centros_custo(id),
 status text not null check(status in ('aguardando_ajuste','conferida','processada')),
 linhas jsonb not null,observacao text not null,autor_id uuid not null references public.perfis(id),
 requisicao_hash text not null,resultado jsonb,criado_em timestamptz not null default now(),atualizado_em timestamptz not null default now()
);
alter table m3_integracao.conferencias_estoque enable row level security;
revoke all on m3_integracao.conferencias_estoque from public,anon,authenticated;
create index conferencias_estoque_projeto on m3_integracao.conferencias_estoque(projeto_id,status);

create function m3_integracao.estoque_snapshot(p_item text) returns jsonb language sql stable security invoker set search_path='' as $$
select jsonb_build_object('saldo',i.atual_base+coalesce(m.saldo,0),'reservado',coalesce(r.qtd,0),
 'assinatura',md5(jsonb_build_array(i.atual_base,i.updated_at,m.saldo,m.n,m.atualizado,r.qtd,r.atualizado)::text))
from public.inv_itens i
left join lateral(select sum(case when tipo='entrada' then quantidade else -quantidade end) saldo,count(*) n,max(updated_at) atualizado from public.inv_movimentacoes where item_id=i.id)m on true
left join lateral(select sum(greatest(0,(dados->>'quantidade')::numeric-coalesce((dados->>'quantidade_confirmada')::numeric,0))) qtd,max(atualizado_em) atualizado from public.m3_registros_integrados where tipo='entrega' and status in ('reservada','em_transito','parcial') and dados->>'inventario_item_id'=i.id)r on true
where i.id=p_item;
$$;
revoke all on function m3_integracao.estoque_snapshot(text) from public,anon,authenticated;

create function m3_integracao.conferencia_comando(p_chave uuid,p_acao text,p jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
<<conf_ctx>>
declare req public.m3_requisicoes_estoque;cf m3_integracao.conferencias_estoque;anterior m3_integracao.requisicoes;
 resp jsonb;linhas jsonb:='[]';linha jsonb;it jsonb;item public.inv_itens;contrato public.gdc_itens_centro;
 snap jsonb;ids text[]:='{}';mapas text[]:='{}';fisico numeric;disponivel numeric;atender numeric;falta numeric;diverge boolean:=false;
 inv text;ref text;centro text;scid text;sc_codigo text;compra jsonb:='[]';mov text;gdc text;nome text;unidade text;preco numeric;
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and m3_integracao.setor(array['estoque']),'Conferência exige Estoque ou administrador ativo');
 perform m3_integracao.exigir(exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Perfil de consulta não pode executar conferência');
 if p_acao='conferencia_listar' then
  return jsonb_build_object('pedidos',(select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'projeto_id',r.projeto_id,'projeto_nome',c.nome,'payload',r.payload,'criado_em',r.created_at,'conferencia',to_jsonb(f)) order by r.created_at),'[]') from public.m3_requisicoes_estoque r join public.gdc_centros_custo c on c.id=r.projeto_id left join m3_integracao.conferencias_estoque f on f.requisicao_id=r.id where r.status='pendente' and m3_integracao.projeto(r.projeto_id)),
  'catalogo',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'nome',i.produto,'unidade',i.unidade,'snapshot',m3_integracao.estoque_snapshot(i.id)) order by i.produto),'[]') from public.inv_itens i));
 end if;
 perform m3_integracao.exigir(p_chave is not null and p_acao in ('conferencia_salvar','conferencia_processar') and jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Operação de conferência inválida');
 select * into req from public.m3_requisicoes_estoque where id=p->>'requisicao_id' for update;
 perform m3_integracao.exigir(found and m3_integracao.projeto(req.projeto_id),'Solicitação sem acesso');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_chave::text,0));
 select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=p_chave;
 if found then perform m3_integracao.exigir(anterior.acao=p_acao and anterior.parametros=p,'Chave já utilizada com outros dados');return anterior.resultado;end if;
 select * into cf from m3_integracao.conferencias_estoque where requisicao_id=req.id for update;
 if p_acao='conferencia_processar' and found and cf.status='processada' then return cf.resultado;end if;
 perform m3_integracao.exigir(req.status='pendente' and not exists(select 1 from public.m3_solicitacoes_compra where requisicao_origem_id=req.id),'Solicitação já entrou em Compras ou foi atendida');
 perform m3_integracao.exigir(coalesce((select ativo from m3_integracao.config),false),'Integração desativada');
 if p_acao='conferencia_salvar' then
  perform m3_integracao.exigir(jsonb_typeof(p->'linhas')='array' and jsonb_array_length(p->'linhas')=jsonb_array_length(req.payload->'itens') and length(trim(p->>'observacao')) between 10 and 1000,'Confira todas as linhas e registre uma observação de 10 a 1.000 caracteres');
  for linha in select value from jsonb_array_elements(p->'linhas') loop
   ref:=linha->>'item_id';inv:=nullif(linha->>'inventario_id','');
   perform m3_integracao.exigir(not ref=any(ids),'Item da solicitação repetido');ids:=array_append(ids,ref);
   select value into it from jsonb_array_elements(req.payload->'itens') where value->>'id'=ref;
   perform m3_integracao.exigir(found and linha->>'fisico' ~ '^\d+(\.\d{1,3})?$','Linha ou quantidade física inválida');fisico:=(linha->>'fisico')::numeric;
   perform m3_integracao.exigir(fisico<=1000000000,'Quantidade física fora do limite');
   if inv is null then perform m3_integracao.exigir(fisico=0,'Relacione ao inventário os itens encontrados fisicamente');snap:=jsonb_build_object('saldo',0,'reservado',0,'assinatura',null);
   else
    select * into item from public.inv_itens where id=inv;
    perform m3_integracao.exigir(found and upper(trim(item.unidade))=upper(trim(coalesce(it->>'unidade','UN'))),'Item não encontrado ou unidade diferente da solicitação');
    perform m3_integracao.exigir(not inv=any(mapas),'O mesmo item do inventário foi relacionado a mais de uma linha; corrija a solicitação antes de prosseguir');mapas:=array_append(mapas,inv);
    snap:=m3_integracao.estoque_snapshot(inv);if fisico<>(snap->>'saldo')::numeric then diverge:=true;end if;
    perform m3_integracao.exigir(linha->>'assinatura'=snap->>'assinatura','O inventário mudou. Atualize a tela e confira novamente');
   end if;
   linhas:=linhas||jsonb_build_array(jsonb_build_object('item_id',ref,'inventario_id',inv,'nome',it->>'nome','unidade',coalesce(it->>'unidade','UN'),'solicitado',(it->>'qtdSolicitada')::numeric,'fisico',fisico,'snapshot',snap));
  end loop;
  insert into m3_integracao.conferencias_estoque(requisicao_id,projeto_id,status,linhas,observacao,autor_id,requisicao_hash)
  values(req.id,req.projeto_id,case when diverge then 'aguardando_ajuste' else 'conferida' end,linhas,trim(p->>'observacao'),auth.uid(),md5((req.payload->'itens')::text))
  on conflict(requisicao_id) do update set status=excluded.status,linhas=excluded.linhas,observacao=excluded.observacao,autor_id=excluded.autor_id,requisicao_hash=excluded.requisicao_hash,atualizado_em=now();
  resp:=jsonb_build_object('requisicao_id',req.id,'status',case when diverge then 'aguardando_ajuste' else 'conferida' end);
  insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia) values(req.projeto_id,auth.uid(),'estoque_conferir',jsonb_build_object('requisicao_id',req.id,'linhas',linhas),trim(p->>'observacao'));
 else
  perform m3_integracao.exigir(cf.status='conferida' and cf.requisicao_hash=md5((req.payload->'itens')::text),'Conclua a conferência física e regularize as diferenças no inventário antes de encaminhar');
  -- No browser waits inside the transaction. Freeze delivery reservations while stock is consumed.
  lock table public.m3_registros_integrados in share mode;
  perform 1 from public.inv_itens where id in(select x->>'inventario_id' from jsonb_array_elements(cf.linhas)x) order by id for update;
  select centro_estoque_id into centro from m3_integracao.config;
  perform m3_integracao.exigir(exists(select 1 from public.inv_centros_custo where id=centro and ativo),'Configure um Almoxarifado Central ativo');
  perform 1 from public.gdc_itens_centro where centro_id=req.projeto_id order by item_id for update;
  for linha in select value from jsonb_array_elements(cf.linhas) loop
   inv:=linha->>'inventario_id';ref:=linha->>'item_id';nome:=linha->>'nome';unidade:=linha->>'unidade';
   if inv is null then disponivel:=0;
   else
    snap:=m3_integracao.estoque_snapshot(inv);perform m3_integracao.exigir(snap->>'assinatura'=linha->'snapshot'->>'assinatura' and (snap->>'saldo')::numeric=(linha->>'fisico')::numeric,'O estoque ou as reservas mudaram. Faça uma nova conferência');
    disponivel:=greatest(0,(snap->>'saldo')::numeric-(snap->>'reservado')::numeric);
   end if;
   atender:=least((linha->>'solicitado')::numeric,disponivel);falta:=(linha->>'solicitado')::numeric-atender;
   if atender>0 then
    perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados where tipo='ativo' and dados->>'inventario_item_id'=inv and status<>'baixado'),'Este item possui unidades patrimoniais: encaminhe pelo fluxo Entregas aos projetos antes de concluir a solicitação');
    select * into contrato from public.gdc_itens_centro where centro_id=req.projeto_id and item_id=ref;
    preco:=0;
    if found then
     perform m3_integracao.exigir(contrato.saldo>=atender,'Saldo contratual insuficiente para o atendimento; regularize a autorização antes de prosseguir');preco:=contrato.preco_licitado;
     gdc:='CONF-GDC-'||gen_random_uuid();insert into public.gdc_lancamentos(id,centro_id,item_id,tipo,quantidade,valor_unitario,data,retirado_por) values(gdc,req.projeto_id,ref,'saida',atender,preco,current_date,'Conferência da solicitação '||req.id);
    end if;
    mov:='CONF-INV-'||gen_random_uuid();insert into public.inv_movimentacoes(id,item_id,centro_id,tipo,quantidade,valor_unitario,data,retirado_por) values(mov,inv,centro,'saida',atender,preco,current_date,'Atendimento da solicitação '||req.id);
   end if;
   if falta>0 then compra:=compra||jsonb_build_array(jsonb_build_object('id',ref,'nome',nome,'unidade',unidade,'qtdComprar',falta,'foraContrato',coalesce((select (x->>'foraContrato')::boolean from jsonb_array_elements(req.payload->'itens') x where x->>'id'=ref),false)));end if;
   linhas:=linhas||jsonb_build_array(linha||jsonb_build_object('atendido',atender,'comprar',falta));
  end loop;
  update m3_integracao.conferencias_estoque set status='processada',linhas=conf_ctx.linhas,atualizado_em=now() where requisicao_id=req.id;
  if jsonb_array_length(compra)>0 then
   scid:='SC-CONF-'||gen_random_uuid();
   insert into public.m3_solicitacoes_compra(id,projeto_id,requisicao_origem_id,solicitante_id,status,payload)
   values(scid,req.projeto_id,req.id,req.solicitante_id,'aberto',jsonb_build_object('id',scid,'status','aberto','projetoId',req.projeto_id,'projetoNome',(select c.nome from public.gdc_centros_custo c where c.id=req.projeto_id),'requisicaoOrigemId',req.id,'solicitanteId',req.solicitante_id,'justificativa',req.payload->>'justificativa','dataCriacao',now(),'itens',compra,'cotacoes','[]'::jsonb,'ordemCompra',null,'documentosFiscais','[]'::jsonb)) returning codigo_sc into sc_codigo;
  end if;
  resp:=jsonb_build_object('requisicao_id',req.id,'status','processada','sc_id',scid,'codigo_sc',sc_codigo,'linhas',linhas);
  update public.m3_requisicoes_estoque set status='atendido',payload=jsonb_set(payload,'{status}','"atendido"'),updated_at=now() where id=req.id;
  update m3_integracao.conferencias_estoque set resultado=resp where requisicao_id=req.id;
  insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia) values(req.projeto_id,auth.uid(),'estoque_encaminhar',resp,cf.observacao);
 end if;
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,p_acao,p,resp);return resp;
end;$$;
revoke all on function m3_integracao.conferencia_comando(uuid,text,jsonb) from public,anon,authenticated;

create function m3_integracao.exigir_conferencia_compra() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.requisicao_origem_id is null then return new;end if;
 if to_regprocedure('m3_demo.sessao_atual()') is not null and current_setting('m3_demo.seeding',true)='true' then return new;end if;
 perform 1 from public.m3_requisicoes_estoque where id=new.requisicao_origem_id for update;
 perform m3_integracao.exigir(exists(select 1 from m3_integracao.conferencias_estoque where requisicao_id=new.requisicao_origem_id and status='processada'),'Passe pela Conferência de estoque antes de encaminhar a solicitação para Compras');
 perform m3_integracao.exigir(not exists(select 1 from public.m3_solicitacoes_compra where requisicao_origem_id=new.requisicao_origem_id),'Já existe uma compra para esta solicitação');return new;
end;$$;
revoke all on function m3_integracao.exigir_conferencia_compra() from public,anon,authenticated;
create trigger m3_compra_exige_conferencia before insert on public.m3_solicitacoes_compra for each row execute function m3_integracao.exigir_conferencia_compra();
do $$begin if to_regprocedure('m3_demo.proteger_gravacao()') is not null then execute 'create trigger demo_sessao_atual before insert or update or delete on m3_integracao.conferencias_estoque for each row execute function m3_demo.proteger_gravacao()';end if;end;$$;



CREATE OR REPLACE FUNCTION m3_integracao.comando(p_chave uuid, p_acao text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare anterior m3_integracao.requisicoes;v uuid;resp jsonb;projeto text;x text;r public.m3_registros_integrados;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if p_acao in ('conferencia_listar','conferencia_salvar','conferencia_processar') then return m3_integracao.conferencia_comando(p_chave,p_acao,p);end if;
 if p_acao='uniforme_listar' then return m3_integracao.uniformes_ler(p);end if;
 if not private.usuario_admin() and not exists(select 1 from public.perfis where id=auth.uid() and papel='operador') then raise exception 'Perfil de consulta não pode executar operações' using errcode='42501';end if;
 perform m3_integracao.exigir(p_chave is not null and jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Chave persistente e parâmetros válidos obrigatórios');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_chave::text,0));
 select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=p_chave;
 if found then
  perform m3_integracao.exigir(anterior.acao=p_acao and anterior.parametros=p,'Chave reutilizada com dados diferentes');
  if p_acao='uniforme_enviar' then perform m3_integracao.exigir(exists(select 1 from m3_integracao.uniforme_pedidos u where u.id=(anterior.resultado->>'id')::uuid and m3_integracao.projeto(u.projeto_id)),'Pedido sem acesso ou removido');return anterior.resultado;end if;
  if anterior.resultado->>'id' is not null then
   select * into r from public.m3_registros_integrados where id=(anterior.resultado->>'id')::uuid;
   if not m3_integracao.ler(r.tipo,r.projeto_id,r.projeto_local_id) then raise exception 'Acesso revogado à operação' using errcode='42501';end if;
  else
   if not private.usuario_admin() then raise exception 'Acesso administrativo revogado' using errcode='42501';end if;
  end if;
  return anterior.resultado;
 end if;
 if p_acao='uniforme_enviar' then
 resp:=m3_integracao.uniformes_enviar(p);
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,p_acao,p,resp);
 return resp;end if;
 perform set_config('m3.acao',p_acao,true);perform set_config('m3.evidencia',coalesce(p->>'evidencia','Operação autenticada '||p_acao),true);
 if p_acao in ('configurar','acesso_configurar','mapa_configurar') then
  if not private.usuario_admin() then raise exception 'Administração necessária' using errcode='42501';end if;
  if p_acao='configurar' then
   perform m3_integracao.exigir(exists(select 1 from public.inv_centros_custo where id=p->>'centro_estoque_id' and ativo),'Selecione o Almoxarifado Central');
   update m3_integracao.config set ativo=(p->>'ativo')::boolean,centro_estoque_id=p->>'centro_estoque_id',limite_baixa_centavos=case when p->'limite_baixa_centavos' is not null and p->'limite_baixa_centavos'<>'null'::jsonb then m3_integracao.centavos(p->'limite_baixa_centavos') else null end,updated_by=auth.uid(),updated_at=now();
  elsif p_acao='mapa_configurar' then
   insert into m3_integracao.mapa_centros(projeto_id,centro_inventario_id) values(p->>'projeto_id',p->>'centro_inventario_id') on conflict(projeto_id) do update set centro_inventario_id=excluded.centro_inventario_id;
  else
   perform m3_integracao.exigir(exists(select 1 from public.perfis where id=(p->>'usuario_id')::uuid and ativo),'Usuário ativo necessário');
   delete from m3_integracao.acessos where usuario_id=(p->>'usuario_id')::uuid;
   for x in select jsonb_array_elements_text(p->'projetos') loop insert into m3_integracao.acessos values((p->>'usuario_id')::uuid,x);end loop;
   delete from m3_integracao.responsabilidades where usuario_id=(p->>'usuario_id')::uuid;
   for x in select jsonb_array_elements_text(p->'setores') loop insert into m3_integracao.responsabilidades values((p->>'usuario_id')::uuid,x,coalesce((p->>'global')::boolean,false));end loop;
  end if;
  insert into public.m3_eventos_integrados(usuario_id,acao,antes,depois,evidencia) values(auth.uid(),p_acao,null,p,coalesce(p->>'evidencia','Configuração administrativa autorizada'));
  resp:=jsonb_build_object('id',null,'status','configurado');
 else
  perform m3_integracao.exigir((select ativo from m3_integracao.config),'Integração ainda não ativada pela Administração');
  case
   when p_acao=any(array['ativo_situacao','ativo_propor','ativo_homologar','ativo_bloquear','ativo_liberar','ativo_medir','ativo_valor','emprestimo_propor','emprestimo_aceitar','emprestimo_liberar','emprestimo_devolver','manutencao_abrir','manutencao_concluir','baixa_solicitar','baixa_parecer']) then v:=m3_integracao.ativos_comando(p_acao,p);
   when p_acao=any(array['nf_importar','nf_receber','servico_validar','entrega_propor','entrega_aceitar','entrega_liberar','entrega_expedir','entrega_confirmar']) then v:=m3_integracao.compras_comando(p_acao,p);
   when p_acao=any(array['operacao_registrar','operacao_classificar','operacao_ratear','operacao_pagar','receita_registrar','orcamento_registrar']) then v:=m3_integracao.financeiro_comando(p_acao,p);
   when p_acao=any(array['inventario_abrir','inventario_conferir','inventario_homologar','pendencia_parecer','pendencia_encerrar','pendencia_prorrogar']) then v:=m3_integracao.inventario_comando(p_acao,p);
   else raise exception 'Ação não reconhecida';
  end case;
  select jsonb_build_object('id',id,'status',status,'codigo',codigo,'codigo_frota',codigo_frota) into resp from public.m3_registros_integrados where id=v;
 end if;
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,p_acao,p,resp);return resp;
end;$function$
;
