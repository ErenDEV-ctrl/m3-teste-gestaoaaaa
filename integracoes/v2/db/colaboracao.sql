-- Additive release: invoice reference, request items, private images and chat.
alter table public.gdc_lancamentos add column numero_nota_fiscal text check(length(numero_nota_fiscal)<=60);
alter table public.inv_movimentacoes add column numero_nota_fiscal text check(length(numero_nota_fiscal)<=60);
create unique index m3_compra_requisicao_unica on public.m3_solicitacoes_compra(requisicao_origem_id) where requisicao_origem_id is not null;
create function m3_integracao.solicitacao_acesso(p_id text) returns boolean language sql stable security definer set search_path='' as $$
 select m3_integracao.ativo() and exists(select 1 from public.m3_requisicoes_estoque r join public.perfis p on p.id=auth.uid()
 where r.id=p_id and m3_integracao.projeto(r.projeto_id) and (p.papel='admin' or p.setor in ('estoque','compras','financeiro','diretoria') or r.solicitante_id=p.id));
$$;
create function m3_integracao.solicitacao_escrever(p_id text) returns boolean language sql stable security definer set search_path='' as $$
 select m3_integracao.solicitacao_acesso(p_id) and exists(select 1 from public.perfis p where p.id=auth.uid() and p.papel<>'consulta' and (p.papel='admin' or p.setor in ('operacional','compras','estoque','financeiro')));
