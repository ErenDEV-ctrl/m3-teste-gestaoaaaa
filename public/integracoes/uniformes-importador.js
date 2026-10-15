/* Spreadsheet values stay in the browser until the reviewed request is sent. */
(()=>{'use strict';
 const norm=v=>String(v??'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toUpperCase().replace(/[^A-Z0-9]+/g,' ').trim();
 // The shared reader lives in the same-origin legacy frame. Give it a File from
 // that realm so its Excel library recognizes the resulting ArrayBuffer.
 function readFile(file){const realm=document.getElementById('legacyFrame')?.contentWindow;const input=realm?.File?new realm.File([file],file.name,{type:file.type}):file;return m3BridgeAtual().lerPlanilhaFrota(input);}
 function convert(rows,map,catalog){
  const people=[],seen=new Set(),errors=[];
  rows.forEach((r,n)=>{if(!r.some(v=>String(v??'').trim()))return;const nome=String(r[map.nome]??'').trim(),matricula=map.matricula<0?'':String(r[map.matricula]??'').trim();const key=norm(nome)+'|'+norm(matricula),itens=[];
   if(nome.length<2||nome.length>160||matricula.length>40)errors.push('Linha '+(n+2)+': confira nome e matrícula.');
   if(seen.has(key))errors.push('Linha '+(n+2)+': colaborador repetido; confira a matrícula.');seen.add(key);
   map.pecas.forEach(p=>{const value=String(r[p.coluna]??'').trim();if(!value)return;const id=p.valores[value],q=p.quantidade<0?1:Number(String(r[p.quantidade]??'').replace(',','.'));if(!catalog.some(i=>i.id===id)){errors.push('Linha '+(n+2)+': relacione o tamanho '+value+' ao inventário.');return;}if(!Number.isInteger(q)||q<1||q>100){errors.push('Linha '+(n+2)+': quantidade deve ser inteira de 1 a 100.');return;}const old=itens.find(i=>i.inventario_id===id);if(old)old.quantidade+=q;else itens.push({grupo:'todos',inventario_id:id,quantidade:q});});
   if(!itens.length||itens.some(i=>i.quantidade>100))errors.push('Linha '+(n+2)+': confira peças e quantidades.');people.push({nome,matricula,itens});
  });
  if(!people.length||people.length>200)errors.push('Importe de 1 a 200 colaboradores por pedido.');if(people.reduce((s,p)=>s+p.itens.length,0)>3000)errors.push('O pedido ultrapassa 3.000 linhas de peças.');return {people,errors};
 }
 async function open({catalog,dialog,esc,apply}){
  const d=dialog('Importar planilha de uniformes','<p>Selecione Excel ou CSV. O arquivo será lido neste navegador; confira as colunas e relacione cada tamanho ao inventário.</p><label>Planilha<input type="file" accept=".xlsx,.xls,.csv" data-file></label><div data-import></div>');
  const status=d.querySelector('[data-status]'),area=d.querySelector('[data-import]');let sheets;
  d.querySelector('[data-file]').onchange=async e=>{try{const file=e.target.files[0];if(!file)return;if(file.size>10*1024*1024||! /\.(xlsx|xls|csv)$/i.test(file.name))throw Error('Use Excel ou CSV de até 10 MB.');status.textContent='Lendo planilha…';sheets=await readFile(file);if(!sheets?.length)throw Error('Nenhuma aba encontrada.');area.innerHTML='<label>Aba<select data-sheet>'+sheets.map((s,n)=>'<option value="'+n+'">'+esc(s.name||'Aba '+(n+1))+'</option>').join('')+'</select></label><label>Linha do cabeçalho<input data-header type="number" min="1" max="100" value="1"></label><button class="evo-button" data-columns>Conferir colunas</button><div data-mapping></div>';area.querySelector('[data-columns]').onclick=columns;status.textContent='';columns();}catch(err){status.textContent=err.message;}};
  function columns(){try{const sheet=sheets[Number(area.querySelector('[data-sheet]').value)],offset=Number(area.querySelector('[data-header]').value)-1;if(!Number.isInteger(offset)||offset<0||offset>99)throw Error('Informe uma linha de cabeçalho de 1 a 100.');const all=sheet.rows||sheet.cells?.map(r=>r.map(c=>c.text));if(!all?.[offset])throw Error('Cabeçalho não encontrado.');const headers=all[offset],rows=all.slice(offset+1).filter(r=>r.some(v=>String(v??'').trim()));if(rows.length>200)throw Error('Divida a planilha em até 200 colaboradores por pedido.');const options=(optional=false)=> (optional?'<option value="-1">Não utilizar</option>':'<option value="-1">Selecione</option>')+headers.map((v,n)=>'<option value="'+n+'">'+esc(v||'Coluna '+(n+1))+'</option>').join('');const box=area.querySelector('[data-mapping]');box.innerHTML='<p>'+rows.length+' linhas encontradas. Cabeçalhos e linhas vazias não entram no pedido.</p><label>Nome do colaborador<select data-name>'+options()+'</select></label><label>Matrícula (opcional)<select data-registration>'+options(true)+'</select></label><div data-pieces></div><button class="evo-button" data-add>+ Coluna de peça / tamanho</button><p><button class="evo-button" data-preview>Conferir importação</button></p><div data-review></div>';
   const ni=headers.findIndex(v=>/^(NOME|NOME DO COLABORADOR|COLABORADOR|FUNCIONARIO)$/.test(norm(v)));box.querySelector('[data-name]').value=ni;
   box.addEventListener('change',()=>box.querySelector('[data-review]').replaceChildren());const add=()=>{const p=document.createElement('section');p.className='evo-card';p.innerHTML='<label>Coluna da peça / tamanho<select data-size>'+options()+'</select></label><label>Quantidade<select data-quantity><option value="-1">1 por colaborador</option>'+headers.map((v,n)=>'<option value="'+n+'">'+esc(v||'Coluna '+(n+1))+'</option>').join('')+'</select></label><button class="evo-button" data-remove>Remover coluna</button><div data-values></div>';box.querySelector('[data-pieces]').appendChild(p);p.querySelector('[data-remove]').onclick=()=>{p.remove();box.querySelector('[data-review]').replaceChildren();};p.querySelector('[data-size]').onchange=()=>{box.querySelector('[data-review]').replaceChildren();const col=Number(p.querySelector('[data-size]').value),values=[...new Set(rows.map(r=>String(r[col]??'').trim()).filter(Boolean))];p.querySelector('[data-values]').innerHTML=values.map((v,n)=>'<label>'+esc(v)+' → item do inventário<select data-value="'+n+'"><option value="">Selecione a peça e o tamanho exatos</option>'+catalog.map(i=>'<option value="'+esc(i.id)+'">'+esc(i.nome)+'</option>').join('')+'</select></label>').join('');p._values=values;for(let n=0;n<values.length;n++){const matches=catalog.filter(i=>norm(i.nome)===norm(values[n]));if(matches.length===1)p.querySelector('[data-value="'+n+'"]').value=matches[0].id;}};};box.querySelector('[data-add]').onclick=add;add();
   box.querySelector('[data-preview]').onclick=()=>{const map={nome:Number(box.querySelector('[data-name]').value),matricula:Number(box.querySelector('[data-registration]').value),pecas:[...box.querySelector('[data-pieces]').children].map(p=>({coluna:Number(p.querySelector('[data-size]').value),quantidade:Number(p.querySelector('[data-quantity]').value),valores:Object.fromEntries((p._values||[]).map((v,n)=>[v,p.querySelector('[data-value="'+n+'"]').value]))})).filter(p=>p.coluna>=0)};if(map.nome<0||!map.pecas.length){status.textContent='Selecione a coluna de nomes e ao menos uma coluna de peça.';return;}const result=convert(rows,map,catalog);if(result.errors.length){status.textContent=result.errors.slice(0,10).join(' ');box.querySelector('[data-review]').replaceChildren();return;}status.textContent='';const review=box.querySelector('[data-review]');review.innerHTML='<h3>Conferência — '+result.people.length+' colaboradores</h3><p>Ao carregar, a relação atual do formulário será substituída. O projeto, semestre e observações serão mantidos. Nenhum pedido será enviado agora.</p>'+result.people.map(p=>'<p><b>'+esc(p.nome)+'</b>: '+p.itens.map(i=>esc(catalog.find(c=>c.id===i.inventario_id).nome)+' × '+i.quantidade).join('; ')+'</p>').join('')+'<button class="evo-button" data-apply>Carregar no pedido</button>';review.querySelector('[data-apply]').onclick=()=>{apply(result.people);d.close();};};
  }catch(err){status.textContent=err.message;}}
 }
 // Multi-line sheets are mapped independently: column positions and request dates may differ.
 const text=v=>String(v??'').trim();
 const cells=s=>s.rows||s.cells?.map(r=>r.map(c=>c.text))||[];
 function analyze(sheet,forcedHeader){
  const rows=cells(sheet);let header=-1,best=0;
  rows.slice(0,100).forEach((r,n)=>{const score=r.reduce((s,v)=>s+(/NOME|COLABORADOR|FUNCIONARIO|DISCRIMINA|DESCRICAO|TAMANHO|NUMERACAO|QTD|QUANTIDADE/.test(norm(v))?1:0),0);if(score>best){best=score;header=n;}});
  if(Number.isInteger(forcedHeader))header=forcedHeader;
  const h=rows[header]||[],find=re=>h.findIndex(v=>re.test(norm(v)));
  const item=find(/DISCRIMINA|DESCRICAO|^PRODUTO$|^PECA$|^ITEM DESCRICAO$/),size=find(/TAMANHO|NUMERACAO/);
  let nome=find(/^(NOME|NOME DO COLABORADOR|COLABORADOR|FUNCIONARIO|NOME DO FUNCIONARIO)$/);
  // Some source sheets omit the name title but repeat names in the column immediately before description.
  if(nome<0&&item>0&&!text(h[item-1])&&rows.slice(header+1).filter(r=>text(r[item])&&text(r[item-1])).length>=2)nome=item-1;
  const quantities=h.map((v,n)=>({v:text(v),n})).filter(x=>/SOLICITAD|^QUANTIDADE$|^QTD$|^QTDE$/.test(norm(x.v))&&!/VALOR|TOTAL/.test(norm(x.v)));
  const dated=quantities.map(x=>{const m=x.v.match(/(\d{1,2})[./-](\d{1,2})[./-](\d{4})/);return {...x,date:m?Number(m[3]+m[2].padStart(2,'0')+m[1].padStart(2,'0')):0};});
  const latest=Math.max(0,...dated.map(x=>x.date)),candidates=latest?dated.filter(x=>x.date===latest):dated;
  return {sheet:sheet.name,rows,header,nome,item,size,matricula:find(/MATRICULA/),quantidade:candidates.length===1?candidates[0].n:-1,quantities,recognized:nome>=0&&item>=0&&size>=0,enabled:!/^EPIS?$/.test(norm(sheet.name).replace(/ /g,''))&&nome>=0&&item>=0&&size>=0};
 }
 const lineKey=(item,size)=>JSON.stringify([norm(item),norm(size)]);
 function readLines(configs){
  const lines=[],errors=[],ignored=[];
  configs.filter(c=>c.enabled).forEach(c=>{if([c.nome,c.item,c.size,c.quantidade].some(n=>n<0)){errors.push(c.sheet+': selecione nome, descrição, tamanho e quantidade.');return;}
   let previousName='',previousMat='';
   c.rows.slice(c.header+1).forEach((r,k)=>{const loc=c.sheet+' · linha '+(c.header+k+2),item=text(r[c.item]),name=text(r[c.nome]);
    if(!r.some(v=>text(v))||/^TOTAL\b|^SUBTOTAL\b/.test(norm(r.find(v=>text(v))))||/^(NOME|COLABORADOR|FUNCIONARIO)$/.test(norm(name))){previousName='';previousMat='';return;}
    if(!item){previousName='';previousMat='';return;}
    if(/^(BONE|COLETE)\b/.test(norm(item))){ignored.push(loc+': '+item);return;}
    if(name){previousName=name;previousMat=c.matricula<0?'':text(r[c.matricula]);}
    const nome=name||(c.fillNames?previousName:''),matricula=c.matricula<0?'':text(r[c.matricula])||(c.fillNames?previousMat:'');
    if(!nome||nome.length<2||nome.length>160||matricula.length>40){errors.push(loc+': confira nome e matrícula.');return;}
    const raw=text(r[c.quantidade]),q=Number(raw.replace(',','.')),size=text(r[c.size]);
    if(!raw||!Number.isInteger(q)||q<0||q>100){errors.push(loc+': quantidade deve ser inteira de 0 a 100.');return;}if(q===0){ignored.push(loc+': quantidade zero');return;}
    lines.push({nome,matricula,item,size,q,key:lineKey(item,size),sheet:c.sheet,loc});
   });
  });
  if(!lines.length)errors.push('Nenhuma peça solicitada encontrada nas abas selecionadas.');if(lines.length>3000)errors.push('O pedido ultrapassa 3.000 linhas de peças.');return {lines,errors,ignored};
 }
 function convertLines(lines,mapping,catalog){
  const people=[],errors=[],byName=new Map(),seen=new Set();
  for(const l of lines){const id=mapping[l.key],key=norm(l.nome)+'|'+norm(l.matricula),duplicate=key+'|'+norm(l.sheet)+'|'+l.key;
   if(!catalog.some(i=>i.id===id)){errors.push(l.loc+': relacione '+l.item+' / '+(l.size||'sem tamanho')+' ao inventário.');continue;}
   if(seen.has(duplicate)){errors.push(l.loc+': peça repetida para o mesmo colaborador; confira a origem.');continue;}seen.add(duplicate);
   let p=byName.get(key);if(!p){p={nome:l.nome,matricula:l.matricula,itens:[],funcao:l.sheet};byName.set(key,p);people.push(p);}else if(p.funcao!==l.sheet){errors.push(l.loc+': colaborador aparece em mais de uma aba; confira nome e matrícula.');continue;}
   const old=p.itens.find(i=>i.inventario_id===id);if(old){errors.push(l.loc+': duas peças foram relacionadas ao mesmo item/tamanho; revise o vínculo.');continue;}
   p.itens.push({grupo:'todos',inventario_id:id,quantidade:l.q});
  }
  if(people.length>200)errors.push('Importe até 200 colaboradores por pedido.');if(people.some(p=>p.itens.length>20))errors.push('Cada colaborador pode ter até 20 peças.');if(new Set(people.flatMap(p=>p.itens.map(i=>i.inventario_id))).size>100)errors.push('O pedido permite até 100 itens distintos.');return {people,errors};
 }
 async function openSmart(opts){
  const {catalog,dialog,esc,apply}=opts;
  const d=dialog('Importar planilha de uniformes','<label>Planilha Excel ou CSV<input type="file" accept=".xlsx,.xls,.csv" data-source></label><div data-smart></div>');
  const area=d.querySelector('[data-smart]'),status=d.querySelector('[data-status]');let configs=[];
  const fail=errors=>{status.textContent=errors.slice(0,8).join(' ')+(errors.length>8?' Mais '+(errors.length-8)+' pendência(s).':'');};
  d.querySelector('[data-source]').onchange=async e=>{try{area.replaceChildren();const file=e.target.files[0];if(!file)return;if(file.size>10*1024*1024||! /\.(xlsx|xls|csv)$/i.test(file.name))throw Error('Use Excel ou CSV de até 10 MB.');status.textContent='Analisando abas e cabeçalhos…';const sheets=await readFile(file);if(!sheets?.length)throw Error('Nenhuma aba encontrada.');configs=sheets.map(s=>analyze(s));render();status.textContent='';}catch(e){status.textContent=e.message;}};
  function render(){
   area.innerHTML='<p>Confira as abas, os tamanhos e a coluna do pedido desejado. Nenhum pedido será enviado nesta etapa.</p><button type="button" class="evo-button" data-wide>Usar formato com um colaborador por linha</button><div data-sheets></div><button type="button" class="evo-button" data-links>Conferir peças e tamanhos</button><div data-links-area></div>';
   area.querySelector('[data-wide]').onclick=()=>{d.close();open(opts);};
   const box=area.querySelector('[data-sheets]');
   configs.forEach((c,n)=>{const el=document.createElement('details');el.className='evo-card';el.innerHTML='<summary>'+esc(c.sheet)+' · '+(c.enabled?'Incluída':'Não incluída')+'</summary><label><input type="checkbox" data-enabled '+(c.enabled?'checked':'')+'> Incluir esta aba</label><label>Linha do cabeçalho<input data-header type="number" min="1" max="100" value="'+(c.header+1)+'"></label><div data-fields></div>';
    box.appendChild(el);const fields=el.querySelector('[data-fields]');
    function controls(){const headers=c.rows[c.header]||[],sel=(key,label)=>'<label>'+label+'<select data-col="'+key+'"><option value="-1">Selecione</option>'+headers.map((h,i)=>'<option value="'+i+'" '+(c[key]===i?'selected':'')+'>'+esc(String.fromCharCode(65+i)+' · '+(h||'Sem título'))+'</option>').join('')+'</select></label>';
     fields.innerHTML='<div class="evo-form-grid">'+sel('nome','Nome do colaborador')+sel('item','Descrição da peça')+sel('size','Tamanho / numeração')+sel('quantidade','Quantidade do pedido')+sel('matricula','Matrícula (opcional)')+'</div><label><input data-fill type="checkbox"> Repetir nome nas linhas seguintes quando estiver vazio</label><p class="evo-sub">'+(c.recognized?'Estrutura reconhecida. Confira especialmente a data da quantidade selecionada.':'Selecione as colunas para reconhecer esta estrutura.')+'</p>';
     fields.querySelectorAll('[data-col]').forEach(s=>s.onchange=()=>{c[s.dataset.col]=Number(s.value);invalidate();});fields.querySelector('[data-fill]').onchange=e=>{c.fillNames=e.target.checked;invalidate();};
    }
    controls();el.querySelector('[data-enabled]').onchange=e=>{c.enabled=e.target.checked;el.querySelector('summary').textContent=c.sheet+' · '+(c.enabled?'Incluída':'Não incluída');invalidate();};el.querySelector('[data-header]').onchange=e=>{const h=Number(e.target.value)-1;if(!Number.isInteger(h)||h<0||h>99){fail(['Informe cabeçalho de 1 a 100.']);return;}const enabled=c.enabled,a=analyze({...sheetsFor(c),rows:c.rows},h);Object.assign(c,a,{enabled});controls();invalidate();};
   });
   area.querySelector('[data-links]').onclick=links;
  }
  function sheetsFor(c){return {name:c.sheet};}
  function invalidate(){area.querySelector('[data-links-area]')?.replaceChildren();status.textContent='';}
  function links(){const parsed=readLines(configs);if(parsed.errors.length){fail(parsed.errors);return;}status.textContent='';const unique=[...new Map(parsed.lines.map(l=>[l.key,l])).values()],box=area.querySelector('[data-links-area]');box.innerHTML='<h3>Relacionar peças ao inventário</h3><p>'+parsed.lines.length+' linhas de peças · '+new Set(parsed.lines.map(l=>norm(l.nome)+'|'+norm(l.matricula))).size+' colaboradores. '+parsed.ignored.length+' linha(s) ignorada(s).</p><div style="max-height:360px;overflow:auto" data-relations></div><button type="button" class="evo-button" data-preview>Ver prévia por colaborador</button><div data-preview-area></div>';
   const rel=box.querySelector('[data-relations]');unique.forEach((l,n)=>{const label=document.createElement('label');label.innerHTML=esc(l.item)+' · '+esc(l.size||'Sem tamanho informado')+'<select data-relation="'+n+'"><option value="">Selecione o item e o tamanho exatos</option>'+catalog.map(i=>'<option value="'+esc(i.id)+'">'+esc(i.nome)+'</option>').join('')+'</select>';rel.appendChild(label);const s=label.querySelector('select'),matches=catalog.filter(i=>norm(i.nome)===norm(l.item+' '+l.size));if(matches.length===1)s.value=matches[0].id;s.onchange=()=>box.querySelector('[data-preview-area]').replaceChildren();});
   box.querySelector('[data-preview]').onclick=()=>{const mapping=Object.fromEntries(unique.map((l,n)=>[l.key,box.querySelector('[data-relation="'+n+'"]').value])),result=convertLines(parsed.lines,mapping,catalog);if(result.errors.length){fail(result.errors);return;}status.textContent='';const review=box.querySelector('[data-preview-area]'),totals=new Map();result.people.forEach(p=>p.itens.forEach(i=>totals.set(i.inventario_id,(totals.get(i.inventario_id)||0)+i.quantidade)));
    review.innerHTML='<h3>Prévia — '+result.people.length+' colaboradores</h3><p>A relação atual do formulário será substituída. Projeto, semestre e observações serão mantidos.</p><div style="max-height:320px;overflow:auto">'+result.people.map(p=>'<details class="evo-row"><summary>'+esc(p.nome)+' · '+esc(p.funcao)+'</summary>'+p.itens.map(i=>'<p>'+esc(catalog.find(c=>c.id===i.inventario_id).nome)+' · Quantidade: '+i.quantidade+'</p>').join('')+'</details>').join('')+'</div><details><summary>Relatório quantitativo por peça e tamanho</summary>'+[...totals].map(([id,q])=>'<p>'+esc(catalog.find(c=>c.id===id).nome)+' · '+q+'</p>').join('')+'</details><button type="button" class="evo-button" data-load>Carregar no pedido</button>';
    review.querySelector('[data-load]').onclick=()=>{apply(result.people);d.close();};
   };
  }
 }
 globalThis.M3UniformImport={convert,analyze,readLines,convertLines,open:openSmart};
})();