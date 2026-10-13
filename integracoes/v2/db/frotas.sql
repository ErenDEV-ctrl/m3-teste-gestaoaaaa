-- Fleet reporting: source rows, project attribution, finance and monthly readings.
create table m3_integracao.frota_veiculos (
 ativo_id uuid primary key references public.m3_registros_integrados(id),placa text unique,
 atualizado_por uuid not null references public.perfis(id),atualizado_em timestamptz not null default now()
);
create table m3_integracao.frota_cartoes (
 id uuid primary key default gen_random_uuid(),referencia text not null unique check(length(referencia) between 1 and 40),
 numero_cartao text,projeto_id text not null references public.gdc_centros_custo(id),ativo_id uuid references public.m3_registros_integrados(id),
 tipo text not null check(tipo in ('veiculo','coringa','equipamento')),versao integer not null default 1,
 atualizado_por uuid not null references public.perfis(id),atualizado_em timestamptz not null default now()
);
create unique index frota_numero_cartao_unico on m3_integracao.frota_cartoes(numero_cartao) where numero_cartao is not null;
create index frota_cartao_projeto on m3_integracao.frota_cartoes(projeto_id);
create index frota_cartao_ativo on m3_integracao.frota_cartoes(ativo_id);
create table m3_integracao.frota_consumos (
 id uuid primary key default gen_random_uuid(),cartao_id uuid not null references m3_integracao.frota_cartoes(id),
 projeto_id text not null references public.gdc_centros_custo(id),ativo_id uuid references public.m3_registros_integrados(id),
 inicio date not null,fim date not null,combustivel text not null,
 litros numeric(18,3) not null check(litros>=0),valor_centavos bigint not null check(valor_centavos>=0),
 limite_centavos bigint,saldo_centavos bigint,km_reportado numeric,ultima_leitura numeric,
 origem jsonb not null,operacao_id uuid references public.m3_registros_integrados(id),
 criado_por uuid not null references public.perfis(id),criado_em timestamptz not null default now(),
 unique(cartao_id,inicio,fim,combustivel),check(inicio<=fim and date_trunc('month',inicio)=date_trunc('month',fim))
);
create index frota_consumo_projeto_mes on m3_integracao.frota_consumos(projeto_id,inicio);
create index frota_consumo_ativo_mes on m3_integracao.frota_consumos(ativo_id,inicio);
create index frota_consumo_operacao on m3_integracao.frota_consumos(operacao_id);
create table m3_integracao.frota_km (
 ativo_id uuid references public.m3_registros_integrados(id),periodo date,
 inicial numeric(18,3) not null check(inicial>=0),final numeric(18,3),versao integer not null default 1,
 atualizado_por uuid not null references public.perfis(id),atualizado_em timestamptz not null default now(),
 primary key(ativo_id,periodo),check(periodo=date_trunc('month',periodo)::date),check(final is null or final>=inicial)
);
create table m3_integracao.frota_operacoes (
 usuario_id uuid references public.perfis(id),chave uuid,acao text not null,parametros jsonb not null,resultado jsonb not null,
 criado_em timestamptz not null default now(),primary key(usuario_id,chave)
);
create table m3_integracao.frota_auditoria (
 id bigint generated always as identity primary key,usuario_id uuid not null references public.perfis(id),
 acao text not null,referencia text not null,antes jsonb,depois jsonb,criado_em timestamptz not null default now()
);
do $$declare t text;begin foreach t in array array['frota_veiculos','frota_cartoes','frota_consumos','frota_km','frota_operacoes','frota_auditoria'] loop
 execute format('alter table m3_integracao.%I enable row level security',t);execute format('revoke all on m3_integracao.%I from public,anon,authenticated',t);end loop;end;$$;
revoke all on sequence m3_integracao.frota_auditoria_id_seq from public,anon,authenticated;

