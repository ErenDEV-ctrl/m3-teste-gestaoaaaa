/* Presentation codes use the existing server sequence; internal keys never change. */
(()=>{'use strict';if(window.M3SolicitacoesCodigos)return;
 const numbers=new Map(),names=new Map(),originals=new WeakMap();let owner='',flight=null,last=0,scheduled=false;
 const rx=/\b(?:REQ-[a-zA-Z0-9-]+|SCREF-[a-zA-Z0-9-]+|SC-CONF-[a-zA-Z0-9-]+|UNIF-\d+)\b/g;
 function label(id,payload={}){const n=numbers.get(String(id));if(n)return (payload.codigoUniforme?'SU-':'SM-')+String(n).padStart(4,'0');return payload.codigoUniforme?'Solicitação de uniforme':'Solicitação de material';}
 function index(){names.clear();for(const r of appData?.requisicoesEstoque||[]){const name=label(r.id,r);names.set(r.id,name);if(r.codigoUniforme)names.set(r.codigoUniforme,name);}for(const s of appData?.solicitationesCompra||[]){const name=s.codigoSC||s.codigo_sc;if(name)names.set(s.id,name);}}
 function text(v){return String(v??'').replace(rx,id=>names.get(id)||(id.startsWith('SC')?'Solicitação de compra':'Solicitação'));}
 function paint(){scheduled=false;index();for(const root of [...document.querySelectorAll('#m3Main,#toastContainer,dialog')]){const walk=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);let node;while(node=walk.nextNode()){if(node.parentElement.closest('script,style,textarea,input,[contenteditable=true]'))continue;const old=originals.get(node),source=old&&node.textContent===old.written?old.source:node.textContent,converted=text(source);if(converted!==node.textContent){node.textContent=converted;originals.set(node,{source,written:converted});}}}}
 function schedule(){if(scheduled)return;scheduled=true;queueMicrotask(paint);}
 async function refresh(force=false){const user=m3BridgeAtual()?.usuarioAtual?.();if(!user?.id)return;if(owner!==user.id){numbers.clear();owner=user.id;last=0;}if(flight)return flight;if(!force&&Date.now()-last<10000){schedule();return;}const uid=owner;flight=(async()=>{try{const rows=await m3BridgeAtual().chatDireto('solicitacoes');if(owner!==uid)return;numbers.clear();for(const r of rows||[])if(Number.isSafeInteger(Number(r.numero)))numbers.set(String(r.id),Number(r.numero));last=Date.now();paint();}catch(e){last=0;console.warn('Não foi possível atualizar os números das solicitações.');}finally{flight=null;}})();return flight;}
 const render=renderAllViews;window.renderAllViews=function(...a){const r=render.apply(this,a);schedule();refresh();return r;};
 const load=carregarFluxoNuvem;window.carregarFluxoNuvem=async function(...a){const r=await load.apply(this,a);await refresh(true);return r;};
 const csv=baixarCSV;window.baixarCSV=function(name,headers,rows){index();return csv(name,headers,rows.map(row=>row.map(v=>typeof v==='string'?text(v):v)));};
 const toast=showToast;window.showToast=function(message,...a){index();return toast(text(message),...a);};
 const confirm=window.confirm.bind(window);window.confirm=message=>{index();return confirm(text(message));};
 const observer=new MutationObserver(records=>{if(records.some(r=>r.type==='childList'&&(r.addedNodes.length||r.removedNodes.length)))schedule();});observer.observe(document.body,{childList:true,subtree:true});
 const logout=logoutSiteM3;window.logoutSiteM3=async function(...a){owner='';numbers.clear();names.clear();last=0;return logout.apply(this,a);};
 window.M3SolicitacoesCodigos={label,refresh};refresh();
})();

