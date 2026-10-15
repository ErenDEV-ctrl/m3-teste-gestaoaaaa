create schema if not exists m3_backup_uniforme_auto_20261015;
revoke all on schema m3_backup_uniforme_auto_20261015 from public,anon,authenticated;
create table if not exists m3_backup_uniforme_auto_20261015.funcoes(nome text primary key,definition text not null,criado_em timestamptz not null default now());
alter table m3_backup_uniforme_auto_20261015.funcoes enable row level security;
revoke all on m3_backup_uniforme_auto_20261015.funcoes from public,anon,authenticated;
insert into m3_backup_uniforme_auto_20261015.funcoes(nome,definition)
select 'comando',pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure) on conflict do nothing;

create or replace function m3_integracao.uniformes_catalogar(p_chave uuid,p jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $function$
declare proj text:=p->>'projeto_id'; linha jsonb;nome text;und text;item public.inv_itens;itens jsonb:='[]';novos integer:=0;anterior m3_integracao.requisicoes;resp jsonb;chave text;vistos text[]:='{}';
begin
 perform m3_integracao.autorizar(array['operacional','estoque'],proj);
 perform m3_integracao.exigir(exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Perfil de consulta não cadastra uniformes');
 perform m3_integracao.exigir(p_chave is not null and jsonb_typeof(p)='object' and pg_column_size(p)<100000 and jsonb_typeof(p->'itens')='array' and jsonb_array_length(p->'itens') between 1 and 100,'Selecione de 1 a 100 peças de uniforme');
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||p_chave::text,0));
 select * into anterior from m3_integracao.requisicoes rq where rq.usuario_id=auth.uid() and rq.chave=p_chave;
 if found then
  perform m3_integracao.exigir(anterior.acao='uniforme_catalogar' and anterior.parametros=p,'Chave reutilizada com dados diferentes');
  return anterior.resultado;
 end if;
 -- Short transaction: serialize catalogue inserts and recheck existing rows.
 -- No stock balance or movement is changed by this operation.
 lock table public.inv_itens in share row exclusive mode;
 perform set_config('m3.acao','uniforme_catalogar',true);
 perform set_config('m3.evidencia','Cadastro confirmado na importação de uniformes, sem movimentação de estoque',true);
 for linha in select value from jsonb_array_elements(p->'itens') loop
  nome:=trim(regexp_replace(coalesce(linha->>'nome',''),'[[:space:]]+',' ','g'));
  und:=upper(trim(coalesce(linha->>'unidade','UN')));chave:=lower(nome)||'|'||und;
  perform m3_integracao.exigir(length(nome) between 3 and 240 and nome ~* '^(camisa|camiseta|calça|calca|bota|botina|sapato|calçado|calcado|jaleco|avental|bermuda|meia|kit[[:space:]]+blusa)' and und in ('UN','PAR'),'Peça de uniforme ou unidade inválida');
  perform m3_integracao.exigir(not chave=any(vistos),'Não repita a mesma peça e unidade');vistos:=array_append(vistos,chave);
  perform m3_integracao.exigir((select count(*) from public.inv_itens where lower(trim(regexp_replace(produto,'[[:space:]]+',' ','g')))=lower(nome) and upper(trim(unidade))=und)<=1,'Cadastro ambíguo no inventário; peça revisão ao Estoque');
  select * into item from public.inv_itens where lower(trim(regexp_replace(produto,'[[:space:]]+',' ','g')))=lower(nome) and upper(trim(unidade))=und;
  if not found then
   insert into public.inv_itens(id,produto,categoria,unidade,minimo,inicial,entradas_base,saidas_base,atual_base,origem,created_by,updated_by)
   values('INV-UNI-'||md5(chave),nome,'Uniformes',und,0,0,0,0,0,jsonb_build_object('tipo','uniforme_importacao','projeto_id',proj,'descricao_planilha',left(coalesce(linha->>'descricao_origem',''),500),'tamanho',left(coalesce(linha->>'tamanho',''),40),'usuario_id',auth.uid()),auth.uid(),auth.uid()) returning * into item;
   novos:=novos+1;
  end if;
  itens:=itens||jsonb_build_array(jsonb_build_object('id',item.id,'nome',item.produto,'unidade',item.unidade));
 end loop;
 resp:=jsonb_build_object('itens',itens,'novos',novos);
 insert into public.m3_eventos_integrados(projeto_id,usuario_id,acao,depois,evidencia)
 values(proj,auth.uid(),'uniforme_catalogar',jsonb_build_object('novos',novos,'itens',itens),'Cadastro confirmado na importação de uniformes, saldo inicial zero');
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),p_chave,'uniforme_catalogar',p,resp);
 return resp;
end;$function$;
revoke all on function m3_integracao.uniformes_catalogar(uuid,jsonb) from public,anon,authenticated;

do $patch$
declare src text;
begin
 src:=pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure);
 if position('uniforme_catalogar' in src)=0 then
  if position('if p_acao=''uniforme_listar''' in src)=0 then raise exception 'Rota base diferente da revisada';end if;
  src:=replace(src,'if p_acao=''uniforme_listar''','if p_acao=''uniforme_catalogar'' then return m3_integracao.uniformes_catalogar(p_chave,p);end if;'||chr(10)||' if p_acao=''uniforme_listar''');
  execute src;
 end if;
end;$patch$;