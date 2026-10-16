CREATE OR REPLACE FUNCTION m3_integracao.comando(p_chave uuid, p_acao text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare anterior m3_integracao.requisicoes;v uuid;resp jsonb;projeto text;x text;r public.m3_registros_integrados;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if p_acao in ('oc_listar','oc_previa','oc_emitir','oc_aprovar','oc_recusar','oc_reenviar','oc_receber','oc_pagar','oc_finalizar','oc_documento') then return m3_integracao.oc_comando(p_chave,p_acao,p);end if;
 if p_acao in ('conferencia_listar','conferencia_salvar','conferencia_processar') then return m3_integracao.conferencia_comando(p_chave,p_acao,p);end if;
 if p_acao='uniforme_catalogar' then return m3_integracao.uniformes_catalogar(p_chave,p);end if;
 if p_acao in ('contrato_item_remover','contrato_item_restaurar') then return m3_integracao.contrato_item_estado(p_chave,p_acao,p);end if;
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
