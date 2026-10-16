/* Remove from the active project catalogue without deleting records or movements. */
(()=>{'use strict';
 const removed=it=>String(it?.importacaoDados?._m3_removido)==='true';
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 function install(frame){
  let w,d;try{w=frame.contentWindow;d=frame.contentDocument;}catch(_){return;}
  if(!d?.body||typeof w.m3CIItens!=='function'||!w.M3Bridge?.integracaoOperar||w.__m3ProjectItemRemove)return;w.__m3ProjectItemRemove=true;
  const cache=new Map(),key=(pid,iid)=>JSON.stringify([String(pid),String(iid)]),canRemove=()=>w.podeNoModulo('contratos','excluir')||w.podeNoModulo('centro_custo','excluir');
  const style=d.createElement('style');style.textContent='.m3-ci-remove{width:auto!important;padding:6px 9px!important;font-size:11px!important;color:#fb7185!important;border-radius:6px}.m3-removed-items{padding:14px;border:1px dashed var(--border);border-radius:9px;margin:12px 0}.m3-removed-items summary{cursor:pointer;color:var(--muted);font-size:12px}.m3-removed-item{display:flex;justify-content:space-between;gap:15px;align-items:center;padding:10px 0;border-bottom:1px solid var(--border)}.m3-removed-item button{padding:6px 10px;font-size:11px}.m3-remove-note{font-size:13px;line-height:1.6;color:var(--muted)}';d.head.appendChild(style);
  const originalItems=w.m3CIItens,originalSnapshot=w.M3Bridge.snapshot;
  w.M3Bridge.snapshot=function(){const snap=originalSnapshot.apply(this,arguments);for(const p of snap.projetos||[])p.itens=(p.itens||[]).filter(it=>!removed(it));return snap;};
  w.m3CIItens=function(p,lp,options){
   for(const it of p.itens)cache.set(key(p.id,it.itemId),{...it,projetoNome:p.nome});
   const active=p.itens.filter(it=>!removed(it)),archived=p.itens.filter(removed),html=originalItems.call(this,{...p,itens:active},lp,options),t=d.createElement('template');t.innerHTML='<table><tbody>'+html+'</tbody></table>';
   for(const button of t.content.querySelectorAll('button[onclick^="excluirItem("]')){button.textContent='Remover';button.className='icon m3-ci-remove';button.title='Remover do projeto';button.setAttribute('aria-label','Remover do projeto');}
   let result=t.content.querySelector('tbody').innerHTML;
   if(archived.length){result+='<tr><td colspan="5"><details class="m3-removed-items"><summary>Itens removidos ('+archived.length+') · histórico preservado</summary>'+archived.map(it=>'<div class="m3-removed-item"><span>'+esc(it.nome)+'<small class="muted" style="display:block">'+esc(it.importacaoDados?._m3_removido_motivo||'Removido da lista ativa')+'</small></span>'+(canRemove()?'<button type="button" class="icon" onclick="M3ProjectItems.restore('+esc(JSON.stringify(String(p.id)))+','+esc(JSON.stringify(String(it.itemId)))+')">Restaurar</button>':'')+'</div>').join('')+'</details></td></tr>';}
   return result;
  };
  async function editState(pid,iid,restore){
   if(!canRemove()){w.toast('Seu usuário não possui permissão para remover ou restaurar itens.');return;}
   const item=cache.get(key(pid,iid));if(!item){w.toast('Atualize o projeto e tente novamente.');return;}
   let modal=d.getElementById('m3-dialog-remove-project-item');if(!modal){modal=d.createElement('dialog');modal.id='m3-dialog-remove-project-item';modal.className='m3-dialog';d.body.appendChild(modal);}
   modal.innerHTML='<div class="m3-dialog-head"><b>'+ (restore?'Restaurar item':'Remover do projeto')+'</b></div><form><div class="m3-dialog-body"><h3>'+esc(item.nome)+'</h3><p>'+esc(item.projetoNome)+'</p><p class="m3-remove-note">'+(restore?'O item voltará à lista ativa com os dados e históricos preservados.':'O item sairá da lista ativa e das opções de novos pedidos. Cadastro, saldo, preço e lançamentos serão preservados. Você poderá restaurá-lo depois.')+'</p><label class="field">Justificativa<textarea name="motivo" minlength="5" maxlength="500" required rows="3">'+(restore?'Restaurar item para uso no projeto.':'Item não previsto na relação atual do projeto.')+'</textarea></label><p role="status" data-status></p></div><div class="m3-dialog-foot"><button type="button" class="icon" data-cancel>Cancelar</button><button type="submit" class="action">'+(restore?'Restaurar item':'Remover do projeto')+'</button></div></form>';
   modal.querySelector('[data-cancel]').onclick=()=>modal.close();const requestKey=crypto.randomUUID();let busy=false,committed=false;
   modal.querySelector('form').onsubmit=async e=>{e.preventDefault();if(busy)return;busy=true;const save=modal.querySelector('[type=submit]'),status=modal.querySelector('[data-status]');save.disabled=true;const params={projeto_id:String(pid),item_id:String(iid),motivo:modal.querySelector('[name=motivo]').value.trim()};try{
    status.textContent=restore?'Restaurando…':'Removendo da lista ativa…';
    await w.M3Bridge.integracaoOperar(requestKey,restore?'contrato_item_restaurar':'contrato_item_remover',params);committed=true;
    await w.carregarEstadoDaNuvem({silencioso:true,renderizar:true});
    try{if(typeof w.parent.carregarFluxoNuvem==='function')await w.parent.carregarFluxoNuvem({renderizar:true});}catch(_){}
    modal.close();w.toast(restore?'Item restaurado.':'Item removido da lista ativa. Histórico preservado.');
   }catch(error){status.textContent=committed?'Alteração salva. Atualize a página para conferir a lista.':error.message||'Não foi possível concluir. Os registros foram preservados.';}finally{busy=false;save.disabled=committed;}};
   modal.showModal();
  }
  w.excluirItem=(pid,iid)=>editState(pid,iid,false);w.M3ProjectItems={restore:(pid,iid)=>editState(pid,iid,true)};
  const originalMovement=w.atualizarItensMovimentacao;
  if(typeof originalMovement==='function')w.atualizarItensMovimentacao=function(){const r=originalMovement.apply(this,arguments),pid=d.getElementById('mov-contrato')?.value,select=d.getElementById('mov-item'),p=originalSnapshot.call(w.M3Bridge).projetos?.find(p=>String(p.id)===String(pid));if(select&&p){const ids=new Set(p.itens.filter(removed).map(it=>String(it.itemId)));let changed=false;for(const option of [...select.options])if(ids.has(option.value)){if(option.selected)changed=true;option.remove();}if(changed){select.value='';select.dispatchEvent(new w.Event('change',{bubbles:true}));}}return r;};
  const originalRender=w.render;w.render=function(){const r=originalRender.apply(this,arguments);w.m3CIFiltrar?.();return r;};
  if(d.querySelector('.m3-ci-table'))w.render();
 }
 function ready(){const frame=document.getElementById('legacyFrame');if(!frame)return;frame.addEventListener('load',()=>install(frame));install(frame);}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',ready,{once:true});else ready();
})();