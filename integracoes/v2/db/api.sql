create function m3_integracao.comando(p_chave uuid,p_acao text,p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare anterior m3_integracao.requisicoes;v uuid;resp jsonb;projeto text;x text;r public.m3_registros_integrados;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if not private.usuario_admin() and not exists(select 1 from public.perfis where id=auth.uid() and papel='operador') then raise exception 'Perfil de consulta não pode executar operações' using errcode='42501';end if;
 perform m3_integracao.exigir(p_chave is not null and jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Chave persistente e parâmetros válidos obrigatórios');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_chave::text,0));
 select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=p_chave;
 if found then
  perform m3_integracao.exigir(anterior.acao=p_acao and anterior.parametros=p,'Chave reutilizada com dados diferentes');
  if anterior.resultado->>'id' is not null then
   select * into r from public.m3_registros_integrados where id=(anterior.resultado->>'id')::uuid;
   if not m3_integracao.ler(r.tipo,r.projeto_id,r.projeto_local_id) then raise exception 'Acesso revogado à operação' using errcode='42501';end if;
  else
   if not private.usuario_admin() then raise exception 'Acesso administrativo revogado' using errcode='42501';end if;
  end if;
  return anterior.resultado;
 end if;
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
   when p_acao=any(array['ativo_propor','ativo_homologar','ativo_bloquear','ativo_liberar','ativo_medir','ativo_valor','emprestimo_propor','emprestimo_aceitar','emprestimo_liberar','emprestimo_devolver','manutencao_abrir','manutencao_concluir','baixa_solicitar','baixa_parecer']) then v:=m3_integracao.ativos_comando(p_acao,p);
   when p_acao=any(array['nf_importar','nf_receber','servico_validar','entrega_propor','entrega_aceitar','entrega_liberar','entrega_expedir','entrega_confirmar']) then v:=m3_integracao.compras_comando(p_acao,p);
   when p_acao=any(array['operacao_registrar','operacao_classificar','operacao_ratear','operacao_pagar','receita_registrar','orcamento_registrar']) then v:=m3_integracao.financeiro_comando(p_acao,p);
   when p_acao=any(array['inventario_abrir','inventario_conferir','inventario_homologar','pendencia_parecer','pendencia_encerrar','pendencia_prorrogar']) then v:=m3_integracao.inventario_comando(p_acao,p);
   else raise exception 'Ação não reconhecida';
  end case;
  select jsonb_build_object('id',id,'status',status,'codigo',codigo,'codigo_frota',codigo_frota) into resp from public.m3_registros_integrados where id=v;
 end if;
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,p_acao,p,resp);return resp;
end;$$;
create function public.m3_integracao_operar(p_chave uuid,p_acao text,p_parametros jsonb) returns jsonb language sql security invoker set search_path='' as $$
 select m3_integracao.comando(p_chave,p_acao,p_parametros);
$$;

create function m3_integracao.listar() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare resp jsonb;admin boolean;begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 admin:=private.usuario_admin();
 select jsonb_build_object(
 'perfil',(select jsonb_build_object('id',id,'nome',nome,'setor',setor,'papel',papel,'admin',admin) from public.perfis where id=auth.uid()),
 'setores',(select coalesce(jsonb_agg(setor),'[]') from m3_integracao.responsabilidades where usuario_id=auth.uid()),
 'config',(select jsonb_build_object('ativo',ativo,'centro_estoque_id',centro_estoque_id,'limite_baixa_centavos',case when admin then limite_baixa_centavos end) from m3_integracao.config),
 'projetos',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome)),'[]') from public.gdc_centros_custo where m3_integracao.projeto(id)),
 'registros',(select coalesce(jsonb_agg(to_jsonb(r) order by r.criado_em desc),'[]') from public.m3_registros_integrados r where m3_integracao.ler(r.tipo,r.projeto_id,r.projeto_local_id)),
 'validacoes',(select coalesce(jsonb_agg(to_jsonb(t) order by t.executado_em desc),'[]') from public.m3_validacoes_tecnicas t),
 'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.ocorrido_em desc),'[]') from (select e.* from public.m3_eventos_integrados e where (e.registro_id is null and admin) or exists(select 1 from public.m3_registros_integrados r where r.id=e.registro_id and m3_integracao.ler(r.tipo,r.projeto_id,r.projeto_local_id)) order by e.ocorrido_em desc limit 500) e),
 'usuarios',case when admin then (select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome,'setor',setor)),'[]') from public.perfis where ativo) else '[]'::jsonb end,
 'mapas',case when admin then (select coalesce(jsonb_agg(to_jsonb(m)),'[]') from m3_integracao.mapa_centros m) else '[]'::jsonb end,
 'centros',case when admin or m3_integracao.setor(array['estoque']) then (select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome)),'[]') from public.inv_centros_custo where ativo) else '[]'::jsonb end,
 'itens',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'produto',produto,'categoria',categoria,'unidade',unidade)),'[]') from public.inv_itens),
 'itens_contrato',(select coalesce(jsonb_agg(jsonb_build_object('projeto_id',centro_id,'item_id',item_id,'nome',nome,'unidade',unidade,'saldo',saldo,'cota',cota)),'[]') from public.gdc_itens_centro where m3_integracao.projeto(centro_id)),
 'compras',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'projeto_id',projeto_id,'status',status,'codigo_sc',codigo_sc,'codigo_oc',codigo_oc,'itens',payload->'ordemCompra'->'itensConsolidados')),'[]') from public.m3_solicitacoes_compra where m3_integracao.projeto(projeto_id))
 ) into resp;return resp;
