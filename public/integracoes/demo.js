/* Demo access is verified by the laboratory server; sessions remain in memory. */
(()=>{
 'use strict';
 const lab=location.pathname.endsWith('/homologacao.html');
 let dialog=null,busy=false,pendingAction=null;
 const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
 async function ready(win=window){for(let n=0;n<200;n++){const b=win.document.getElementById('legacyFrame')?.contentWindow?.M3Bridge;if(b?.demoEntrar)return b;await pause(100);}throw Error('O módulo não ficou disponível. Reabra a demonstração.');}
 // Used only by the same-origin demonstration frame after server authentication.
 window.M3DemoEntrar=async session=>{
  if(!lab)throw Error('Esta página utiliza dados reais.');
  const bridge=await ready(),id=await bridge.demoEntrar(session);
  siteAuthenticated=true;currentUserIdentity=id;currentPermission=id.papel;currentIsAdmin=id.papel==='admin';
  currentModulePermissions={...(id.permissoesModulo||{}),...(id.permissoesExt||{})};
  definirSetorAutenticado(id.setor,{navegar:true});document.getElementById('siteLoginScreen')?.classList.add('hidden');
  const label=document.getElementById('siteUserLabel');if(label)label.textContent='Administrador de demonstração';
  await sincronizarProjetosM3({silencioso:true,renderizar:false});await carregarFluxoNuvem({renderizar:true,silencioso:true});
  await carregarFinanceiroSupabase({silencioso:true});iniciarAtualizacaoFluxoNuvem();
 };
 async function open(){
  if(busy)return;busy=true;
  try{
   const bridge=await ready();const d=await bridge.demoOperar('entrar');
   dialog=document.createElement('dialog');dialog.className='m3-demo-dialog';
   dialog.innerHTML='<header><div><strong>Área de demonstração</strong><small>Somente dados fictícios · ambiente compartilhado de testes</small></div><nav aria-label="Controles de demonstração"><button type="button" data-demo="limpar">Limpar testes</button><button type="button" data-demo="recriar">Recriar exemplos</button><button type="button" data-demo="fechar">Voltar ao sistema real</button></nav></header><p role="status" class="m3-demo-status">Abrindo demonstração…</p><iframe title="M3 — área de demonstração"></iframe>';
   document.body.appendChild(dialog);dialog.showModal();dialog.querySelector('[data-demo="fechar"]').focus();
   dialog.addEventListener('close',()=>{dialog.remove();dialog=null;});
   dialog.addEventListener('click',async e=>{
    let action=e.target.closest('[data-demo]')?.dataset.demo;if(!action||busy)return;
    if(action==='fechar'){dialog.close();return;}
    if(action==='cancelar'){pendingAction=null;status('Operação cancelada. Nenhum dado foi alterado.');return;}
    if(action!=='confirmar'){
     pendingAction=action;status(action==='limpar'?'Limpar todos os cadastros, lançamentos e anexos da demonstração? Usuários de teste e rastro técnico serão preservados.':'Limpar os testes atuais e recriar os exemplos da demonstração?');
     const area=dialog.querySelector('[role="status"]');
     for(const [value,label]of [['confirmar',action==='limpar'?'Confirmar limpeza':'Confirmar recriação'],['cancelar','Cancelar']]){const b=document.createElement('button');b.type='button';b.dataset.demo=value;b.textContent=label;b.style.marginLeft='8px';area.appendChild(b);}return;
    }
    action=pendingAction;if(!['limpar','recriar'].includes(action))return;pendingAction=null;
    busy=true;controls(true);
    try{status('Processando somente os dados da demonstração…');const result=await bridge.demoOperar(action);for(const key of ['gdc_state_hml','ERP_SUPRIMIENTOS_DATA_HML','m3_app_data_hml'])localStorage.removeItem(key);await renderFrame(result.session);status(action==='limpar'?'Testes limpos. Use Recriar exemplos para começar novamente.':'Exemplos recriados. '+(result.resultado?.testes?.length||0)+' verificações no banco aprovadas.');}
    catch(err){status(err.message);}finally{busy=false;controls(false);}
   });
   await renderFrame(d.session);status('Você pode testar as abas e limpar os exemplos quando terminar.');
  }catch(err){if(dialog)status(err.message);else showToast(err.message,'warning');}finally{busy=false;controls(false);}
 }
 function status(message){const el=dialog?.querySelector('[role="status"]');if(el)el.textContent=message;}
 function controls(disabled){dialog?.querySelectorAll('[data-demo]').forEach(b=>b.disabled=disabled);}
 async function renderFrame(session){
  const frame=dialog.querySelector('iframe');frame.src='homologacao.html?demo='+Date.now();
  await new Promise((resolve,reject)=>{const timer=setTimeout(()=>reject(Error('A demonstração demorou a carregar.')),25000);frame.onload=()=>{clearTimeout(timer);resolve();};});
  for(let n=0;n<200&&!frame.contentWindow.M3DemoEntrar;n++)await pause(100);
  if(!frame.contentWindow.M3DemoEntrar)throw Error('Reabra a demonstração para carregar a versão atual.');
  await frame.contentWindow.M3DemoEntrar(session);
 }
 const style=document.createElement('style');style.textContent='.m3-demo-dialog{position:fixed;inset:8px;width:calc(100vw - 16px);height:calc(100vh - 16px);max-width:none;max-height:none;margin:0;padding:0;border:1px solid #334155;border-radius:14px;background:#0f172a;color:#f1f5f9;overflow:hidden}.m3-demo-dialog::backdrop{background:#020617d9}.m3-demo-dialog header{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 16px;border-bottom:1px solid #334155}.m3-demo-dialog small{display:block;color:#cbd5e1;margin-top:4px}.m3-demo-dialog nav{display:flex;flex-wrap:wrap;gap:8px}.m3-demo-dialog button,.m3-demo-access{padding:8px 12px;border:1px solid #475569;background:#1e293b;border-radius:8px;color:#f1f5f9;font-size:12px;cursor:pointer}.m3-demo-dialog button:focus-visible,.m3-demo-access:focus-visible{outline:2px solid #38bdf8;outline-offset:2px}.m3-demo-dialog button:disabled{opacity:.5}.m3-demo-status{margin:0;padding:8px 16px;color:#bae6fd;font-size:12px}.m3-demo-dialog iframe{display:block;width:100%;height:calc(100% - 112px);border:0;background:#0f172a}@media(max-width:700px){.m3-demo-dialog header{align-items:flex-start;flex-direction:column}.m3-demo-dialog iframe{height:calc(100% - 160px)}}';document.head.appendChild(style);
 if(lab&&window.parent!==window)return;
 const btn=document.createElement('button');btn.className='m3-demo-access';btn.type='button';btn.textContent='Área de demonstração';btn.hidden=true;btn.addEventListener('click',open);
 const install=()=>{const target=document.getElementById('siteUserLabel')?.parentElement;if(target&&!btn.isConnected)target.appendChild(btn);btn.hidden=!siteAuthenticated||!currentIsAdmin;};
 install();setInterval(install,1000);
})();

