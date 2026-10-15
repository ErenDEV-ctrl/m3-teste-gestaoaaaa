create table if not exists m3_integracao.uniforme_pedidos(
 id uuid primary key default gen_random_uuid(),requisicao_id text not null unique references public.m3_requisicoes_estoque(id) on delete cascade,
 projeto_id text not null references public.gdc_centros_custo(id),competencia date not null,
 colaboradores jsonb not null,totais jsonb not null,observacao text not null default '',assinatura text not null,
 usuario_id uuid not null references auth.users(id),criado_em timestamptz not null default now(),
 unique(projeto_id,competencia,assinatura)
);
alter table m3_integracao.uniforme_pedidos enable row level security;
revoke all on m3_integracao.uniforme_pedidos from public,anon,authenticated;
create index if not exists uniforme_pedidos_projeto_data on m3_integracao.uniforme_pedidos(projeto_id,criado_em desc);
create or replace function m3_integracao.uniformes_ler(p jsonb) returns jsonb language plpgsql security invoker set search_path='' as $unif$
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and m3_integracao.setor(array['operacional','estoque']) and exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Operacional ou Estoque necessário');
 return jsonb_build_object(
 'catalogo',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',produto,'unidade',unidade) order by produto),'[]'::jsonb) from public.inv_itens where produto ~* '^(camisa|camiseta|calça|calca|bota|botina|sapato|calçado|calcado|jaleco|avental|bermuda|meia|kit[[:space:]]+blusa)'),
 'pedidos',(select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc),'[]'::jsonb) from (
 select u.id,u.requisicao_id,u.projeto_id,c.nome projeto_nome,u.competencia,u.colaboradores,u.totais,u.observacao,u.criado_em,r.status,
 'UNIF-'||lpad(n.numero::text,4,'0') codigo
 from m3_integracao.uniforme_pedidos u join public.m3_requisicoes_estoque r on r.id=u.requisicao_id join public.gdc_centros_custo c on c.id=u.projeto_id
 left join m3_integracao.solicitacao_numeros n on n.solicitacao_id=u.requisicao_id
 where m3_integracao.projeto(u.projeto_id) and (nullif(p->>'requisicao_id','') is null or u.requisicao_id=p->>'requisicao_id')
 order by u.criado_em desc limit 100) x));
end;$unif$;
create or replace function m3_integracao.uniformes_enviar(p jsonb) returns jsonb language plpgsql security invoker set search_path='' as $unif$
declare proj text:=p->>'projeto_id';periodo date:=(p->>'competencia')::date;obs text:=trim(coalesce(p->>'observacao',''));
 pessoa jsonb;linha jsonb;item public.inv_itens;clean jsonb:='[]';pecas jsonb;total jsonb;reqitens jsonb:='[]';nome text;mat text;chave text;vistos text[]:='{}';ids text[];q numeric;
 pid uuid:=gen_random_uuid();rid text;sig text;anterior m3_integracao.uniforme_pedidos;contrato text;n bigint;who text;amount integer:=0;
