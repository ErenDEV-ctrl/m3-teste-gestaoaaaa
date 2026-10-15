create table if not exists m3_integracao.frota_condutores (
 ativo_id uuid primary key references public.m3_registros_integrados(id),
 nome text not null default '',telefone text not null default '',cnh text not null default '',categoria text not null default '',validade date,
 atualizado_por uuid not null references auth.users(id),atualizado_em timestamptz not null default now()
);
alter table m3_integracao.frota_condutores enable row level security;
revoke all on m3_integracao.frota_condutores from public,anon,authenticated;
create or replace function m3_integracao.frota_condutor_salvar(p_ativo uuid,p jsonb) returns void language plpgsql security invoker set search_path='' as $condutor$
declare a public.m3_registros_integrados; anterior jsonb;n text;t text;c text;cat text;v date;
begin
 select * into a from public.m3_registros_integrados where id=p_ativo for update;
 perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo','Veículo não encontrado');
 perform m3_integracao.autorizar(array['frotas'],a.projeto_id);
 perform m3_integracao.exigir(jsonb_typeof(p)='object','Dados do condutor inválidos');
 n:=trim(coalesce(p->>'nome',''));t:=trim(coalesce(p->>'telefone',''));c:=regexp_replace(coalesce(p->>'cnh',''),'[^0-9]','','g');cat:=upper(trim(coalesce(p->>'categoria','')));v:=nullif(p->>'validade','')::date;
 perform m3_integracao.exigir(length(n)<=160 and length(t)<=30 and (t='' or (length(regexp_replace(t,'[^0-9]','','g')) between 10 and 13)),'Confira nome e telefone do condutor');
 perform m3_integracao.exigir((c='' or length(c)=11) and (cat='' or cat in ('ACC','A','B','AB','C','AC','D','AD','E','AE')),'CNH deve conter 11 dígitos e categoria válida');
 perform m3_integracao.exigir(n<>'' or (t='' and c='' and cat='' and v is null),'Informe o nome do condutor');
 select to_jsonb(x) into anterior from m3_integracao.frota_condutores x where ativo_id=p_ativo;
 insert into m3_integracao.frota_condutores(ativo_id,nome,telefone,cnh,categoria,validade,atualizado_por)
 values(p_ativo,n,t,c,cat,v,auth.uid()) on conflict(ativo_id) do update set nome=excluded.nome,telefone=excluded.telefone,cnh=excluded.cnh,categoria=excluded.categoria,validade=excluded.validade,atualizado_por=auth.uid(),atualizado_em=clock_timestamp();
 insert into m3_integracao.frota_auditoria(usuario_id,acao,referencia,antes,depois) values(auth.uid(),'condutor_salvar',p_ativo::text,anterior,jsonb_build_object('nome',n,'telefone',t,'cnh',c,'categoria',cat,'validade',v));
end;$condutor$;
revoke all on function m3_integracao.frota_condutor_salvar(uuid,jsonb) from public,anon,authenticated;
do $lab$
begin
 if to_regprocedure('m3_demo.proteger_gravacao()') is not null then
 execute 'create trigger demo_sessao_atual before insert or update or delete on m3_integracao.frota_condutores for each row execute function m3_demo.proteger_gravacao()';
 end if;
end;$lab$;

