create function m3_integracao.criar(p_tipo text,p_projeto text,p_status text,p_dados jsonb,p_origem uuid default null,p_ref text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare v uuid;begin
 insert into public.m3_registros_integrados(tipo,projeto_id,status,dados,origem_id,referencia,criado_por,atualizado_por)
 values(p_tipo,p_projeto,p_status,p_dados,p_origem,p_ref,auth.uid(),auth.uid()) returning id into v;return v;
end;$$;
create function m3_integracao.alterar(p_id uuid,p_status text,p_dados jsonb)
returns void language plpgsql security definer set search_path='' as $$
begin update public.m3_registros_integrados set status=p_status,dados=p_dados,atualizado_por=auth.uid(),atualizado_em=now() where id=p_id;end;$$;
create function m3_integracao.autorizar(p_setores text[],p_projeto text)
returns void language plpgsql security definer set search_path='' as $$
begin if not m3_integracao.setor(p_setores) or not m3_integracao.projeto(p_projeto) then raise exception 'Setor ou projeto sem autorização' using errcode='42501';end if;end;$$;
create function m3_integracao.codigo(p_tipo text) returns text language plpgsql security definer set search_path='' as $$
declare n bigint;begin
 case p_tipo when 'PAT' then n:=nextval('m3_integracao.pat');when 'FRT' then n:=nextval('m3_integracao.frt');when 'CTRL' then n:=nextval('m3_integracao.ctrl');when 'OSM' then n:=nextval('m3_integracao.osm');else raise exception 'Código inválido';end case;
 return p_tipo||'-'||lpad(n::text,greatest(6,length(n::text)),'0');end;$$;
create function m3_integracao.ativos_comando(p_acao text,p jsonb) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.m3_registros_integrados;a public.m3_registros_integrados;v uuid;d jsonb;e text:=trim(p->>'evidencia');s text;req_dir boolean;lim bigint;setor_parecer text;
begin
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
end;$$;
revoke all on all functions in schema m3_integracao from public,anon,authenticated;
grant execute on function m3_integracao.ativo(),m3_integracao.projeto(text),m3_integracao.setor(text[]),m3_integracao.ler(text,text,text) to authenticated;
