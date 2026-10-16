/* Review built-in project loads before importing. Existing records are never removed. */
(()=>{'use strict';
 function install(frame){
  let w,d;try{w=frame.contentWindow;d=frame.contentDocument;}catch(_){return;}
  if(!d?.body||w.__m3CargaSelectionInstalled||typeof w.planejarEMBRAPA!=='function')return;
  w.__m3CargaSelectionInstalled=true;
  const choices=new Map(),plans=new Map(),busy=new Map();let preview=null,captured=null;
  const key=(type,id)=>JSON.stringify([type,String(id)]),excluded=k=>{if(!choices.has(k))choices.set(k,new Set());return choices.get(k);};
  const css=d.createElement('style');css.textContent='.m3-carga-tools{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin:14px 0}.m3-carga-tools button{padding:7px 10px;border-radius:7px}.m3-carga-count{margin-left:auto;font-size:12px;color:var(--muted)}.m3-carga-check{width:18px!important;height:18px!important;padding:0!important;accent-color:#0284c7;cursor:pointer}.m3-carga-review tr:has(.m3-carga-check:not(:checked)){opacity:.48}.m3-carga-review th:first-child,.m3-carga-review td:first-child{width:50px;text-align:center}.m3-carga-note{font-size:12px;color:var(--muted);line-height:1.6}';d.head.appendChild(css);
  function update(root,k){
   const plan=plans.get(k);if(!plan)return;const no=excluded(k),selected=plan.novos.filter(i=>!no.has(String(i.itemId))).length;
   root.querySelector('[data-carga-count]').textContent=selected+' selecionado(s) · '+(plan.novos.length-selected)+' fora da importação';
   const apply=root.querySelector('[data-carga-apply]');apply.disabled=!!busy.has(k)||!selected||apply.dataset.baseDisabled==='true';apply.textContent=busy.has(k)?'Aplicando…':'Importar selecionados ('+selected+')';
   root.querySelectorAll('.m3-carga-check').forEach(input=>{input.checked=!no.has(input.dataset.item);input.disabled=busy.has(k);});root.querySelectorAll('[data-carga-all]').forEach(b=>b.disabled=busy.has(k));
  }
  const api={
   toggle(type,id,item,checked){const k=key(type,id);if(busy.has(k))return;const no=excluded(k);checked?no.delete(String(item)):no.add(String(item));for(const root of d.querySelectorAll('[data-carga-selection]'))if(root.dataset.cargaSelection===k)update(root,k);},
   all(type,id,checked){const k=key(type,id);if(busy.has(k))return;for(const item of plans.get(k)?.novos||[]){checked?excluded(k).delete(String(item.itemId)):excluded(k).add(String(item.itemId));}for(const root of d.querySelectorAll('[data-carga-selection]'))if(root.dataset.cargaSelection===k)update(root,k);}
  };w.M3CargaSelection=api;
  for(const type of ['NI','EMBRAPA','PMB']){
   const planName='planejar'+type,renderName='renderCarga'+type,importName='importarCarga'+type,planOriginal=w[planName],renderOriginal=w[renderName],importOriginal=w[importName];
   if(typeof planOriginal!=='function'||typeof renderOriginal!=='function'||typeof importOriginal!=='function')continue;
   w[planName]=function(s,id){const plan=planOriginal.apply(this,arguments),k=key(type,id);if(preview===type){captured=plan;return plan;}const selected=busy.get(k),no=excluded(k);return {...plan,novos:plan.novos.filter(i=>selected?selected.has(String(i.itemId)):!no.has(String(i.itemId)))};};
   w[renderName]=function(p){
    let html,plan;preview=type;captured=null;try{html=renderOriginal.apply(this,arguments);plan=captured;}finally{preview=null;captured=null;}
    if(!html||!plan)return html;const k=key(type,p.id);plans.set(k,plan);
    const t=d.createElement('template');t.innerHTML=html;const root=t.content.querySelector('details'),table=root?.querySelector('table'),apply=root?.querySelector('button[onclick]');if(!root||!table||!apply)return html;
    const rows=[...table.querySelectorAll('tbody tr')];if(rows.length!==plan.novos.length)return html;
    root.dataset.cargaSelection=k;table.classList.add('m3-carga-review');const head=d.createElement('th');head.textContent='Importar';table.querySelector('thead tr').prepend(head);
    rows.forEach((row,n)=>{const item=plan.novos[n],cell=d.createElement('td'),input=d.createElement('input');input.type='checkbox';input.className='m3-carga-check';input.dataset.item=String(item.itemId);input.setAttribute('aria-label','Importar '+item.nome);input.setAttribute('onchange','M3CargaSelection.toggle('+[type,String(p.id),String(item.itemId)].map(JSON.stringify).join(',')+',this.checked)');input.checked=!excluded(k).has(String(item.itemId));if(input.checked)input.setAttribute('checked','');cell.appendChild(input);row.prepend(cell);});
    const tools=d.createElement('div');tools.className='m3-carga-tools';for(const [label,checked]of [['Marcar todos',true],['Desmarcar todos',false]]){const b=d.createElement('button');b.type='button';b.className='icon';b.textContent=label;b.dataset.cargaAll='';b.setAttribute('onclick','M3CargaSelection.all('+JSON.stringify(type)+','+JSON.stringify(String(p.id))+','+checked+')');tools.appendChild(b);}const count=d.createElement('span');count.className='m3-carga-count';count.dataset.cargaCount='';count.setAttribute('role','status');tools.appendChild(count);table.closest('.overflow')?.before(tools);
    const note=d.createElement('p');note.className='m3-carga-note';note.textContent='Marque os itens que deseja incluir. Os desmarcados ficam fora desta importação; nenhum item já cadastrado ou histórico será excluído.';tools.before(note);
    apply.dataset.cargaApply='';apply.dataset.baseDisabled=String(apply.disabled&&!(plan.novos.length===0));
    update(root,k);return t.innerHTML;
   };
   w[importName]=async function(id){const k=key(type,id);if(busy.has(k))return;const plan=plans.get(k);if(!plan||!plan.novos.some(i=>!excluded(k).has(String(i.itemId)))){w.toast?.('Selecione ao menos um item para importar.');return;}
    busy.set(k,new Set(plan.novos.filter(i=>!excluded(k).has(String(i.itemId))).map(i=>String(i.itemId))));try{return await importOriginal.apply(this,arguments);}finally{busy.delete(k);w.render?.();}
   };
  }
  if(d.querySelector('button[onclick^="importarCarga"]'))w.render?.();
 }
 function ready(){const frame=document.getElementById('legacyFrame');if(!frame)return;frame.addEventListener('load',()=>install(frame));install(frame);}
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',ready,{once:true});else ready();
})();