CREATE OR REPLACE FUNCTION m3_integracao.frota_api(p_acao text, p_chave uuid, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
<<frota_api>>
declare anterior m3_integracao.frota_operacoes;c m3_integracao.frota_cartoes;oldrow m3_integracao.frota_consumos;
 leitura m3_integracao.frota_km;a public.m3_registros_integrados;it jsonb;depois jsonb;resp jsonb;refs text[]:='{}';
 ref text;proj text;asset uuid;periodo date;inicio date;fim date;fuel text;litros numeric;valor bigint;placa text;v uuid;op uuid;
 novas integer:=0;duplicadas integer:=0;erros jsonb:='[]';total_litros numeric:=0;total_valor bigint:=0;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 perform m3_integracao.exigir(jsonb_typeof(p)='object' and pg_column_size(p)<1000000,'Parâmetros inválidos ou lote muito grande');
 if p_acao='listar' then return m3_integracao.frota_ler(p);end if;
 perform m3_integracao.exigir((select ativo from m3_integracao.config),'Integração desativada pela Administração');
 if not exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta') then raise exception 'Perfil de consulta não pode alterar Frotas' using errcode='42501';end if;
 if p_acao in ('veiculo_salvar','veiculo_editar','veiculo_excluir','veiculo_restaurar') then
 select * into a from public.m3_registros_integrados where id=(p->>'ativo_id')::uuid for update;
 perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo','Veículo não encontrado');
 perform m3_integracao.autorizar(case when p_acao='veiculo_salvar' then array['operacional','frotas'] else array['frotas'] end,a.projeto_id);
 else perform m3_integracao.exigir(m3_integracao.setor(array['frotas','financeiro']),'Frotas ou Financeiro necessário');end if;
 -- All mutating requests have a persistent key; retries return the original result.
 if p_acao<>'preview' then
 perform m3_integracao.exigir(p_chave is not null,'Chave da operação obrigatória');perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||p_chave::text,0));
 select * into anterior from m3_integracao.frota_operacoes where usuario_id=auth.uid() and chave=p_chave;
 if found then
 perform m3_integracao.exigir(anterior.acao=p_acao and anterior.parametros=p,'Chave reutilizada com outros dados');
 if p_acao='mapear' then for it in select value from jsonb_array_elements(p->'cartoes') loop perform m3_integracao.exigir(m3_integracao.projeto(it->>'projeto_id'),'Acesso ao projeto revogado');end loop;
 elsif p_acao='importar' then for it in select value from jsonb_array_elements(p->'linhas') loop perform m3_integracao.exigir(exists(select 1 from m3_integracao.frota_cartoes x where x.referencia=upper(regexp_replace(it->>'referencia','[^A-Za-z0-9]','','g')) and m3_integracao.projeto(x.projeto_id)),'Acesso ao cartão revogado');end loop;end if;
 return anterior.resultado;end if;
 end if;

 if p_acao in ('veiculo_editar','veiculo_excluir','veiculo_restaurar') then
 perform m3_integracao.exigir((p->>'versao')::timestamptz=a.atualizado_em,'Cadastro alterado por outro usuário. Atualize antes de continuar');
 perform set_config('m3.acao',p_acao,true);
 perform set_config('m3.evidencia',case p_acao when 'veiculo_editar' then 'Cadastro do veículo editado pelo responsável' when 'veiculo_excluir' then 'Cadastro excluído da lista de Frotas, recuperável e com histórico preservado' else 'Cadastro de veículo restaurado' end,true);
 if p_acao='veiculo_editar' then
  perform m3_integracao.exigir(a.status<>'excluido','Restaure o veículo antes de editar');
  perform m3_integracao.exigir(length(trim(p->>'descricao')) between 1 and 200 and length(coalesce(p->>'marca',''))<=100 and length(coalesce(p->>'modelo',''))<=100,'Informe nome (até 200 caracteres), marca e modelo válidos');
  placa:=nullif(upper(regexp_replace(coalesce(p->>'placa',''),'[^A-Za-z0-9]','','g')),'');
  perform m3_integracao.exigir(placa is null or placa~'^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$','Informe uma placa válida');
  if p ? 'condutor' then perform m3_integracao.frota_condutor_salvar(a.id,p->'condutor');end if;
  update public.m3_registros_integrados set dados=a.dados||jsonb_build_object('descricao',trim(p->>'descricao'),'marca',trim(coalesce(p->>'marca','')),'modelo',trim(coalesce(p->>'modelo',''))),atualizado_por=auth.uid(),atualizado_em=clock_timestamp() where id=a.id;
  insert into m3_integracao.frota_veiculos(ativo_id,placa,atualizado_por) values(a.id,placa,auth.uid()) on conflict(ativo_id) do update set placa=excluded.placa,atualizado_por=auth.uid(),atualizado_em=clock_timestamp();
 elsif p_acao='veiculo_excluir' then
  perform m3_integracao.exigir(a.status in ('proposto','disponivel','bloqueado','baixado'),'Conclua o fluxo pendente do veículo antes de excluir');
  perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados r where r.dados->>'ativo_id'=a.id::text and ((r.tipo='emprestimo' and r.status in ('proposto','aceito','liberado')) or (r.tipo='manutencao' and r.status='aberta') or (r.tipo='baixa' and r.status='pendente'))),'Conclua empréstimos, manutenções e baixas em andamento antes de excluir');
  perform m3_integracao.exigir(not exists(select 1 from m3_integracao.frota_cartoes where ativo_id=a.id),'Desvincule os cartões do veículo antes de excluir');
  perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados r where r.tipo='entrega' and r.status not in ('confirmada','cancelada') and r.dados->'ativos_ids' @> jsonb_build_array(a.id::text)),'Conclua a distribuição do veículo antes de excluir');
  update public.m3_registros_integrados set status='excluido',dados=a.dados||jsonb_build_object('situacao_antes_exclusao',a.status,'excluido_em',clock_timestamp(),'excluido_por',auth.uid()),atualizado_por=auth.uid(),atualizado_em=clock_timestamp() where id=a.id;
 else
  perform m3_integracao.exigir(a.status='excluido' and a.dados->>'situacao_antes_exclusao' in ('proposto','disponivel','bloqueado','baixado'),'Cadastro não está disponível para restauração');
  update public.m3_registros_integrados set status=a.dados->>'situacao_antes_exclusao',dados=(a.dados-'situacao_antes_exclusao'-'excluido_em'-'excluido_por')||jsonb_build_object('restaurado_em',clock_timestamp(),'restaurado_por',auth.uid()),atualizado_por=auth.uid(),atualizado_em=clock_timestamp() where id=a.id;
 end if;
 insert into m3_integracao.frota_auditoria(usuario_id,acao,referencia,antes,depois) select auth.uid(),p_acao,a.id::text,to_jsonb(a),to_jsonb(r)||jsonb_build_object('placa_atual',(select x.placa from m3_integracao.frota_veiculos x where x.ativo_id=a.id)) from public.m3_registros_integrados r where r.id=a.id;
 resp:=jsonb_build_object('status','salvo','id',a.id);
 elsif p_acao='veiculo_salvar' then
 perform m3_integracao.exigir(a.status<>'excluido','Veículo excluído. Restaure antes de alterar leituras');
 placa:=nullif(upper(regexp_replace(coalesce(p->>'placa',''),'[^A-Za-z0-9]','','g')),'');
 perform m3_integracao.exigir(placa is null or placa~'^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$','Informe uma placa válida');
 periodo:=(p->>'periodo')::date;perform m3_integracao.exigir(periodo=date_trunc('month',periodo)::date,'Competência mensal inválida');
 perform m3_integracao.exigir(jsonb_typeof(p->'inicial')='number' and (p->>'inicial')::numeric>=0 and (p->>'inicial')::numeric<=10000000,'KM inicial inválido');
 perform m3_integracao.exigir(p->'final'='null'::jsonb or (jsonb_typeof(p->'final')='number' and (p->>'final')::numeric>=(p->>'inicial')::numeric and (p->>'final')::numeric<=10000000),'KM final deve ser maior ou igual ao inicial');
 select * into leitura from m3_integracao.frota_km where ativo_id=a.id and frota_km.periodo=frota_api.periodo for update;
 perform m3_integracao.exigir(coalesce(leitura.versao,0)=coalesce((p->>'versao')::integer,0),'Leitura alterada por outro usuário. Atualize antes de salvar');
 insert into m3_integracao.frota_auditoria(usuario_id,acao,referencia,antes,depois) values(auth.uid(),p_acao,a.id::text,to_jsonb(leitura),p);
 -- Placa é alterada exclusivamente no cadastro/edição; leituras mensais preservam o vínculo.
 insert into m3_integracao.frota_km(ativo_id,periodo,inicial,final,atualizado_por) values(a.id,periodo,(p->>'inicial')::numeric,(p->>'final')::numeric,auth.uid()) on conflict on constraint frota_km_pkey do update set inicial=excluded.inicial,final=excluded.final,versao=frota_km.versao+1,atualizado_por=auth.uid(),atualizado_em=now();
 resp:=jsonb_build_object('status','salvo');
 elsif p_acao='mapear' then
 perform m3_integracao.exigir(jsonb_typeof(p->'cartoes')='array' and jsonb_array_length(p->'cartoes') between 1 and 2000,'Selecione de 1 a 2.000 cartões');
 for it in select value from jsonb_array_elements(p->'cartoes') order by value->>'referencia' loop
 ref:=upper(regexp_replace(it->>'referencia','[^A-Za-z0-9]','','g'));proj:=it->>'projeto_id';asset:=nullif(it->>'ativo_id','')::uuid;
 perform m3_integracao.exigir(length(ref) between 1 and 40 and not ref=any(refs),'Identificador inválido ou repetido');refs:=array_append(refs,ref);
 perform m3_integracao.exigir(m3_integracao.projeto(proj),'Projeto sem acesso');
 perform m3_integracao.exigir(length(coalesce(it->>'numero_cartao',''))<=40,'Número do cartão muito longo');
 perform m3_integracao.exigir(it->>'tipo' in ('veiculo','coringa','equipamento'),'Tipo de cartão inválido');
 if asset is not null then select * into a from public.m3_registros_integrados where id=asset for update;perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo' and a.status<>'excluido' and m3_integracao.projeto(a.projeto_id),'Veículo vinculado inválido ou sem acesso');end if;
 perform pg_advisory_xact_lock(hashtextextended('frota-cartao:'||ref,0));select * into c from m3_integracao.frota_cartoes where referencia=ref for update;
 if found then perform m3_integracao.exigir(m3_integracao.projeto(c.projeto_id) and c.versao=coalesce((it->>'versao')::integer,0),'Cartão já cadastrado ou alterado. Atualize os vínculos');end if;
 insert into m3_integracao.frota_auditoria(usuario_id,acao,referencia,antes,depois) values(auth.uid(),p_acao,ref,to_jsonb(c),it);
 insert into m3_integracao.frota_cartoes(referencia,numero_cartao,projeto_id,ativo_id,tipo,atualizado_por) values(ref,nullif(upper(regexp_replace(coalesce(it->>'numero_cartao',''),'[^A-Za-z0-9]','','g')),''),proj,asset,it->>'tipo',auth.uid()) on conflict(referencia) do update set numero_cartao=excluded.numero_cartao,projeto_id=excluded.projeto_id,ativo_id=excluded.ativo_id,tipo=excluded.tipo,versao=frota_cartoes.versao+1,atualizado_por=auth.uid(),atualizado_em=now();
 end loop;resp:=jsonb_build_object('status','mapeado','cartoes',cardinality(refs));
 elsif p_acao in ('preview','importar') then
 perform m3_integracao.exigir(jsonb_typeof(p->'linhas')='array' and jsonb_array_length(p->'linhas') between 1 and 500,'Envie de 1 a 500 linhas por lote');
 perform m3_integracao.exigir((p->>'hash')~'^[a-f0-9]{64}$' and length(p->>'arquivo') between 1 and 200,'Arquivo e hash obrigatórios');
 for it in select value from jsonb_array_elements(p->'linhas') order by value->>'referencia',value->>'combustivel',value->>'inicio' loop
 ref:=upper(regexp_replace(it->>'referencia','[^A-Za-z0-9]','','g'));perform pg_advisory_xact_lock(hashtextextended('frota-cartao:'||ref,0));
 select * into c from m3_integracao.frota_cartoes where referencia=ref;
 perform m3_integracao.exigir(found and m3_integracao.projeto(c.projeto_id),'Vincule todos os cartões a projetos autorizados antes da importação');
 inicio:=(it->>'inicio')::date;fim:=(it->>'fim')::date;fuel:=it->>'combustivel';
 perform m3_integracao.exigir(inicio<=fim and date_trunc('month',inicio)=date_trunc('month',fim),'Período mensal inválido');
 perform m3_integracao.exigir(length(fuel) between 1 and 80 and jsonb_typeof(it->'litros')='number' and (it->>'litros')::numeric between 0 and 100000000 and round((it->>'litros')::numeric,3)=(it->>'litros')::numeric,'Combustível ou litros inválidos');
 litros:=(it->>'litros')::numeric;valor:=m3_integracao.centavos(it->'valor_centavos');
 select * into oldrow from m3_integracao.frota_consumos where cartao_id=c.id and frota_consumos.inicio=frota_api.inicio and frota_consumos.fim=frota_api.fim and combustivel=fuel;
 if found then
 if oldrow.litros=litros and oldrow.valor_centavos=valor and oldrow.projeto_id=c.projeto_id and oldrow.limite_centavos is not distinct from (it->>'limite_centavos')::bigint and oldrow.saldo_centavos is not distinct from (it->>'saldo_centavos')::bigint and oldrow.km_reportado is not distinct from (it->>'km_reportado')::numeric then duplicadas:=duplicadas+1;else erros:=erros||jsonb_build_array(jsonb_build_object('referencia',ref,'erro','Valores divergentes de registro existente. Importação bloqueada; preserve e concilie o período'));end if;
 elsif exists(select 1 from m3_integracao.frota_consumos s where s.cartao_id=c.id and s.combustivel=fuel and s.inicio<=frota_api.fim and s.fim>=frota_api.inicio) then
 erros:=erros||jsonb_build_array(jsonb_build_object('referencia',ref,'erro','Período sobreposto a relatório já importado'));
 else
 novas:=novas+1;total_litros:=total_litros+litros;total_valor:=total_valor+valor;
 if p_acao='importar' then
 insert into m3_integracao.frota_consumos(cartao_id,projeto_id,ativo_id,inicio,fim,combustivel,litros,valor_centavos,limite_centavos,saldo_centavos,km_reportado,ultima_leitura,origem,criado_por)
 values(c.id,c.projeto_id,c.ativo_id,inicio,fim,fuel,litros,valor,(it->>'limite_centavos')::bigint,(it->>'saldo_centavos')::bigint,(it->>'km_reportado')::numeric,(it->>'ultima_leitura')::numeric,jsonb_build_object('arquivo',p->>'arquivo','hash',p->>'hash','origens',it->'origens','linhas_origem',it->'linhas_origem','alertas',it->'alertas','modelo',it->>'modelo'),auth.uid()) returning id into v;
 if valor>0 then
 perform set_config('m3.acao','combustivel_importado',true);perform set_config('m3.evidencia','Relatório de consumo '||(p->>'arquivo')||' SHA256 '||(p->>'hash'),true);
 op:=m3_integracao.criar('operacao',c.projeto_id,'realizada',jsonb_build_object('titulo','Combustível — '||ref||' — '||fuel,'periodo',date_trunc('month',inicio)::date,'natureza','operacional','comprometido',valor,'realizado',valor,'pago',0,'pagador_id',c.projeto_id,'pendente_atribuicao',false,'origem_frota_consumo_id',v,'pagamento_documentado',false),null,'FROTA:CONSUMO:'||v::text);
 update m3_integracao.frota_consumos set operacao_id=op where id=v;
 end if;
 end if;
 end if;
 end loop;
 if p_acao='importar' then perform m3_integracao.exigir(jsonb_array_length(erros)=0,'Há divergências ou períodos sobrepostos. Nenhuma linha deste lote foi gravada');end if;
 resp:=jsonb_build_object('novas',novas,'duplicadas',duplicadas,'erros',erros,'litros',total_litros,'valor_centavos',total_valor);
 else raise exception 'Ação de Frotas inválida';end if;
 if p_acao<>'preview' then insert into m3_integracao.frota_operacoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,p_acao,p,resp);end if;return resp;