create function m3_integracao.frota_ler(p jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_periodo date:=coalesce((p->>'periodo')::date,date_trunc('month',current_date)::date);projeto text:=nullif(p->>'projeto_id','');resp jsonb;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if projeto is not null then perform m3_integracao.exigir(m3_integracao.projeto(projeto),'Projeto sem acesso');end if;
 select jsonb_build_object(
 'cartoes',(select coalesce(jsonb_agg(to_jsonb(c) order by c.referencia),'[]') from m3_integracao.frota_cartoes c where m3_integracao.projeto(c.projeto_id) and (projeto is null or c.projeto_id=projeto)),
 'veiculos',(select coalesce(jsonb_agg(jsonb_build_object('ativo',to_jsonb(a),'placa',v.placa,'km',to_jsonb(k)) order by a.codigo_frota),'[]') from public.m3_registros_integrados a left join m3_integracao.frota_veiculos v on v.ativo_id=a.id left join m3_integracao.frota_km k on k.ativo_id=a.id and k.periodo=v_periodo where a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo' and m3_integracao.projeto(a.projeto_id) and (projeto is null or a.projeto_id=projeto)),
 'meses',(select coalesce(jsonb_agg(to_jsonb(x) order by x.mes),'[]') from (select date_trunc('month',inicio)::date as mes,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo-interval '11 months' and inicio<v_periodo+interval '1 month' group by 1) x),
 'veiculos_meses',(select coalesce(jsonb_agg(to_jsonb(x) order by x.mes),'[]') from (select ativo_id,date_trunc('month',inicio)::date as mes,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where ativo_id is not null and m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo-interval '11 months' and inicio<v_periodo+interval '1 month' group by 1,2) x),
 'resumo',(select jsonb_build_object('litros',coalesce(sum(litros),0),'gasto_centavos',coalesce(sum(valor_centavos),0),'linhas',count(*),'km_incoerentes',count(*) filter(where km_reportado<0 or km_reportado>100000)) from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo and inicio<v_periodo+interval '1 month'),
 'saldos',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select distinct on(c.id) c.id,c.referencia,s.projeto_id,s.limite_centavos,s.saldo_centavos from m3_integracao.frota_cartoes c join m3_integracao.frota_consumos s on s.cartao_id=c.id where m3_integracao.projeto(s.projeto_id) and (projeto is null or s.projeto_id=projeto) and s.inicio>=v_periodo and s.inicio<v_periodo+interval '1 month' order by c.id,s.fim desc,s.criado_em desc) x),
 'projetos_mes',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select projeto_id,sum(litros) as litros,sum(valor_centavos) as gasto_centavos from m3_integracao.frota_consumos where m3_integracao.projeto(projeto_id) and (projeto is null or projeto_id=projeto) and inicio>=v_periodo and inicio<v_periodo+interval '1 month' group by 1) x)
 ) into resp;return resp;
end;$$;

create function m3_integracao.frota_api(p_acao text,p_chave uuid,p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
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
 if p_acao='veiculo_salvar' then
 select * into a from public.m3_registros_integrados where id=(p->>'ativo_id')::uuid for update;
 perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo','Veículo não encontrado');
 perform m3_integracao.autorizar(array['operacional','frotas'],a.projeto_id);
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
 if p_acao='veiculo_salvar' then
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
 if asset is not null then select * into a from public.m3_registros_integrados where id=asset;perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'='veiculo' and m3_integracao.projeto(a.projeto_id),'Veículo vinculado inválido ou sem acesso');end if;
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
end;$$;
revoke all on function m3_integracao.frota_ler(jsonb),m3_integracao.frota_api(text,uuid,jsonb) from public,anon;
grant execute on function m3_integracao.frota_ler(jsonb),m3_integracao.frota_api(text,uuid,jsonb) to authenticated;
create function public.m3_frotas_operar(p_acao text,p_chave uuid default null,p_dados jsonb default '{}'::jsonb) returns jsonb language sql security invoker set search_path='' as $$ select m3_integracao.frota_api(p_acao,p_chave,p_dados);$$;
revoke all on function public.m3_frotas_operar(text,uuid,jsonb) from public,anon;
grant execute on function public.m3_frotas_operar(text,uuid,jsonb) to authenticated;
