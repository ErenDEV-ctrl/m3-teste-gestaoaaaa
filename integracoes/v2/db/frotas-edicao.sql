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
 insert into m3_integracao.frota_veiculos(ativo_id,placa,atualizado_por) values(a.id,placa,auth.uid()) on conflict(ativo_id) do update set placa=excluded.placa,atualizado_por=auth.uid(),atualizado_em=now();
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