begin
 perform m3_integracao.autorizar(array['operacional'],proj);
 perform m3_integracao.exigir(exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Perfil de consulta não envia pedidos');
 perform m3_integracao.exigir(periodo=make_date(extract(year from periodo)::int,case when extract(month from periodo)<=6 then 1 else 7 end,1) and extract(year from periodo) between 2020 and 2100,'Informe o semestre do pedido');
 perform m3_integracao.exigir(jsonb_typeof(p->'colaboradores')='array' and jsonb_array_length(p->'colaboradores') between 1 and 200 and length(obs)<=1000,'Informe de 1 a 200 colaboradores e observação de até 1.000 caracteres');
 for pessoa in select value from jsonb_array_elements(p->'colaboradores') loop
 nome:=trim(regexp_replace(coalesce(pessoa->>'nome',''),'[[:space:]]+',' ','g'));mat:=trim(coalesce(pessoa->>'matricula',''));chave:=lower(nome)||'#'||lower(mat);
 perform m3_integracao.exigir(length(nome) between 2 and 160 and length(mat)<=40 and not chave=any(vistos),'Confira o nome. Colaboradores repetidos precisam de matrículas distintas');vistos:=array_append(vistos,chave);
 perform m3_integracao.exigir(jsonb_typeof(pessoa->'itens')='array' and jsonb_array_length(pessoa->'itens') between 1 and 20,'Selecione ao menos uma peça por colaborador');
 pecas:='[]';ids:='{}';
 for linha in select value from jsonb_array_elements(pessoa->'itens') loop
 select * into item from public.inv_itens where id=linha->>'inventario_id' and produto ~* '^(camisa|camiseta|calça|calca|bota|botina|sapato|calçado|calcado|jaleco|avental|bermuda|meia|kit[[:space:]]+blusa)';
 perform m3_integracao.exigir(found and not item.id=any(ids),'Item inválido ou repetido para o colaborador');
 q:=(linha->>'quantidade')::numeric;
 perform m3_integracao.exigir(jsonb_typeof(linha->'quantidade')='number' and q between 1 and 100 and q=trunc(q),'Informe quantidades inteiras de 1 a 100');
 ids:=array_append(ids,item.id);amount:=amount+1;perform m3_integracao.exigir(amount<=3000,'Pedido muito grande; divida em pedidos menores');
 pecas:=pecas||jsonb_build_array(jsonb_build_object('inventario_id',item.id,'nome',item.produto,'unidade',item.unidade,'quantidade',q));
 end loop;
 select jsonb_agg(value order by value->>'inventario_id') into pecas from jsonb_array_elements(pecas);
 clean:=clean||jsonb_build_array(jsonb_build_object('nome',nome,'matricula',mat,'itens',pecas));
 end loop;
 select jsonb_agg(value order by lower(value->>'nome'),lower(value->>'matricula')) into clean from jsonb_array_elements(clean);
 select jsonb_agg(to_jsonb(t) order by t.nome) into total from (
 select i->>'inventario_id' inventario_id,i->>'nome' nome,i->>'unidade' unidade,sum((i->>'quantidade')::numeric) quantidade
 from jsonb_array_elements(clean) c cross join lateral jsonb_array_elements(c->'itens') i group by 1,2,3) t;
 perform m3_integracao.exigir(jsonb_array_length(total)<=100,'Máximo de 100 itens diferentes por pedido');
 sig:=md5(clean::text||obs);perform pg_advisory_xact_lock(hashtextextended('uniforme:'||proj||periodo::text||sig,0));
 select * into anterior from m3_integracao.uniforme_pedidos where projeto_id=proj and competencia=periodo and assinatura=sig;
 if found then return jsonb_build_object('id',anterior.id,'requisicao_id',anterior.requisicao_id,'duplicado',true);end if;
 for linha in select value from jsonb_array_elements(total) loop
 select case when count(*)=1 then min(gc.item_id) end into contrato from public.gdc_itens_centro gc where gc.centro_id=proj and lower(trim(gc.nome))=lower(trim(linha->>'nome')) and upper(trim(gc.unidade))=upper(trim(linha->>'unidade'));
 reqitens:=reqitens||jsonb_build_array(jsonb_build_object('id',coalesce(contrato,'EXTRA-UNIF-'||(linha->>'inventario_id')),'nome',linha->>'nome','unidade',linha->>'unidade','qtdSolicitada',(linha->>'quantidade')::numeric,'foraContrato',contrato is null,'inventarioItemId',linha->>'inventario_id'));
 end loop;
 rid:='REQ-UNI-'||pid::text;select pf.nome into who from public.perfis pf where pf.id=auth.uid();
 insert into public.m3_requisicoes_estoque(id,projeto_id,status,solicitante_id,solicitante_nome,payload)
 values(rid,proj,'pendente',auth.uid(),who,jsonb_build_object('id',rid,'projetoId',proj,'status','pendente','data',now(),'tipoSolicitacao','uniforme','competencia',periodo,'uniformeId',pid,'solicitante',jsonb_build_object('id',auth.uid(),'nome',who),'justificativa','Solicitação semestral de uniformes — '||to_char(periodo,'YYYY')||'/'||case when extract(month from periodo)=1 then '1' else '2' end||' · '||jsonb_array_length(clean)||' colaboradores. '||obs,'itens',reqitens));
 select numero into n from m3_integracao.solicitacao_numeros where solicitacao_id=rid;
 update public.m3_requisicoes_estoque set payload=payload||jsonb_build_object('codigoUniforme','UNIF-'||lpad(n::text,4,'0')) where id=rid;
 insert into m3_integracao.uniforme_pedidos(id,requisicao_id,projeto_id,competencia,colaboradores,totais,observacao,assinatura,usuario_id) values(pid,rid,proj,periodo,clean,total,obs,sig,auth.uid());
 insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia) values(proj,auth.uid(),'uniforme_enviar',jsonb_build_object('requisicao_id',rid,'colaboradores',jsonb_array_length(clean),'itens',jsonb_array_length(total)),'Pedido semestral de uniformes enviado ao Estoque');
 return jsonb_build_object('id',pid,'requisicao_id',rid,'codigo','UNIF-'||lpad(n::text,4,'0'),'duplicado',false);
end;$unif$;
revoke all on function m3_integracao.uniformes_ler(jsonb),m3_integracao.uniformes_enviar(jsonb) from public,anon,authenticated;
do $lab$ begin if to_regprocedure('m3_demo.proteger_gravacao()') is not null and not exists(select 1 from pg_trigger where tgrelid='m3_integracao.uniforme_pedidos'::regclass and tgname='demo_sessao_atual') then execute 'create trigger demo_sessao_atual before insert or update or delete on m3_integracao.uniforme_pedidos for each row execute function m3_demo.proteger_gravacao()';end if;end;$lab$;

CREATE OR REPLACE FUNCTION m3_integracao.comando(p_chave uuid, p_acao text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare anterior m3_integracao.requisicoes;v uuid;resp jsonb;projeto text;x text;r public.m3_registros_integrados;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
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
