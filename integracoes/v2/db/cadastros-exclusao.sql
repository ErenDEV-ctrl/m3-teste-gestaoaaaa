-- Recoverable removal; no stock, contract or financial movements are deleted.
create function m3_integracao.cadastro_estado(k uuid,acao text,p jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.m3_registros_integrados;r public.m3_requisicoes_estoque;anterior m3_integracao.requisicoes;antes jsonb;resp jsonb;restaurar boolean:=acao='cadastro_restaurar';s text;
begin
 perform m3_integracao.exigir(m3_integracao.ativo() and k is not null and acao in ('cadastro_excluir','cadastro_restaurar') and jsonb_typeof(p)='object','Autenticação, chave e ação necessárias');
 perform m3_integracao.exigir(exists(select 1 from public.perfis where id=auth.uid() and papel<>'consulta'),'Perfil de consulta não pode excluir');
 if p->>'tipo'='solicitacao' then
  select * into r from public.m3_requisicoes_estoque where id=p->>'id' for update;perform m3_integracao.exigir(found and m3_integracao.solicitacao_acesso(r.id),'Solicitação sem acesso');
  perform m3_integracao.exigir(private.usuario_admin() or (m3_integracao.setor(array['operacional']) and r.solicitante_id=auth.uid() and private.usuario_tem_permissao('solicitacao','excluir')),'Seu acesso não permite excluir esta solicitação');
  perform m3_integracao.exigir(not exists(select 1 from public.m3_solicitacoes_compra where payload->>'requisicaoOrigemId'=r.id),'Solicitação vinculada a Compras; preserve o fluxo e os históricos');
  antes:=to_jsonb(r);
 elsif p->>'tipo'='patrimonio' then
  select * into a from public.m3_registros_integrados where id=(p->>'id')::uuid for update;perform m3_integracao.exigir(found and a.tipo='ativo' and a.dados->>'tipo_bem'<>'veiculo','Bem patrimonial não encontrado');
  perform m3_integracao.autorizar(array['patrimonio'],a.projeto_id);
  perform m3_integracao.exigir(private.usuario_admin() or private.usuario_tem_permissao('patrimonio','excluir'),'Seu acesso não permite excluir este patrimônio');
  antes:=to_jsonb(a);
 else raise exception 'Tipo de cadastro inválido';end if;
 perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||':'||k::text,0));
 select * into anterior from m3_integracao.requisicoes where usuario_id=auth.uid() and chave=k;
 if found then perform m3_integracao.exigir(anterior.acao=acao and anterior.parametros=p,'Chave reutilizada com outros dados');return anterior.resultado;end if;
 perform set_config('m3.cadastro_estado','on',true);perform set_config('m3.acao',acao,true);perform set_config('m3.evidencia','Exclusão recuperável de cadastro; estoque e históricos preservados',true);
 if p->>'tipo'='solicitacao' then
  if restaurar then
   s:=r.payload->'_m3_exclusao'->>'status_anterior';perform m3_integracao.exigir(r.status='excluida' and s in ('pendente','atendido'),'Solicitação não está disponível para restauração');
   update public.m3_requisicoes_estoque set status=s,payload=(payload-'_m3_exclusao')||jsonb_build_object('status',s) where id=r.id;
  else
   perform m3_integracao.exigir(r.status in ('pendente','atendido'),'Solicitação não está disponível para exclusão');
   update public.m3_requisicoes_estoque set status='excluida',payload=payload||jsonb_build_object('status','excluida','_m3_exclusao',jsonb_build_object('status_anterior',r.status,'em',clock_timestamp(),'por',auth.uid())) where id=r.id;
  end if;
 else
  perform m3_integracao.exigir(a.atualizado_em=(p->>'versao')::timestamptz,'Bem alterado; atualize antes de continuar');
  if restaurar then
   s:=a.dados->>'situacao_antes_exclusao';perform m3_integracao.exigir(a.status='excluido' and s in ('proposto','disponivel','bloqueado','baixado'),'Bem não está disponível para restauração');
   perform m3_integracao.alterar(a.id,s,a.dados-'situacao_antes_exclusao'-'excluido_em'-'excluido_por');
  else
   perform m3_integracao.exigir(a.status in ('proposto','disponivel','bloqueado','baixado'),'Conclua o fluxo pendente antes de excluir');
   perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados x where x.dados->>'ativo_id'=a.id::text and ((x.tipo='emprestimo' and x.status in ('proposto','aceito','liberado')) or (x.tipo='manutencao' and x.status='aberta') or (x.tipo='baixa' and x.status='pendente'))),'Conclua empréstimos, manutenção ou baixa em andamento');
   perform m3_integracao.exigir(not exists(select 1 from public.m3_registros_integrados x where x.tipo='entrega' and x.status not in ('confirmada','cancelada') and x.dados->'ativos_ids' @> jsonb_build_array(a.id::text)),'Conclua a distribuição em andamento');
   perform m3_integracao.alterar(a.id,'excluido',a.dados||jsonb_build_object('situacao_antes_exclusao',a.status,'excluido_em',clock_timestamp(),'excluido_por',auth.uid()));
  end if;
 end if;
 perform set_config('m3.cadastro_estado','off',true);
 resp:=jsonb_build_object('id',p->>'id','tipo',p->>'tipo','restaurado',restaurar);
 insert into public.m3_eventos_integrados(usuario_id,registro_id,acao,antes,depois,evidencia) values(auth.uid(),case when p->>'tipo'='patrimonio' then a.id end,acao,antes,resp,'Exclusão recuperável; estoque e históricos preservados');
 insert into m3_integracao.requisicoes(usuario_id,chave,acao,parametros,resultado) values(auth.uid(),k,acao,p,resp);
 return resp;