end;$$;
create function public.m3_integracao_listar() returns jsonb language sql security invoker set search_path='' as $$ select m3_integracao.listar();$$;

create function m3_integracao.resumo(p_periodo date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare proj record;r record;linha jsonb;rows jsonb:='[]';comp bigint;realiz bigint;pago bigint;op bigint;dep bigint;receita bigint;orc bigint;pend bigint;v bigint;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 for proj in select id,nome from public.gdc_centros_custo where m3_integracao.projeto(id) loop
  comp:=0;realiz:=0;pago:=0;op:=0;dep:=0;pend:=0;receita:=null;orc:=null;
  for r in select * from public.m3_registros_integrados where tipo in ('operacao','receita','orcamento') and (dados->>'periodo')::date=p_periodo loop
   if r.tipo='operacao' then
    if r.projeto_id=proj.id then
     comp:=comp+coalesce((r.dados->>'comprometido')::bigint,0);realiz:=realiz+coalesce((r.dados->>'realizado')::bigint,0);pago:=pago+coalesce((r.dados->>'pago')::bigint,0);
     if r.dados->>'natureza'='depreciacao' then dep:=dep+(r.dados->>'realizado')::bigint;end if;
     if coalesce((r.dados->>'pendente_atribuicao')::boolean,false) or r.dados->>'natureza'='pendente_classificacao' then pend:=pend+1;end if;
    end if;
    if r.dados->>'natureza' in ('operacional','misto') then
     if r.dados->'rateio' is not null then
      for linha in select value from jsonb_array_elements(r.dados->'rateio') where value->>'projeto_id'=proj.id loop op:=op+(linha->>'valor_centavos')::bigint;end loop;
     elsif r.projeto_id=proj.id and not coalesce((r.dados->>'pendente_atribuicao')::boolean,false) then op:=op+case when r.dados->>'natureza'='misto' then (r.dados->>'custo_operacional_centavos')::bigint else (r.dados->>'realizado')::bigint end;end if;
    end if;
   elsif r.projeto_id=proj.id and r.tipo='receita' and r.status='validada' then receita:=coalesce(receita,0)+(r.dados->>'realizada')::bigint;
   elsif r.projeto_id=proj.id and r.tipo='orcamento' then orc:=coalesce(orc,0)+(r.dados->>'valor_centavos')::bigint;end if;
  end loop;
  rows:=rows||jsonb_build_array(jsonb_build_object('projeto_id',proj.id,'nome',proj.nome,'comprometido',comp,'realizado',realiz,'pago',pago,'operacional',op,'depreciacao',dep,'completo',op+dep,'receita_realizada',receita,'orcamento',orc,'resultado_parcial',case when receita is not null and pend=0 then receita-op-dep end,'margem_parcial',case when receita>0 and pend=0 then round((receita-op-dep)::numeric/receita*100,2) end,'registros_pendentes',pend,'resultado_gerencial_parcial',true));
 end loop;return rows;
end;$$;
create function public.m3_integracao_resumo(p_periodo date) returns jsonb language sql security invoker set search_path='' as $$ select m3_integracao.resumo(p_periodo);$$;
revoke all on all functions in schema m3_integracao from public,anon,authenticated;
grant execute on function m3_integracao.ativo(),m3_integracao.projeto(text),m3_integracao.setor(text[]),m3_integracao.ler(text,text,text),m3_integracao.comando(uuid,text,jsonb),m3_integracao.listar(),m3_integracao.resumo(date) to authenticated;
revoke all on function public.m3_integracao_operar(uuid,text,jsonb),public.m3_integracao_listar(),public.m3_integracao_resumo(date) from public,anon;
grant execute on function public.m3_integracao_operar(uuid,text,jsonb),public.m3_integracao_listar(),public.m3_integracao_resumo(date) to authenticated;
