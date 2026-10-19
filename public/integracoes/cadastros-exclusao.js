/* Recoverable removal of material requests and assets; stock history stays intact. */
(()=>{'use strict';if(window.M3ExcluirCadastros)return;
let onlyDeleted=false;
const esc=escapeHtmlCompra,canDelete=()=>currentIsAdmin||(currentRole==='operacional'&&podeAcaoSite('solicitacao','excluir'));
const label=r=>window.M3SolicitacoesCodigos?.label(r.id,r)||'Solicitação de material';
function confirmRemoval(tipo,r,refresh,restore=false){
 document.getElementById('m3-cadastro-remover')?.remove();
 const d=document.createElement('dialog');d.id='m3-cadastro-remover';d.className='evo-dialog';d.style.cssText='margin:auto;width:min(520px,calc(100vw - 24px));padding:24px;max-height:90vh;overflow:auto;background:var(--ui-surface,#101b2c);color:var(--ui-text,#e5edf7);border:1px solid var(--ui-line,#334155);border-radius:12px';
 const name=tipo==='solicitacao'?[label(r),...(r.itens||[]).slice(0,2).map(i=>i.nome)].join(' · '):[r.codigo,r.dados.descricao].filter(Boolean).join(' · ');
 d.innerHTML='<h2>'+(restore?'Restaurar cadastro':'Excluir cadastro')+'</h2><p style="margin:16px 0">'+esc(name)+'</p><p class="evo-sub">'+(restore?'O cadastro voltará à lista com a situação anterior.':'O cadastro será movido para Excluídos e poderá ser restaurado. Movimentações de estoque e históricos serão preservados. Vínculos em andamento podem impedir a exclusão.')+'</p><p role="status" data-message></p><footer style="display:flex;justify-content:flex-end;gap:8px;margin-top:20px"><button class="evo-button" data-cancel>Cancelar</button><button class="evo-button" data-confirm>'+(restore?'Restaurar':'Confirmar exclusão')+'</button></footer>';
 document.body.append(d);d.showModal();d.querySelector('[data-cancel]').onclick=()=>d.close();const key=crypto.randomUUID();
 d.querySelector('[data-confirm]').onclick=async e=>{const b=e.currentTarget;b.disabled=true;d.querySelector('[data-message]').textContent='Salvando…';try{await m3BridgeAtual().integracaoOperar(key,restore?'cadastro_restaurar':'cadastro_excluir',{tipo,id:r.id,versao:r.atualizado_em});d.close();await refresh();showToast(restore?'Cadastro restaurado.':'Cadastro movido para Excluídos.','success');}catch(error){d.querySelector('[data-message]').textContent=error.message||'Não foi possível concluir. Atualize a tela.';}finally{b.disabled=false;}};
}
excluirSolicitacaoMaterial=function(id){const r=appData.requisicoesEstoque.find(r=>r.id===id);if(!r||!canDelete()){showToast('Seu acesso não permite excluir esta solicitação.','warning');return;}confirmRemoval('solicitacao',r,()=>carregarFluxoNuvem({renderizar:true}),r.status==='excluida');};
renderSolicitacoesEnviadas=function(){
 const box=document.getElementById('solicitacoesEnviadasContainer');if(!box||!appData)return;
 const email=String(currentUserIdentity?.email||'').toLowerCase();
 const rows=(appData.requisicoesEstoque||[]).filter(r=>(currentIsAdmin||!r.solicitante?.email||!email||String(r.solicitante.email).toLowerCase()===email)&&((r.status==='excluida')===onlyDeleted)).slice().sort((a,b)=>new Date(b.data||0)-new Date(a.data||0));
 box.innerHTML='<div style="display:flex;justify-content:flex-end;margin-bottom:12px"><button class="evo-button" data-deleted-requests aria-pressed="'+onlyDeleted+'">'+(onlyDeleted?'Voltar às solicitações':'Excluídos')+'</button></div>'+rows.map(r=>{const project=appData.projetos.find(p=>String(p.id)===String(r.projetoId)),st=onlyDeleted?{label:'Excluída'}:statusSolicitacaoOperacional(r),linked=appData.solicitationesCompra.some(s=>s.requisicaoOrigemId===r.id);
 return '<article class="evo-card"><div style="display:flex;justify-content:space-between;gap:12px"><strong>'+esc(label(r))+'</strong><span class="evo-pill">'+esc(st.label)+'</span></div><p>'+esc(project?.nome||r.projetoId)+' · '+(r.itens||[]).length+' item(ns)</p><p class="evo-sub">'+esc(r.data?new Date(r.data).toLocaleString('pt-BR'):'')+'</p>'+justificativaHtml(r)+(canDelete()?'<div class="evo-actions"><button class="evo-button" data-request-remove="'+esc(r.id)+'" '+(linked?'disabled title="Solicitação vinculada a Compras"':'')+'>'+(onlyDeleted?'Restaurar solicitação':'Excluir solicitação')+'</button></div>':'')+'</article>';
 }).join('')+(!rows.length?'<p class="evo-sub">'+(onlyDeleted?'Nenhuma solicitação excluída.':'Nenhuma solicitação enviada.')+'</p>':'');
 box.querySelector('[data-deleted-requests]').onclick=()=>{onlyDeleted=!onlyDeleted;renderSolicitacoesEnviadas();};box.querySelectorAll('[data-request-remove]').forEach(b=>b.onclick=()=>excluirSolicitacaoMaterial(b.dataset.requestRemove));
};
const logout=logoutSiteM3;logoutSiteM3=async function(...args){onlyDeleted=false;return logout(...args);};
window.M3ExcluirCadastros={ativo:(r,refresh,restore=false)=>confirmRemoval('patrimonio',r,refresh,restore)};
})();