$$;
revoke all on function m3_integracao.solicitacao_acesso(text),m3_integracao.solicitacao_escrever(text) from public,anon;
grant execute on function m3_integracao.solicitacao_acesso(text),m3_integracao.solicitacao_escrever(text) to authenticated;
create policy m3_req_projeto on public.m3_requisicoes_estoque as restrictive for all to authenticated using(m3_integracao.projeto(projeto_id)) with check(m3_integracao.projeto(projeto_id));
create policy m3_req_financeiro_ler on public.m3_requisicoes_estoque for select to authenticated using(m3_integracao.solicitacao_acesso(id));
create table public.m3_solicitacao_mensagens (
 id uuid primary key,solicitacao_id text not null references public.m3_requisicoes_estoque(id),
 autor_id uuid not null references public.perfis(id),autor_nome text not null,setor text not null,
 texto text not null check(length(trim(texto)) between 1 and 2000),criado_em timestamptz not null default now()
);
create index m3_chat_solicitacao_data on public.m3_solicitacao_mensagens(solicitacao_id,criado_em,id);
create index m3_chat_autor on public.m3_solicitacao_mensagens(autor_id);
create table public.m3_solicitacao_referencias (
 id uuid primary key,solicitacao_id text not null references public.m3_requisicoes_estoque(id),item_id text not null,
 storage_path text not null unique,nome text not null,autor_id uuid not null references public.perfis(id),criado_em timestamptz not null default now()
);
create index m3_referencia_req on public.m3_solicitacao_referencias(solicitacao_id);
create index m3_referencia_autor on public.m3_solicitacao_referencias(autor_id);
alter table public.m3_solicitacao_mensagens enable row level security;
alter table public.m3_solicitacao_referencias enable row level security;
revoke all on public.m3_solicitacao_mensagens,public.m3_solicitacao_referencias from public,anon,authenticated;
grant select on public.m3_solicitacao_mensagens,public.m3_solicitacao_referencias to authenticated;
create policy m3_chat_ler on public.m3_solicitacao_mensagens for select to authenticated using(m3_integracao.solicitacao_acesso(solicitacao_id));
create policy m3_referencia_ler on public.m3_solicitacao_referencias for select to authenticated using(m3_integracao.solicitacao_acesso(solicitacao_id));
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('m3-solicitacoes','m3-solicitacoes',false,5242880,array['image/png','image/jpeg','image/webp']);
create policy m3_referencia_upload on storage.objects for insert to authenticated with check(bucket_id='m3-solicitacoes' and split_part(name,'/',1)='referencias' and split_part(name,'/',3)=auth.uid()::text and m3_integracao.solicitacao_escrever(split_part(name,'/',2)));
create policy m3_referencia_storage_ler on storage.objects for select to authenticated using(bucket_id='m3-solicitacoes' and m3_integracao.solicitacao_acesso(split_part(name,'/',2)));
-- Only unattached uploads may be cleaned up by their author; attached evidence is immutable.
create policy m3_referencia_storage_limpar on storage.objects for delete to authenticated using(bucket_id='m3-solicitacoes' and split_part(name,'/',3)=auth.uid()::text and m3_integracao.solicitacao_escrever(split_part(name,'/',2)) and not exists(select 1 from public.m3_solicitacao_referencias r where r.storage_path=name));
create function m3_integracao.colaborar(p_id text,p_acao text,p_chave uuid,p_dados jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.perfis; m public.m3_solicitacao_mensagens; r public.m3_solicitacao_referencias; path text; txt text;
begin
 perform m3_integracao.exigir(m3_integracao.solicitacao_acesso(p_id),'Sem acesso a esta solicitação');
 if p_acao='listar' then return jsonb_build_object('mensagens',coalesce((select jsonb_agg(to_jsonb(x) order by x.criado_em,x.id) from (select * from public.m3_solicitacao_mensagens where solicitacao_id=p_id order by criado_em desc,id desc limit 200) x),'[]'::jsonb),'referencias',coalesce((select jsonb_agg(to_jsonb(x)) from public.m3_solicitacao_referencias x where solicitacao_id=p_id),'[]'::jsonb)); end if;
 perform m3_integracao.exigir(m3_integracao.solicitacao_escrever(p_id),'Seu perfil não permite enviar mensagens ou imagens');
 select * into p from public.perfis where id=auth.uid();
 perform pg_advisory_xact_lock(hashtextextended(p_chave::text,0));
 if p_acao='mensagem' then
 txt:=trim(p_dados->>'texto');perform m3_integracao.exigir(length(txt) between 1 and 2000,'Mensagem de 1 a 2.000 caracteres');
 select * into m from public.m3_solicitacao_mensagens where id=p_chave;
 if found then perform m3_integracao.exigir(m.autor_id=p.id and m.solicitacao_id=p_id and m.texto=txt,'Chave já usada em outra mensagem');return to_jsonb(m);end if;
 insert into public.m3_solicitacao_mensagens(id,solicitacao_id,autor_id,autor_nome,setor,texto) values(p_chave,p_id,p.id,coalesce(p.nome,'Usuário'),p.setor,txt) returning * into m;return to_jsonb(m);
 elsif p_acao='referencia' then
 path:=p_dados->>'path';
 perform m3_integracao.exigir(split_part(path,'/',1)='referencias' and split_part(path,'/',2)=p_id and split_part(path,'/',3)=p.id::text,'Caminho de imagem inválido');
 perform m3_integracao.exigir(exists(select 1 from storage.objects o where o.bucket_id='m3-solicitacoes' and o.name=path and o.metadata->>'mimetype'=any(array['image/png','image/jpeg','image/webp']) and (o.metadata->>'size')::bigint<=5242880),'Imagem não encontrada ou inválida');
 perform m3_integracao.exigir(exists(select 1 from public.m3_requisicoes_estoque q,jsonb_array_elements(q.payload->'itens') i where q.id=p_id and i->>'id'=p_dados->>'item_id'),'Item não pertence à solicitação');
 select * into r from public.m3_solicitacao_referencias where id=p_chave;
 if found then perform m3_integracao.exigir(r.autor_id=p.id and r.solicitacao_id=p_id and r.storage_path=path and r.item_id=p_dados->>'item_id','Chave já usada em outra imagem');return to_jsonb(r);end if;
 insert into public.m3_solicitacao_referencias(id,solicitacao_id,item_id,storage_path,nome,autor_id) values(p_chave,p_id,p_dados->>'item_id',path,left(p_dados->>'nome',200),p.id) returning * into r;return to_jsonb(r);
 else raise exception 'Ação inválida';end if;
end;$$;
revoke all on function m3_integracao.colaborar(text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function m3_integracao.colaborar(text,text,uuid,jsonb) to authenticated;
create function public.m3_solicitacao_colaborar(p_id text,p_acao text,p_chave uuid,p_dados jsonb) returns jsonb language sql security invoker set search_path='' as $$select m3_integracao.colaborar(p_id,p_acao,p_chave,p_dados);$$;
revoke all on function public.m3_solicitacao_colaborar(text,text,uuid,jsonb) from public,anon;
grant execute on function public.m3_solicitacao_colaborar(text,text,uuid,jsonb) to authenticated;
create function m3_integracao.validar_solicitacao() returns trigger language plpgsql security definer set search_path='' as $$
declare i jsonb;
begin
 if tg_op='UPDATE' then
 perform m3_integracao.exigir(new.projeto_id=old.projeto_id and new.solicitante_id is not distinct from old.solicitante_id and new.payload->'itens'=old.payload->'itens' and new.payload->>'justificativa' is not distinct from old.payload->>'justificativa','A solicitação original é imutável; altere apenas o atendimento');return new;end if;
 perform m3_integracao.exigir(m3_integracao.ativo() and exists(select 1 from public.perfis p where p.id=auth.uid() and p.papel<>'consulta' and (p.papel='admin' or (p.setor='operacional' and new.solicitante_id=p.id))) and new.status='pendente','Seu perfil não permite criar esta solicitação');
 perform m3_integracao.exigir(length(trim(new.payload->>'justificativa')) between 10 and 2000,'Justificativa de 10 a 2.000 caracteres');
 perform m3_integracao.exigir(jsonb_typeof(new.payload->'itens')='array' and jsonb_array_length(new.payload->'itens') between 1 and 100,'Informe de 1 a 100 itens');
 for i in select value from jsonb_array_elements(new.payload->'itens') loop
 perform m3_integracao.exigir(length(trim(i->>'nome')) between 1 and 200 and jsonb_typeof(i->'qtdSolicitada')='number' and (i->>'qtdSolicitada')::numeric>0 and (i->>'qtdSolicitada')::numeric<=1000000,'Nome e quantidade do item inválidos');
 if i->>'foraContrato'='true' then perform m3_integracao.exigir(i->>'id' like 'EXTRA-%','Identificador de item avulso inválido');
 else perform m3_integracao.exigir(exists(select 1 from public.gdc_itens_centro c where c.centro_id=new.projeto_id and c.item_id=i->>'id'),'Item não pertence ao contrato');end if;
 end loop;
 perform m3_integracao.exigir((select count(*) from jsonb_array_elements(new.payload->'itens'))=(select count(distinct value->>'id') from jsonb_array_elements(new.payload->'itens')),'Itens duplicados na solicitação');
 return new;
end;$$;
revoke all on function m3_integracao.validar_solicitacao() from public,anon,authenticated;
create trigger m3_validar_solicitacao before insert or update on public.m3_requisicoes_estoque for each row execute function m3_integracao.validar_solicitacao();
