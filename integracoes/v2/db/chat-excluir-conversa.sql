-- Conversas ocultas somente na caixa do participante; nenhuma mensagem é apagada.
CREATE TABLE IF NOT EXISTS m3_integracao.chat_ocultacoes (
 usuario_id uuid NOT NULL REFERENCES public.perfis(id) ON DELETE CASCADE,
 parceiro_id uuid NOT NULL REFERENCES public.perfis(id) ON DELETE CASCADE,
 ocultado_ate bigint NOT NULL DEFAULT 0 CHECK (ocultado_ate >= 0),
 ocultado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(usuario_id, parceiro_id),
 CONSTRAINT chat_ocultacoes_usuarios_diferentes CHECK (usuario_id <> parceiro_id)
);
ALTER TABLE m3_integracao.chat_ocultacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE m3_integracao.chat_ocultacoes FROM PUBLIC, anon, authenticated;

-- Atualiza a RPC existente mantendo parâmetros, autorização e idempotência de envio.
CREATE OR REPLACE FUNCTION m3_integracao.chat_direto(p_acao text, p_destinatario uuid, p_chave uuid, p_texto text, p_antes bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid();m public.m3_chat_mensagens;resp jsonb;
begin
 if not m3_integracao.ativo() then raise exception 'Autenticação ativa necessária' using errcode='42501';end if;
 if p_acao='solicitacoes' then
 return coalesce((select jsonb_agg(jsonb_build_object('id',n.solicitacao_id,'numero',n.numero) order by n.numero) from m3_integracao.solicitacao_numeros n where m3_integracao.solicitacao_acesso(n.solicitacao_id)),'[]'::jsonb);
 end if;
 if p_acao='usuarios' then
 return jsonb_build_object('usuarios',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'nome',coalesce(nullif(p.nome,''),'Usuário'),'setor',p.setor,'ativo',p.ativo) order by p.nome) from public.perfis p where p.id<>u and (p.ativo or exists(select 1 from public.m3_chat_mensagens cm where (cm.remetente_id=u and cm.destinatario_id=p.id) or (cm.destinatario_id=u and cm.remetente_id=p.id)))),'[]'::jsonb),'conversas',coalesce((select jsonb_agg(to_jsonb(x) order by x.sequencia desc) from (select distinct on(parceiro) case when remetente_id=u then destinatario_id else remetente_id end as parceiro,sequencia,texto,criado_em from public.m3_chat_mensagens where (remetente_id=u or destinatario_id=u) and sequencia > coalesce((select o.ocultado_ate from m3_integracao.chat_ocultacoes o where o.usuario_id=u and o.parceiro_id=(case when remetente_id=u then destinatario_id else remetente_id end)),0) order by parceiro,sequencia desc) x),'[]'::jsonb));
 end if;
 if p_destinatario is null or p_destinatario=u then raise exception 'Selecione outro usuário';end if;
 if not exists(select 1 from public.perfis where id=p_destinatario and (ativo or p_acao in ('listar','excluir'))) then raise exception 'Usuário destinatário indisponível';end if;
 if p_acao='listar' then
 select coalesce(jsonb_agg(to_jsonb(x) order by x.sequencia),'[]'::jsonb) into resp from (select * from public.m3_chat_mensagens where ((remetente_id=u and destinatario_id=p_destinatario) or (destinatario_id=u and remetente_id=p_destinatario)) and sequencia>coalesce((select o.ocultado_ate from m3_integracao.chat_ocultacoes o where o.usuario_id=u and o.parceiro_id=p_destinatario),0) and (p_antes is null or sequencia<p_antes) order by sequencia desc limit 200) x;return resp;
 elsif p_acao='excluir' then
 -- Only the authenticated participant may hide their own view.
 INSERT INTO m3_integracao.chat_ocultacoes(usuario_id,parceiro_id,ocultado_ate,ocultado_em)
 SELECT u,p_destinatario,coalesce(max(sequencia),0),now()
 FROM public.m3_chat_mensagens
 WHERE (remetente_id=u AND destinatario_id=p_destinatario) OR (destinatario_id=u AND remetente_id=p_destinatario)
 ON CONFLICT (usuario_id,parceiro_id) DO UPDATE
 SET ocultado_ate=greatest(m3_integracao.chat_ocultacoes.ocultado_ate,excluded.ocultado_ate),ocultado_em=now();
 RETURN jsonb_build_object('ocultada',true);
 elsif p_acao='enviar' then
 -- Every active user may send private chat messages; business write permissions remain separate.
 perform m3_integracao.exigir(p_chave is not null and length(trim(p_texto)) between 1 and 2000,'Mensagem de 1 a 2.000 caracteres');
 perform pg_advisory_xact_lock(hashtextextended(p_chave::text,0));select * into m from public.m3_chat_mensagens where chave=p_chave;
 if found then perform m3_integracao.exigir(m.remetente_id=u and m.destinatario_id=p_destinatario and m.texto=trim(p_texto),'Chave já usada para outra mensagem');return to_jsonb(m);end if;
 insert into public.m3_chat_mensagens(chave,remetente_id,destinatario_id,texto) values(p_chave,u,p_destinatario,trim(p_texto)) returning * into m;return to_jsonb(m);
 else raise exception 'Ação de conversa inválida';end if;
end;$function$
;
