CREATE OR REPLACE FUNCTION m3_integracao.ativos_comando(p_acao text, p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.m3_registros_integrados;a public.m3_registros_integrados;v uuid;d jsonb;e text:=trim(p->>'evidencia');s text;req_dir boolean;lim bigint;setor_parecer text;
begin

 if p_acao='ativo_situacao' then
  select * into a from public.m3_registros_integrados where id=(p->>'id')::uuid for update;
  perform m3_integracao.exigir(found and a.tipo='ativo','Bem não encontrado');
  perform m3_integracao.autorizar(case when a.dados->>'tipo_bem'='veiculo' then array['frotas'] else array['patrimonio'] end,coalesce(a.projeto_local_id,a.projeto_id));
  perform m3_integracao.exigir(a.atualizado_em=(p->>'versao')::timestamptz,'A situação mudou. Atualize a tela antes de alterar');
  perform m3_integracao.exigir(length(e)>0 and p->>'situacao' in ('em_uso','em_manutencao','baixa'),'Situação e justificativa obrigatórias');
  perform m3_integracao.exigir(a.status in ('disponivel','bloqueado'),'Bem em conferência ou baixa não permite alteração de situação');
  if p->>'situacao'='em_manutencao' then
   if a.status='disponivel' then perform m3_integracao.alterar(a.id,'bloqueado',a.dados||jsonb_build_object('ocorrencia',e));end if;
   if not exists(select 1 from public.m3_registros_integrados m where m.tipo='manutencao' and m.dados->>'ativo_id'=a.id::text and m.status='aberta') then
    v:=m3_integracao.ativos_comando('manutencao_abrir',p||jsonb_build_object('oficina',p->>'oficina'));
   end if;
  elsif p->>'situacao'='em_uso' then
   perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados m where m.tipo='manutencao' and m.dados->>'ativo_id'=a.id::text and m.status='aberta'),'Conclua a manutenção antes de retornar ao uso');
   if a.status='bloqueado' then perform m3_integracao.ativos_comando('ativo_liberar',p);end if;
  else
   perform m3_integracao.exigir(a.dados->>'tipo_bem'<>'veiculo','Baixa de veículo segue o processo específico');
   perform m3_integracao.ativos_comando('baixa_solicitar',p);
  end if;
  return a.id;
 end if;
 if p_acao='ativo_propor' then
  perform m3_integracao.autorizar(array['operacional','patrimonio','frotas'],p->>'projeto_id');
  perform m3_integracao.exigir(length(trim(p->>'descricao'))>0 and p->>'tipo_bem' in ('maquina','veiculo') and p->>'propriedade' in ('proprio','alugado','terceiro'),'Identificação do bem incompleta');
  if p->'valor_centavos' is not null and p->'valor_centavos'<>'null'::jsonb then perform m3_integracao.centavos(p->'valor_centavos');end if;
  d:=jsonb_build_object('descricao',trim(p->>'descricao'),'tipo_bem',p->>'tipo_bem','propriedade',p->>'propriedade','marca',p->>'marca','modelo',p->>'modelo','serie',nullif(trim(p->>'serie'),''),'documentacao_pendente',coalesce((p->>'documentacao_pendente')::boolean,true),'valor_centavos',p->'valor_centavos','pagador_id',p->>'projeto_id','local_tipo','projeto','origem_cadastro','existente');
  v:=m3_integracao.criar('ativo',p->>'projeto_id','proposto',d);
  update public.m3_registros_integrados set projeto_local_id=projeto_id,identidade=case when nullif(trim(p->>'serie'),'') is not null then 'SERIE:'||lower(coalesce(trim(p->>'marca'),''))||':'||lower(trim(p->>'serie')) else null end where id=v;
  return v;
 end if;
 select * into r from public.m3_registros_integrados where id=(p->>'id')::uuid for update;
 perform m3_integracao.exigir(found,'Registro não encontrado');
 if p_acao in ('ativo_homologar','ativo_bloquear','ativo_liberar','ativo_medir','ativo_valor','emprestimo_propor','manutencao_abrir','baixa_solicitar') then
  perform m3_integracao.exigir(r.tipo='ativo','Selecione um ativo');a:=r;
 else
  select * into a from public.m3_registros_integrados where id=(r.dados->>'ativo_id')::uuid for update;
  perform m3_integracao.exigir(found and a.tipo='ativo','Ativo vinculado não encontrado');
 end if;
 if p_acao='ativo_homologar' then
  perform m3_integracao.autorizar(case when a.dados->>'tipo_bem'='veiculo' then array['frotas'] else array['patrimonio'] end,a.projeto_id);
  perform m3_integracao.exigir(a.status in ('proposto','recebido_aguardando_homologacao') and length(e)>0,'Bem já homologado ou sem evidência');
  perform m3_integracao.alterar(a.id,'disponivel',a.dados||jsonb_build_object('conferencia',e,'homologado_por',auth.uid(),'homologado_em',now()));
  update public.m3_registros_integrados set codigo=m3_integracao.codigo(case when a.dados->>'propriedade'='proprio' then 'PAT' else 'CTRL' end),codigo_frota=case when a.dados->>'tipo_bem'='veiculo' then m3_integracao.codigo('FRT') end where id=a.id;
 elsif p_acao='ativo_bloquear' then
  perform m3_integracao.autorizar(array['operacional','estoque','patrimonio','frotas'],coalesce(a.projeto_local_id,a.projeto_id));
  perform m3_integracao.exigir(a.status='disponivel' and length(e)>0,'Ativo indisponível ou sem ocorrência');
  perform m3_integracao.alterar(a.id,'bloqueado',a.dados||jsonb_build_object('ocorrencia',e));
 elsif p_acao='ativo_liberar' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],coalesce(a.projeto_local_id,a.projeto_id));
  perform m3_integracao.exigir(a.status='bloqueado' and length(e)>0,'Avaliação e evidência obrigatórias');
  perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados m where m.tipo='manutencao' and m.dados->>'ativo_id'=a.id::text and m.status='aberta'),'Manutenção ainda aberta');
  perform m3_integracao.alterar(a.id,'disponivel',a.dados||jsonb_build_object('liberacao',e,'liberado_por',auth.uid()));
 elsif p_acao='ativo_medir' then
  perform m3_integracao.autorizar(array['operacional','patrimonio','frotas'],coalesce(a.projeto_local_id,a.projeto_id));
  perform m3_integracao.exigir(a.status<>'baixado' and (p->>'km')::numeric>=coalesce((a.dados->>'km')::numeric,0) and (p->>'horas')::numeric>=coalesce((a.dados->>'horas')::numeric,0),'Medições não podem retroceder');
  perform m3_integracao.alterar(a.id,a.status,a.dados||jsonb_build_object('km',(p->>'km')::numeric,'horas',(p->>'horas')::numeric,'medido_em',now(),'medicoes',coalesce(a.dados->'medicoes','[]'::jsonb)||jsonb_build_array(jsonb_build_object('km',(p->>'km')::numeric,'horas',(p->>'horas')::numeric,'em',now()))));
 elsif p_acao='ativo_valor' then
  perform m3_integracao.autorizar(array['financeiro'],a.projeto_id);
  perform m3_integracao.exigir(length(e)>0,'Evidência financeira obrigatória');
  perform m3_integracao.alterar(a.id,a.status,a.dados||jsonb_build_object('valor_centavos',m3_integracao.centavos(p->'valor_centavos'),'vida_util_meses',(p->>'vida_util_meses')::integer,'valor_validado_por',auth.uid(),'valor_evidencia',e));
 elsif p_acao='emprestimo_propor' then
  perform m3_integracao.autorizar(array['operacional','patrimonio','frotas'],coalesce(a.projeto_local_id,a.projeto_id));
  perform m3_integracao.exigir(a.status='disponivel' and p->>'destino_id'<>coalesce(a.projeto_local_id,a.projeto_id) and (p->>'devolucao_prevista')::date>=current_date,'Destino/prazo inválido ou ativo indisponível');
  perform m3_integracao.exigir(exists(select 1 from public.gdc_centros_custo where id=p->>'destino_id') and exists(select 1 from public.gdc_centros_custo where id=p->>'pagador_id'),'Destino e pagador precisam existir');
  v:=m3_integracao.criar('emprestimo',a.projeto_id,'proposto',jsonb_build_object('ativo_id',a.id,'destino_id',p->>'destino_id','pagador_id',p->>'pagador_id','local_anterior_id',a.projeto_local_id,'pagador_anterior_id',a.dados->>'pagador_id','devolucao_prevista',(p->>'devolucao_prevista')::date),a.id);
  update public.m3_registros_integrados set projeto_local_id=p->>'destino_id' where id=v;return v;
 elsif p_acao='emprestimo_aceitar' then
  perform m3_integracao.autorizar(array['operacional'],r.projeto_local_id);
  perform m3_integracao.exigir(r.tipo='emprestimo' and r.status='proposto','Empréstimo sem proposta');
  perform m3_integracao.alterar(r.id,'aceito',r.dados||jsonb_build_object('aceito_por',auth.uid(),'aceito_em',now()));
 elsif p_acao='emprestimo_liberar' then
  perform m3_integracao.autorizar(array['estoque'],a.projeto_id);
  perform m3_integracao.exigir(m3_integracao.projeto(r.projeto_local_id) and r.status='aceito' and a.status='disponivel' and length(e)>0 and length(trim(p->>'recebedor'))>0,'Aceite, disponibilidade, recebedor e comprovante obrigatórios');
  perform m3_integracao.alterar(r.id,'liberado',r.dados||jsonb_build_object('recebedor',p->>'recebedor','comprovante',e,'liberado_em',now()));
  update public.m3_registros_integrados set projeto_local_id=r.projeto_local_id,dados=a.dados||jsonb_build_object('pagador_id',r.dados->>'pagador_id','local_tipo','projeto'),atualizado_por=auth.uid(),atualizado_em=now() where id=a.id;
 elsif p_acao='emprestimo_devolver' then
  perform m3_integracao.autorizar(array['estoque','patrimonio','frotas'],a.projeto_id);
  perform m3_integracao.exigir(r.tipo='emprestimo' and r.status='liberado' and a.status='disponivel' and length(e)>0,'Retorno físico precisa de confirmação; bem bloqueado exige avaliação');
  perform m3_integracao.alterar(r.id,'devolvido',r.dados||jsonb_build_object('retorno_evidencia',e,'devolvido_em',now()));
  update public.m3_registros_integrados set projeto_local_id=r.dados->>'local_anterior_id',dados=a.dados||jsonb_build_object('pagador_id',r.dados->>'pagador_anterior_id'),atualizado_por=auth.uid(),atualizado_em=now() where id=a.id;
 elsif p_acao='manutencao_abrir' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],a.projeto_id);
  perform m3_integracao.exigir(a.status='bloqueado' and length(e)>0,'Registre a ocorrência e bloqueie o bem antes da OSM');
  v:=m3_integracao.criar('manutencao',a.projeto_id,'aberta',jsonb_build_object('ativo_id',a.id,'descricao',e,'pagador_id',a.dados->>'pagador_id','limite_km',p->'limite_km','limite_horas',p->'limite_horas','limite_data',p->>'limite_data','oficina',p->>'oficina'),a.id);
  update public.m3_registros_integrados set codigo=m3_integracao.codigo('OSM'),projeto_local_id=a.projeto_local_id where id=v;return v;
 elsif p_acao='manutencao_concluir' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],a.projeto_id);
  perform m3_integracao.exigir(r.tipo='manutencao' and r.status='aberta' and length(e)>0,'OSM e evidência de execução obrigatórias');
  perform m3_integracao.alterar(r.id,'concluida',r.dados||jsonb_build_object('execucao_evidencia',e,'concluida_em',now()));
  -- Deliberately does not release the asset. Evaluation is a separate command.
 elsif p_acao='baixa_solicitar' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],a.projeto_id);
  perform m3_integracao.exigir(a.codigo is not null and a.status in ('disponivel','bloqueado') and length(e)>0,'Bem ou justificativa inválidos');
  perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados l where l.tipo='emprestimo' and l.dados->>'ativo_id'=a.id::text and l.status in ('proposto','aceito','liberado')),'Resolva o empréstimo antes da baixa');
  select limite_baixa_centavos into lim from m3_integracao.config;
  req_dir:=lim is null or coalesce((p->>'critico')::boolean,true) or a.dados->>'valor_centavos' is null or (a.dados->>'valor_centavos')::bigint>=lim;
  v:=m3_integracao.criar('baixa',a.projeto_id,'pendente',jsonb_build_object('ativo_id',a.id,'motivo',e,'exige_diretoria',req_dir),a.id);
  perform m3_integracao.alterar(a.id,'em_baixa',a.dados);return v;
 elsif p_acao='baixa_parecer' then
  setor_parecer:=p->>'setor';
  perform m3_integracao.exigir(setor_parecer in ('patrimonio','financeiro','diretoria') and r.tipo='baixa' and r.status='pendente' and length(e)>0,'Parecer inválido');
  perform m3_integracao.autorizar(case when setor_parecer='patrimonio' then array['patrimonio','frotas'] else array[setor_parecer] end,a.projeto_id);
  insert into m3_integracao.pareceres(registro_id,setor,usuario_id,evidencia) values(r.id,setor_parecer,auth.uid(),e);
  if exists(select 1 from m3_integracao.pareceres where registro_id=r.id and setor='patrimonio') and exists(select 1 from m3_integracao.pareceres where registro_id=r.id and setor='financeiro') and
  (not (r.dados->>'exige_diretoria')::boolean or exists(select 1 from m3_integracao.pareceres where registro_id=r.id and setor='diretoria')) then
   perform m3_integracao.alterar(r.id,'aprovada',r.dados||jsonb_build_object('encerrada_em',now()));perform m3_integracao.alterar(a.id,'baixado',a.dados);
  else perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('ultimo_parecer',setor_parecer));end if;
 else raise exception 'Ação patrimonial desconhecida';end if;
 return r.id;
end;$function$
;
CREATE OR REPLACE FUNCTION m3_integracao.comando(p_chave uuid, p_acao text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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