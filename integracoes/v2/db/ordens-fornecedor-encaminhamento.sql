-- Preserve the current function body and ACL; insert only the new OC dispatch before legacy conference dispatch.
do $patch$
declare original text:=pg_get_functiondef('m3_integracao.comando(uuid,text,jsonb)'::regprocedure);
begin
 if position('m3_integracao.oc_comando(p_chave,p_acao,p)' in original)>0 then raise exception 'Rota OC já instalada';end if;
 if position($anchor$ if p_acao in ('conferencia_listar','conferencia_salvar','conferencia_processar') then return m3_integracao.conferencia_comando(p_chave,p_acao,p);end if;$anchor$ in original)=0 then raise exception 'Roteador divergente; atualização abortada';end if;
 execute replace(original,$anchor$ if p_acao in ('conferencia_listar','conferencia_salvar','conferencia_processar') then return m3_integracao.conferencia_comando(p_chave,p_acao,p);end if;$anchor$,$new$ if p_acao in ('oc_listar','oc_previa','oc_emitir','oc_aprovar','oc_recusar','oc_reenviar','oc_receber','oc_pagar','oc_finalizar','oc_documento') then return m3_integracao.oc_comando(p_chave,p_acao,p);end if;
 if p_acao in ('conferencia_listar','conferencia_salvar','conferencia_processar') then return m3_integracao.conferencia_comando(p_chave,p_acao,p);end if;$new$);
end;$patch$;