end;$$;
revoke all on function m3_integracao.cadastro_estado(uuid,text,jsonb) from public,anon,authenticated;

create function m3_integracao.cadastro_excluido_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='m3_requisicoes_estoque' then
  if (old.status='excluida' or new.status='excluida' or new.payload->'_m3_exclusao' is distinct from old.payload->'_m3_exclusao') and current_setting('m3.cadastro_estado',true) is distinct from 'on' then raise check_violation using message='Use a exclusão ou restauração da solicitação';end if;
 elsif old.dados->>'tipo_bem'<>'veiculo' and (old.status='excluido' or new.status='excluido') and current_setting('m3.cadastro_estado',true) is distinct from 'on' then raise check_violation using message='Restaure o cadastro do patrimônio antes de alterar';end if;
 return new;
end;$$;
revoke all on function m3_integracao.cadastro_excluido_guard() from public,anon,authenticated;
create trigger m3_cadastro_req_guard before update on public.m3_requisicoes_estoque for each row execute function m3_integracao.cadastro_excluido_guard();
create trigger m3_cadastro_pat_guard before update on public.m3_registros_integrados for each row execute function m3_integracao.cadastro_excluido_guard();

create function m3_integracao.sc_origem_ativa_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare s text;begin
 if nullif(new.payload->>'requisicaoOrigemId','') is not null then
 select status into s from public.m3_requisicoes_estoque where id=new.payload->>'requisicaoOrigemId' for update;
 if s='excluida' then raise check_violation using message='Restaure a solicitação antes de encaminhar para Compras';end if;
 end if;return new;end;$$;
revoke all on function m3_integracao.sc_origem_ativa_guard() from public,anon,authenticated;
create trigger m3_sc_origem_ativa before insert or update on public.m3_solicitacoes_compra for each row execute function m3_integracao.sc_origem_ativa_guard();

do $patch$declare original text:=pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure);anchor text:=' if p_acao in (''oc_listar''';begin
 if position(anchor in original)=0 then raise exception 'Roteador divergente';end if;
 execute replace(original,anchor,E' if p_acao in (''cadastro_excluir'',''cadastro_restaurar'') then return m3_integracao.cadastro_estado(p_chave,p_acao,p);end if;\n'||anchor);
end;$patch$;
