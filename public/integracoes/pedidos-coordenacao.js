/* Coordinator requests: server-authorized project scope and manager approval. */
(() => {
 'use strict';
 const tab='pedidos-materiais', $=id=>document.getElementById(id);
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 let data=null, busy=false, generation=0, draftId=null, editing=null, draftInput=null;
 const statuses={aguardando_gestor:'Aguardando gestor',devolvida:'Devolvida para ajuste',aprovada:'Aprovada · enviada ao estoque'};
 ROLE_ACCESS.coordenador=[tab];ROLE_LABEL.coordenador='Coordenador';
 ROLE_ACCESS.operacional.push(tab);TAB_PERMISSION_KEY[tab]='pedidos_materiais';
 const originalPermission=permissaoModuloSite;
 permissaoModuloSite=function(id){
  if(id!==tab||currentIsAdmin||currentModulePermissions.pedidos_materiais)return originalPermission(id);
  return {visualizar:true,inserir:currentPermission==='operador',editar:currentPermission==='operador',excluir:false};
 };
 const group=document.createElement('div');group.id='nav-group-coordenacao';group.className='space-y-1';
 group.innerHTML='<p class="px-4 pt-4 pb-2 text-xs font-semibold text-slate-500 uppercase">Aprovações</p><button type="button" id="nav-'+tab+'" class="nav-btn w-full flex items-center gap-3 px-4 py-3 text-sm text-slate-300 rounded-lg"><i class="fa-solid fa-clipboard-check" aria-hidden="true"></i> Pedidos de materiais para aprovação</button>';
 $('nav-group-operacional').after(group);
 const requestLabel=$('nav-solicitacao')?.querySelector('span');
 if(requestLabel)requestLabel.textContent='Solicitação de materiais';
 $('nav-'+tab).onclick=()=>switchTab(tab);
 const view=document.createElement('section');view.id='view-'+tab;view.className='tab-view hidden';
 view.innerHTML='<div class="m3-coord-heading"><div><h2>Pedidos de materiais para aprovação</h2><p>Coordenador solicita, gestor analisa e o estoque recebe os pedidos aprovados.</p></div><button type="button" data-refresh>Atualizar</button></div><p data-error role="status" aria-live="polite"></p><div data-content>Carregando pedidos…</div>';
 $('m3Main').append(view);
 const style=document.createElement('style');style.textContent=`
 #view-pedidos-materiais{padding:20px;max-width:1250px;margin:auto}
 #view-pedidos-materiais .m3-coord-heading{display:flex;justify-content:space-between;align-items:center;gap:16px;margin-bottom:20px}
 #view-pedidos-materiais h2{font-size:20px;font-weight:700}#view-pedidos-materiais h3{font-weight:600;margin-bottom:12px}
 #view-pedidos-materiais p{font-size:13px;color:#94a3b8;line-height:1.5}
 #view-pedidos-materiais [data-error]{color:#fbbf24;margin:12px 0;white-space:pre-wrap}
 #view-pedidos-materiais button{border:1px solid #475569;border-radius:8px;padding:9px 13px;font-size:12px}
 #view-pedidos-materiais button:disabled{opacity:.5;cursor:wait}
 #view-pedidos-materiais .primary{background:#0369a1;border-color:#0369a1;color:white}
 #view-pedidos-materiais .card{padding:20px;border:1px solid #334155;border-radius:12px;background:#0f172a;margin-bottom:16px}
 #view-pedidos-materiais label{display:block;font-size:12px;color:#94a3b8;margin:12px 0 5px}
 #view-pedidos-materiais input,#view-pedidos-materiais select,#view-pedidos-materiais textarea{width:100%;background:#020617;color:#e2e8f0;border:1px solid #475569;border-radius:8px;padding:9px;font-size:13px}
 #view-pedidos-materiais input[type=number]{width:105px}
 #view-pedidos-materiais .actions{display:flex;flex-wrap:wrap;gap:9px;margin-top:14px;align-items:center}
 #view-pedidos-materiais .table-wrap{overflow:auto;max-height:420px}
 #view-pedidos-materiais table{width:100%;font-size:12px}#view-pedidos-materiais th,#view-pedidos-materiais td{padding:10px;text-align:left;border-bottom:1px solid #334155}
 #view-pedidos-materiais th{position:sticky;top:0;background:#0f172a}
 #view-pedidos-materiais details{margin-top:12px;font-size:13px}#view-pedidos-materiais summary{cursor:pointer}
 #view-pedidos-materiais .badge{font-size:12px;padding:6px 10px;border-radius:20px;background:#1e293b;color:#bae6fd}
 #view-pedidos-materiais .preserve{white-space:pre-wrap;overflow-wrap:anywhere}
 #view-pedidos-materiais .catalog-filters{display:grid;grid-template-columns:2fr 1fr;gap:12px}#view-pedidos-materiais [hidden]{display:none!important}#view-pedidos-materiais .projection-warning{color:#fbbf24;font-weight:600}
 #view-pedidos-materiais .extra{display:grid;grid-template-columns:minmax(150px,1fr) 110px 90px auto;gap:8px;align-items:end;margin-top:10px}
 html[data-theme=light] #view-pedidos-materiais .card,html[data-theme=light] #view-pedidos-materiais th{background:white;color:#0f172a;border-color:#cbd5e1}
 html[data-theme=light] #view-pedidos-materiais input,html[data-theme=light] #view-pedidos-materiais select,html[data-theme=light] #view-pedidos-materiais textarea{background:white;color:#0f172a}
 @media(max-width:640px){#view-pedidos-materiais .catalog-filters{grid-template-columns:1fr}#view-pedidos-materiais{padding:12px}#view-pedidos-materiais .card{padding:14px}#view-pedidos-materiais .extra{grid-template-columns:1fr 1fr}#view-pedidos-materiais table{min-width:450px}}
 `;document.head.append(style);
 const baseApply=applyRoleAccess;
 applyRoleAccess=function(){baseApply();group.classList.toggle('hidden',!roleCanAccess(tab));};
 const baseSwitch=switchTab;
 switchTab=function(id,...args){const r=baseSwitch(id,...args);if(currentTabId===tab)refresh();return r;};
 const baseLogout=logoutSiteM3;
 // Clear cached project data on logout; the DOM is rebuilt on the next login.
 if(typeof baseLogout==='function')logoutSiteM3=function(...args){
  generation++;data=null;draftId=null;editing=null;draftInput=null;view.querySelector('[data-content]').replaceChildren();return baseLogout(...args);
 };
 function error(message){view.querySelector('[data-error]').textContent=message||'';}
 function bridge(){const b=m3BridgeAtual();if(!b?.pedidosListar)throw new Error('A conexão dos pedidos ainda não está pronta. Atualize em instantes.');return b;}
 async function refresh(){
  if(!siteAuthenticated||!roleCanAccess(tab))return;
  const ticket=++generation;const uid=currentUserIdentity?.id;
  try{const result=await bridge().pedidosListar();if(ticket!==generation||uid!==currentUserIdentity?.id)return;
   if(view.querySelector('[data-request-form]'))remember();
   data=result;render();error('');
  }catch(e){if(ticket===generation)error(e.message||'Não foi possível carregar os pedidos.');}
 }
 function remember(){
  const form=view.querySelector('[data-request-form]');if(!form)return;
  draftInput={projeto_id:form.elements.projeto.value,justificativa:form.elements.justificativa.value,
   itens:collect(form,false)};
 }
 function collect(form,validate=true){
  const itens=[];
  for(const input of form.querySelectorAll('[data-material]')){
   const n=Number(input.value);if(!input.value||n===0)continue;
   if(!Number.isFinite(n)||n<.001||n>1000000)throw new Error('Informe quantidades entre 0,001 e 1.000.000.');
   itens.push({id:input.dataset.material,...(input.dataset.inventario?{inventarioId:input.dataset.inventario}:{}),qtdSolicitada:n});
  }
  for(const row of form.querySelectorAll('[data-extra]')){
   const nome=row.querySelector('[name=extraNome]').value.trim(),unidade=row.querySelector('[name=extraUnidade]').value.trim(),qtdSolicitada=Number(row.querySelector('[name=extraQtd]').value);
   if(validate&&(!nome||!unidade||!Number.isFinite(qtdSolicitada)||qtdSolicitada<.001||qtdSolicitada>1000000))throw new Error('Preencha nome, unidade e quantidade de cada material avulso.');
   itens.push({id:row.dataset.extra,nome,unidade,qtdSolicitada,foraContrato:true});
  }
  return itens;
 }
 function render(){
  const box=view.querySelector('[data-content]');box.replaceChildren();
  if(!data)return;
  const mine=data.projetos.filter(p=>p.pode_solicitar&&p.ativo!==false);
  if(currentRole==='coordenador'&&data.permissoes.inserir&&mine.length)renderForm(box,mine);
  else if(currentRole==='coordenador'&&!mine.length)box.insertAdjacentHTML('beforeend','<div class="card"><h3>Nenhum projeto vinculado</h3><p>O administrador precisa vincular seu perfil aos projetos antes do primeiro pedido.</p></div>');
  if(currentIsAdmin)renderAdmin(box);
  const filters=document.createElement('div');filters.className='actions';
  filters.innerHTML='<label>Filtrar pedidos<select data-status><option value="">Todos os status</option>'+Object.entries(statuses).map(([k,v])=>'<option value="'+k+'">'+v+'</option>').join('')+'</select></label>';
  const list=document.createElement('div');box.append(filters,list);
  const paint=()=>{
   const rows=data.pedidos.filter(p=>!filters.querySelector('select').value||p.status===filters.querySelector('select').value);
   list.replaceChildren();
   if(!rows.length){list.innerHTML='<div class="card"><p>Nenhum pedido encontrado.</p></div>';return;}
   for(const pedido of rows)renderPedido(list,pedido);
  };filters.querySelector('select').onchange=paint;paint();
 }
 function renderForm(box,projects){
  const form=document.createElement('form');form.className='card';form.dataset.requestForm='';
  form.innerHTML='<h3>'+(editing?'Ajustar e reenviar pedido':'Nova solicitação ao gestor')+'</h3><label>Projeto<select name="projeto" required>'+projects.map(p=>'<option value="'+esc(p.id)+'">'+esc(p.nome)+'</option>').join('')+'</select></label><label>Justificativa<textarea name="justificativa" required minlength="10" maxlength="2000" rows="3" placeholder="Informe a necessidade dos materiais"></textarea></label><div data-materials></div><div data-extras></div><div class="actions"><button type="button" data-add>Adicionar material fora do contrato</button><button type="submit" class="primary">'+(editing?'Reenviar ao gestor':'Enviar ao gestor')+'</button>'+(editing?'<button type="button" data-cancel>Cancelar ajuste</button>':'')+'</div>';
  const state=draftInput||(editing?{projeto_id:editing.projeto_id,justificativa:editing.payload.justificativa,itens:editing.payload.itens}:null);
  if(state&&projects.some(p=>p.id===state.projeto_id))form.elements.projeto.value=state.projeto_id;
  if(state)form.elements.justificativa.value=state.justificativa||'';
  form.elements.projeto.disabled=!!editing;
  const materials=()=>{
   const project=projects.find(p=>p.id===form.elements.projeto.value);
   const catalog=Array.isArray(project.catalogo)?project.catalogo:[];
   const matched=new Set(catalog.filter(i=>!i.foraContrato).map(i=>String(i.id)));
   const rows=[...catalog,...project.itens.filter(i=>!matched.has(String(i.id))).map(i=>({...i,categoria:'Não cadastrada',vinculoContrato:'contrato',saldoContratual:i.saldo,cotaContratual:i.cota}))];
   const categories=[...new Set(rows.map(i=>i.categoria||'Sem categoria'))].sort((a,b)=>a.localeCompare(b,'pt-BR'));
   form.querySelector('[data-materials]').innerHTML='<div class="catalog-filters"><label>Pesquisar material<input type="search" name="catalogSearch" placeholder="Nome, categoria ou unidade"></label><label>Categoria<select name="catalogCategory"><option value="">Todas as categorias</option>'+categories.map(c=>'<option value="'+esc(c)+'">'+esc(c)+'</option>').join('')+'</select></label></div><p data-catalog-count></p><div class="table-wrap" role="region" aria-label="Catálogo de materiais" tabindex="0"><table><thead><tr><th>Material</th><th>Categoria</th><th>Unidade</th><th>Contrato do projeto</th><th>Saldo contratual</th><th>Quantidade</th></tr></thead><tbody>'+rows.map(i=>'<tr data-catalog-row data-search="'+esc([i.nome,i.categoria,i.unidade].join(' '))+'" data-category="'+esc(i.categoria||'Sem categoria')+'"><td>'+esc(i.nome)+'</td><td>'+esc(i.categoria||'Sem categoria')+'</td><td>'+esc(i.unidade||'UN')+'</td><td>'+esc(i.vinculoContrato==='contrato'?'Dentro do contrato':i.vinculoContrato==='ambiguo'?'Correspondência ambígua · conferir':'Fora do contrato')+'</td><td>'+esc(i.vinculoContrato==='contrato'?i.saldoContratual??0:'—')+'</td><td><input type="number" min="0" max="1000000" step="0.001" data-material="'+esc(i.id)+'"'+(i.inventarioId?' data-inventario="'+esc(i.inventarioId)+'"':'')+' aria-label="Quantidade de '+esc(i.nome)+'"></td></tr>').join('')+'</tbody></table></div><p data-empty-catalog hidden>Nenhum material corresponde ao filtro.</p>';
   const normalize=v=>String(v||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase();
   const filter=()=>{
    const query=normalize(form.elements.catalogSearch.value),category=form.elements.catalogCategory.value;let visible=0;
    form.querySelectorAll('[data-catalog-row]').forEach(row=>{
     const show=(!query||normalize(row.dataset.search).includes(query))&&(!category||row.dataset.category===category);
     row.hidden=!show;if(show)visible++;
    });
    form.querySelector('[data-catalog-count]').textContent=visible+' de '+rows.length+' materiais · '+catalog.length+' do Inventário geral. As quantidades selecionadas são mantidas ao filtrar.';
    form.querySelector('[data-empty-catalog]').hidden=visible!==0;
   };
   form.elements.catalogSearch.oninput=filter;form.elements.catalogCategory.onchange=filter;filter();
  };materials();form.elements.projeto.onchange=()=>{materials();draftId=null;draftInput=null;};
  if(state)for(const it of state.itens||[]){
   if(it.foraContrato)addExtra(form,it);
   else{const input=Array.from(form.querySelectorAll('[data-material]')).find(e=>it.inventarioId?e.dataset.inventario===it.inventarioId:!e.dataset.inventario&&e.dataset.material===it.id);if(input)input.value=it.qtdSolicitada;}
  }
  form.querySelector('[data-add]').onclick=()=>addExtra(form);
  form.querySelector('[data-cancel]')?.addEventListener('click',()=>{editing=null;draftId=null;draftInput=null;render();});
  form.onsubmit=async e=>{
   e.preventDefault();if(busy)return;
   try{
    const justificativa=form.elements.justificativa.value.trim(),itens=collect(form);
    if(justificativa.length<10)throw new Error('Informe uma justificativa de ao menos 10 caracteres.');
    if(!itens.length)throw new Error('Selecione ao menos um material.');
    const input={projeto_id:form.elements.projeto.value,justificativa,itens,...(editing?{versao:editing.versao}:{})};
    const signature=JSON.stringify(input);
    if(!draftId||draftId.signature!==signature)draftId={id:editing?.id||crypto.randomUUID(),signature};
    busy=true;setDisabled(true);error('');
    await bridge().pedidosOperar(draftId.id,'enviar',input);
    editing=null;draftId=null;draftInput=null;form.remove();await refresh();
    showToast('Pedido enviado para aprovação do gestor.','success');
   }catch(e){error(e.message||'O pedido não foi enviado. O preenchimento foi mantido.');}
   finally{busy=false;setDisabled(false);}
  };box.append(form);
 }
 function addExtra(form,it={}){
  if(form.querySelectorAll('[data-extra]').length>=20){error('Limite de 20 materiais fora do contrato.');return;}
  const row=document.createElement('div');row.className='extra';row.dataset.extra=it.id||'EXTRA-'+crypto.randomUUID();
  row.innerHTML='<label>Material<input name="extraNome" maxlength="200" required value="'+esc(it.nome||'')+'"></label><label>Quantidade<input name="extraQtd" type="number" min="0.001" max="1000000" step="0.001" required value="'+esc(it.qtdSolicitada||'')+'"></label><label>Unidade<input name="extraUnidade" maxlength="20" required value="'+esc(it.unidade||'UN')+'"></label><button type="button">Remover</button>';
  row.querySelector('button').onclick=()=>row.remove();form.querySelector('[data-extras]').append(row);
 }
 function setDisabled(value){view.querySelectorAll('button').forEach(b=>b.disabled=value);}
 function renderPedido(box,p){
  const project=data.projetos.find(x=>x.id===p.projeto_id);
  const el=document.createElement('article');el.className='card';
  const events=data.eventos.filter(e=>e.pedido_id===p.id);
  el.innerHTML='<div class="m3-coord-heading"><div><h3>'+esc(project?.nome||p.projeto_id)+'</h3><p>'+esc(p.coordenador_nome)+' · '+esc(new Date(p.criado_em).toLocaleString('pt-BR'))+'</p><p>Pedido '+esc(p.id.slice(0,8))+'</p></div><span class="badge">'+esc(statuses[p.status]||p.status)+'</span></div><p class="preserve">'+esc(p.payload.justificativa)+'</p><div class="table-wrap"><table><thead><tr><th>Material</th><th>Categoria</th><th>Unidade</th><th>Quantidade pedida</th><th>Vínculo</th><th>Previsto no contrato</th><th>Saldo contratual</th><th>Saldo após pedido</th></tr></thead><tbody>'+(p.analiseAtual||p.payload.itens).map(i=>'<tr><td>'+esc(i.nome)+'</td><td>'+esc(i.categoria||'Não cadastrada')+'</td><td>'+esc(i.unidade)+'</td><td>'+esc(i.qtdSolicitada)+'</td><td>'+esc(i.vinculoContrato==='indisponivel'?'Material indisponível':i.vinculoContrato==='ambiguo'?'Correspondência ambígua · conferir':i.foraContrato?'Fora do contrato':'Dentro do contrato')+'</td><td>'+esc(i.foraContrato||i.disponivel===false?'—':i.cotaContratual??'—')+'</td><td>'+esc(i.foraContrato||i.disponivel===false?'—':i.saldoContratual??'—')+'</td><td class="'+(i.ultrapassouCota?'projection-warning':'')+'">'+esc(i.foraContrato||i.disponivel===false?'Não se aplica':i.saldoProjetado??'—')+(i.excedente>0?'<br><strong>Excede '+esc(i.excedente)+' '+esc(i.unidade)+'</strong>':'')+'</td></tr>').join('')+'</tbody></table></div>'+'<p>Projeção: saldo contratual − quantidade pedida. O atendimento do estoque realiza a baixa efetiva.</p>'+(p.requisicao_id?'<p>Requisição do estoque: '+esc(p.requisicao_id)+'</p>':'')+'<details><summary>Histórico do pedido</summary>'+events.map(e=>'<p class="preserve">'+esc(e.usuario_nome)+' · '+esc(e.acao)+' · '+esc(new Date(e.ocorrido_em).toLocaleString('pt-BR'))+(e.motivo?' — '+esc(e.motivo):'')+'</p>').join('')+'</details>';
  if(p.status==='aguardando_gestor'&&project?.pode_aprovar&&data.permissoes.editar&&p.coordenador_id!==currentUserIdentity?.id){
   const actions=document.createElement('div');actions.innerHTML='<label>Observação da análise (obrigatória ao devolver)<textarea data-motivo rows="2" maxlength="2000"></textarea></label><div class="actions"><button type="button" class="primary" data-approve>Aprovar e enviar ao estoque</button><button type="button" data-return>Devolver para ajuste</button></div>';
   const decide=async action=>{
    if(busy)return;const motivo=actions.querySelector('textarea').value.trim();
    if(action==='devolver'&&motivo.length<10){error('Informe o motivo da devolução com ao menos 10 caracteres.');actions.querySelector('textarea').focus();return;}
    busy=true;setDisabled(true);error('');
    try{await bridge().pedidosOperar(p.id,action,{versao:p.versao,motivo,...(action==='aprovar'&&p.analiseVersao?{analiseVersao:p.analiseVersao}:{})});await refresh();
     if(action==='aprovar')await carregarFluxoNuvem({silencioso:true,renderizar:true});
     showToast(action==='aprovar'?'Pedido aprovado e enviado ao estoque.':'Pedido devolvido ao coordenador.','success');
    }catch(e){error(e.message||'Não foi possível concluir a análise.');}
    finally{busy=false;setDisabled(false);}
   };
   actions.querySelector('[data-approve]').onclick=()=>decide('aprovar');
   actions.querySelector('[data-return]').onclick=()=>decide('devolver');el.append(actions);
  }
  if(p.status==='devolvida'&&p.coordenador_id===currentUserIdentity?.id&&data.permissoes.inserir&&project?.pode_solicitar){
   const b=document.createElement('button');b.type='button';b.textContent='Ajustar e reenviar';b.className='actions';
   b.onclick=()=>{editing=p;draftInput=null;draftId=null;render();view.querySelector('form')?.scrollIntoView({behavior:'smooth'});};el.append(b);
  }
  box.append(el);
 }
 function renderAdmin(box){
  const card=document.createElement('details');card.className='card';
  card.innerHTML='<summary>Vincular coordenadores e gestores aos projetos</summary><p>Crie os usuários na Administração. Selecione o setor Coordenador e a permissão Operador para quem solicita; o gestor continua no setor Operacional. Os vínculos abaixo definem os projetos de cada pessoa.</p><form data-binding><label>Usuário<select name="usuario" required><option value="">Selecione</option>'+data.usuarios.map(u=>'<option value="'+esc(u.id)+'">'+esc(u.nome)+' · '+esc(u.setor)+'</option>').join('')+'</select></label><label>Projeto<select name="projeto" required>'+data.projetos.filter(p=>p.ativo!==false).map(p=>'<option value="'+esc(p.id)+'">'+esc(p.nome)+'</option>').join('')+'</select></label><div class="actions"><button class="primary">Salvar vínculo</button></div></form><div data-bindings></div>';
  const form=card.querySelector('form');
  form.onsubmit=async e=>{
   e.preventDefault();if(busy)return;
   const user=data.usuarios.find(u=>u.id===form.elements.usuario.value);if(!user)return;
   await binding(user.id,form.elements.projeto.value,user.setor==='coordenador'?'coordenador':'gestor',false);
  };
  for(const v of data.vinculos){
   const row=document.createElement('div');row.className='actions';
   const label=document.createElement('span');label.textContent=(data.usuarios.find(u=>u.id===v.usuario_id)?.nome||v.usuario_id)+' · '+(data.projetos.find(p=>p.id===v.projeto_id)?.nome||v.projeto_id)+' · '+v.funcao;
   const remove=document.createElement('button');remove.type='button';remove.textContent='Remover vínculo';
   remove.onclick=()=>binding(v.usuario_id,v.projeto_id,v.funcao,true);
   row.append(label,remove);card.querySelector('[data-bindings]').append(row);
  }
  box.append(card);
 }
 async function binding(id,project,funcao,remover){
  busy=true;setDisabled(true);error('');
  try{await bridge().pedidosOperar(id,'vincular',{projeto_id:project,funcao,remover});await refresh();showToast('Vínculos atualizados.','success');}
  catch(e){error(e.message||'Não foi possível atualizar o vínculo.');}
  finally{busy=false;setDisabled(false);}
 }
 view.querySelector('[data-refresh]').onclick=()=>{if(!busy)refresh();};
 applyRoleAccess();
})();
