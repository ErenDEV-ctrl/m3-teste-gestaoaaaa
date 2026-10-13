create function m3_integracao.inventario_comando(p_acao text,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;v uuid;it jsonb;linha jsonb;snapshot jsonb;divs integer:=0;nomes uuid[]:=array[]::uuid[];ativo_id uuid;setor_parecer text;s text;
begin
 if p_acao='inventario_abrir' then
  perform m3_integracao.autorizar(array['operacional','patrimonio','frotas'],p->>'projeto_id');
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'codigo',codigo,'codigo_frota',codigo_frota,'descricao',dados->>'descricao','status',status,'projeto_origem_id',projeto_id,'projeto_local_id',projeto_local_id,'local_tipo',dados->>'local_tipo')),'[]') into snapshot
  from public.m3_registros_integrados where tipo='ativo' and status<>'baixado' and codigo is not null and (projeto_id=p->>'projeto_id' or projeto_local_id=p->>'projeto_id');
  return m3_integracao.criar('inventario',p->>'projeto_id','aberto',jsonb_build_object('data_referencia',current_date,'snapshot',snapshot,'titulo',p->>'titulo'));
 end if;
 select * into r from public.m3_registros_integrados where id=(p->>'id')::uuid for update;
 perform m3_integracao.exigir(found,'Inventário/pendência não encontrado');
 if p_acao='inventario_conferir' then
  perform m3_integracao.autorizar(array['operacional'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='inventario' and r.status='aberto' and jsonb_typeof(p->'linhas')='array' and jsonb_array_length(p->'linhas')=jsonb_array_length(r.dados->'snapshot'),'Confira todas as unidades do escopo');
  for linha in select value from jsonb_array_elements(p->'linhas') loop
   ativo_id:=(linha->>'ativo_id')::uuid;
   perform m3_integracao.exigir(not ativo_id=any(nomes),'Bem repetido na conferência');nomes:=array_append(nomes,ativo_id);
   select value into it from jsonb_array_elements(r.dados->'snapshot') where value->>'id'=ativo_id::text;
   perform m3_integracao.exigir(found and linha->>'resultado' in ('localizado','situacao_justificada','local_divergente','nao_localizado','danificado'),'Resultado fora do escopo ou não reconhecido');
   if linha->>'resultado' in ('local_divergente','nao_localizado','danificado') then
    perform m3_integracao.exigir(length(trim(linha->>'evidencia'))>0 and (linha->>'prazo')::date>=current_date and exists(select 1 from public.perfis where id=(linha->>'responsavel_id')::uuid and ativo),'Divergência exige responsável, prazo e evidência');
    v:=m3_integracao.criar('pendencia',r.projeto_id,'aberta',jsonb_build_object('ativo_id',ativo_id,'resultado',linha->>'resultado','evidencia',linha->>'evidencia','responsavel_id',linha->>'responsavel_id','prazo',(linha->>'prazo')::date,'critica',coalesce((linha->>'critica')::boolean,true),'exige_estoque',linha->>'resultado'='local_divergente','exige_financeiro',coalesce((linha->>'impacto_financeiro')::boolean,false),'exige_baixa',false),r.id);divs:=divs+1;
    if linha->>'resultado' in ('nao_localizado','danificado') then
     update public.m3_registros_integrados set status='bloqueado',dados=dados||jsonb_build_object('ocorrencia',linha->>'evidencia','pendencia_id',v),atualizado_por=auth.uid(),atualizado_em=now() where id=ativo_id and status='disponivel';
    end if;
   end if;
  end loop;
  perform m3_integracao.alterar(r.id,'conferido',r.dados||jsonb_build_object('conferencia',p->'linhas','divergencias',divs,'conferido_por',auth.uid(),'conferido_em',now()));
 elsif p_acao='inventario_homologar' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='inventario' and r.status='conferido' and length(trim(p->>'evidencia'))>0,'Conferência e termo de homologação obrigatórios');
  s:=case when (r.dados->>'divergencias')::integer>0 then 'homologado_com_ressalvas' else 'homologado' end;
  perform m3_integracao.alterar(r.id,s,r.dados||jsonb_build_object('termo',p->>'evidencia','resultado_historico',s,'homologado_em',now(),'homologado_por',auth.uid()));
 elsif p_acao='pendencia_parecer' then
  setor_parecer:=p->>'setor';
  perform m3_integracao.exigir(r.tipo='pendencia' and r.status='aberta' and setor_parecer in ('estoque','financeiro','diretoria') and length(trim(p->>'evidencia'))>0,'Parecer inválido');
  perform m3_integracao.autorizar(array[setor_parecer],r.projeto_id);
  insert into m3_integracao.pareceres(registro_id,setor,usuario_id,evidencia) values(r.id,setor_parecer,auth.uid(),p->>'evidencia');
  perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('ultimo_parecer',setor_parecer));
 elsif p_acao='pendencia_encerrar' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='pendencia' and r.status='aberta' and length(trim(p->>'evidencia'))>0 and exists(select 1 from public.m3_registros_integrados where id=r.origem_id and status in ('homologado','homologado_com_ressalvas')),'Pendência sem homologação ou resolução comprovada');
  if (r.dados->>'exige_estoque')::boolean then perform m3_integracao.exigir(exists(select 1 from m3_integracao.pareceres where registro_id=r.id and setor='estoque'),'Falta validação do Estoque');end if;
  if (r.dados->>'exige_financeiro')::boolean then perform m3_integracao.exigir(exists(select 1 from m3_integracao.pareceres where registro_id=r.id and setor='financeiro'),'Falta validação do Financeiro');end if;
  perform m3_integracao.alterar(r.id,'encerrada',r.dados||jsonb_build_object('resolucao',p->>'evidencia','encerrada_em',now(),'encerrada_por',auth.uid()));
  -- Preserve the original homologation status and snapshot indefinitely.
 elsif p_acao='pendencia_prorrogar' then
  perform m3_integracao.autorizar(array['patrimonio','frotas'],r.projeto_id);
  perform m3_integracao.exigir(r.tipo='pendencia' and r.status='aberta' and (p->>'prazo')::date>(r.dados->>'prazo')::date and length(trim(p->>'evidencia'))>0,'Prorrogação exige novo prazo e justificativa');
  perform m3_integracao.alterar(r.id,r.status,r.dados||jsonb_build_object('prazo',(p->>'prazo')::date,'prorrogacao',p->>'evidencia'));
 else raise exception 'Ação de inventário desconhecida';end if;
 return r.id;
end;$$;