end;$function$
;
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
  if p->>'tipo_bem'='veiculo' then
   s:=nullif(upper(regexp_replace(coalesce(p->>'placa',''),'[^A-Za-z0-9]','','g')),'');
   perform m3_integracao.exigir(s is null or s~'^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$','Informe uma placa válida');
   insert into m3_integracao.frota_veiculos(ativo_id,placa,atualizado_por) values(v,s,auth.uid());
   if p ? 'condutor' then perform m3_integracao.frota_condutor_salvar(v,p->'condutor');end if;
  end if;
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
CREATE OR REPLACE FUNCTION m3_integracao.frota_ler(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_periodo date:=coalesce((p->>'periodo')::date,date_trunc('month',current_date)::date);projeto text:=nullif(p->>'projeto_id','');resp jsonb;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if projeto is not null then perform m3_integracao.exigir(m3_integracao.projeto(projeto),'Projeto sem acesso');end if;
 select jsonb_build_object(
 'cartoes',(select coalesce(jsonb_agg(to_jsonb(c) order by c.referencia),'[]') from m3_integracao.frota_cartoes c where m3_integracao.projeto(c.projeto_id) and (projeto is null or c.projeto_id=projeto)),
 'veiculos',(select coalesce(jsonb_agg(jsonb_build_object('ativo',to_jsonb(a),'placa',v.placa,'km',to_jsonb(k),'condutor',case when m3_integracao.setor(array['frotas']) then (select to_jsonb(d)-'ativo_id'-'atualizado_por'-'atualizado_em' from m3_integracao.frota_condutores d where d.ativo_id=a.id) else null end) order by a.codigo_frota),'[]') from public.m3_registros_integrados a left join m3_integracao.frota_veiculos v on v.ativo_id=a.id left join m3_integracao.frota_km k on k.ativo_id=a.id and k.periodo=v_periodo where a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo' and m3_integracao.projeto(a.projeto_id) and (projeto is null or a.projeto_id=projeto)),
 'meses',(select coalesce(jsonb_agg(to_jsonb(x) order by x.mes),'[]') from (select date_trunc('month',inicio)::date as mes,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo-interval '11 months' and inicio<v_periodo+interval '1 month' group by 1) x),
 'veiculos_meses',(select coalesce(jsonb_agg(to_jsonb(x) order by x.mes),'[]') from (select ativo_id,date_trunc('month',inicio)::date as mes,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where ativo_id is not null and m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo-interval '11 months' and inicio<v_periodo+interval '1 month' group by 1,2) x),
 'resumo',(select jsonb_build_object('litros',coalesce(sum(litros),0),'gasto_centavos',coalesce(sum(valor_centavos),0),'linhas',count(*),'km_incoerentes',count(*) filter(where km_reportado<0 or km_reportado>100000)) from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo and inicio<v_periodo+interval '1 month'),
 'saldos',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select distinct on(c.id) c.id,c.referencia,s.projeto_id,s.limite_centavos,s.saldo_centavos from m3_integracao.frota_cartoes c join m3_integracao.frota_consumos s on s.cartao_id=c.id where m3_integracao.projeto(s.projeto_id) and (projeto is null or s.projeto_id=projeto) and s.inicio>=v_periodo and s.inicio<v_periodo+interval '1 month' order by c.id,s.fim desc,s.criado_em desc) x),
 'projetos_mes',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select projeto_id,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo and inicio<v_periodo+interval '1 month' group by 1) x)
 ) into resp;return resp;
end;$function$
;
