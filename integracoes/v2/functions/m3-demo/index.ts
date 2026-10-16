// Deployed only to the isolated laboratory. No production service credential.
const LAB='https://huovujsybpvfttsjylvs.supabase.co';
const PROD='https://ugbmbvqcvthgboucqtcz.supabase.co';
const PUB='sb_publishable_72-eMjM86YAh2dj4YqX5hg_ttdTyqkM';
const LABADMIN='b2000000-0000-4000-8000-000000000001';
const headers=(key:string,token:string)=>({apikey:key,Authorization:'Bearer '+token,'Content-Type':'application/json'});
async function json(url:string,init:RequestInit){const r=await fetch(url,init);if(!r.ok){let code='';try{const d=await r.json();code=(String(d.code||d.error_code||'')+' '+String(d.message||d.msg||'')).slice(0,220);}catch(_){}throw Error(new URL(url).pathname+' '+r.status+' '+code);}return r.json();}
async function allowed(base:string,key:string,token:string){
 const r=await fetch(base+'/auth/v1/user',{headers:headers(key,token)});if(!r.ok)return false;const u=await r.json();
 if(base===LAB&&u.id!==LABADMIN)return false;
 const p=await json(base+'/rest/v1/perfis?select=id,papel,ativo&id=eq.'+encodeURIComponent(u.id),{headers:headers(key,token)});
 return p.length===1&&p[0].papel==='admin'&&p[0].ativo===true;
}
function pdf(){
 const text='DEMONSTRACAO - documento ficticio. Sem valor fiscal ou financeiro.';
 const stream='BT /F1 14 Tf 30 760 Td ('+text+') Tj ET';
 const objects=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>','<< /Length '+stream.length+' >>\nstream\n'+stream+'\nendstream'];
 let body='%PDF-1.4\n';const offsets=[0];objects.forEach((o,i)=>{offsets.push(body.length);body+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});const xref=body.length;
 body+='xref\n0 6\n0000000000 65535 f \n'+offsets.slice(1).map(n=>String(n).padStart(10,'0')+' 00000 n \n').join('')+'trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF';return body;
}
Deno.serve(async req=>{
 const origin=req.headers.get('origin')||'';
 const okOrigin=origin==='https://m3-gestao-rho.vercel.app'||/^https:\/\/m3-gestao-[a-z0-9-]+\.vercel\.app$/.test(origin)||/^http:\/\/localhost:\d+$/.test(origin);
 const cors={'Access-Control-Allow-Origin':okOrigin?origin:'https://m3-gestao-rho.vercel.app','Access-Control-Allow-Headers':'authorization,apikey,content-type','Access-Control-Allow-Methods':'POST,OPTIONS','Vary':'Origin','Cache-Control':'no-store','Content-Type':'application/json'};
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:cors});
 if(req.method!=='POST'||(origin&&!okOrigin))return new Response('{}',{status:403,headers:cors});
 try{
  // Fixed destination prevents accidental operations on the real database.
  if(Deno.env.get('SUPABASE_URL')!==LAB)throw Error('Ambiente inválido');
  const service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const token=(req.headers.get('authorization')||'').replace(/^Bearer /,'');if(!token||token.length>12000)return new Response('{}',{status:401,headers:cors});
  if(!await allowed(PROD,PUB,token)&&!await allowed(LAB,service,token))return new Response(JSON.stringify({error:'Entre com um administrador ativo do M3.'}),{status:403,headers:cors});
  const {acao}=await req.json();if(!['entrar','limpar','recriar'].includes(acao))throw Error('Ação inválida');
  // Generates a test-only session without sending email or copying real passwords.
  async function mint(){
   // Restore the fixed laboratory administrator, never a production profile.
   await json(LAB+'/rest/v1/perfis?id=eq.'+LABADMIN,{method:'PATCH',headers:{...headers(service,service),Prefer:'return=representation'},body:JSON.stringify({papel:'admin',ativo:true,setor:'diretoria',senha_temporaria:false})});
   const generation=await json(LAB+'/rest/v1/rpc/m3_demo_estado',{method:'POST',headers:headers(service,service),body:'{}'});
   const user=await json(LAB+'/auth/v1/admin/users/'+LABADMIN,{headers:headers(service,service)});
   await json(LAB+'/auth/v1/admin/users/'+LABADMIN,{method:'PUT',headers:headers(service,service),body:JSON.stringify({app_metadata:{...(user.app_metadata||{}),demo_generation:generation}})});
   const link=await json(LAB+'/auth/v1/admin/generate_link',{method:'POST',headers:headers(service,service),body:JSON.stringify({type:'magiclink',email:'m3-hml-1@example.invalid'})});
   return json(LAB+'/auth/v1/verify',{method:'POST',headers:headers(service,service),body:JSON.stringify({type:'email',token_hash:link.hashed_token})});
  }
  let session=await mint();
  let resultado=null;
  if(acao==='recriar'){
   const image=new Uint8Array([...atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mP8/x8AAwMCAO+j9S0AAAAASUVORK5CYII=')].map(c=>c.charCodeAt(0)));
   const ref=await fetch(LAB+'/storage/v1/object/m3-solicitacoes/referencias/DEMO-REQ-AVULSO/'+LABADMIN+'/demo-referencia.png',{method:'POST',headers:{...headers(service,service),'Content-Type':'image/png','x-upsert':'true'},body:image});if(!ref.ok)throw Error('Referência de demonstração indisponível');
   for(const [bucket,path] of [['financeiro-documentos','demo/documento-ficticio.pdf'],...[1,2,3,4].map(n=>['m3-documentos','demo/cotacao-'+n+'.pdf'])]){
    const r=await fetch(LAB+'/storage/v1/object/'+bucket+'/'+path,{method:'POST',headers:{...headers(service,service),'Content-Type':'application/pdf','x-upsert':'true'},body:pdf()});if(!r.ok)throw Error('Não foi possível preparar os anexos de demonstração');
   }
  }
  if(acao!=='entrar'){
   resultado=await json(LAB+'/rest/v1/rpc/m3_demo_controlar',{method:'POST',headers:headers(service,session.access_token),body:JSON.stringify({p_acao:acao})});
   const files=await json(LAB+'/rest/v1/rpc/m3_demo_arquivos',{method:'POST',headers:headers(service,session.access_token),body:'{}'});
   for(const bucket of ['m3-documentos','financeiro-documentos','m3-solicitacoes','m3-notas-fiscais','m3-ordens-compra']){
    const prefixes=files.filter((f:{bucket_id:string,name:string})=>f.bucket_id===bucket&&(acao==='limpar'||(!/^demo\/(documento-ficticio|cotacao-[1-4])\.pdf$/.test(f.name)&&f.name!=='referencias/DEMO-REQ-AVULSO/'+LABADMIN+'/demo-referencia.png'))).map((f:{name:string})=>f.name);
    if(prefixes.length)await json(LAB+'/storage/v1/object/'+bucket,{method:'DELETE',headers:headers(service,service),body:JSON.stringify({prefixes})});
   }
   // Revoke refresh sessions of the shared test account. Old access tokens are
   // blocked by the database generation guard until they expire.
   const logout=await fetch(LAB+'/auth/v1/logout?scope=global',{method:'POST',headers:headers(service,session.access_token)});
   if(!logout.ok)throw Error('Não foi possível encerrar as sessões antigas do laboratório');
   session=await mint();
  }
  return new Response(JSON.stringify({session:{access_token:session.access_token,refresh_token:session.refresh_token},resultado}),{headers:cors});
 }catch(err){console.error('Demo operation failed: '+String(err instanceof Error?err.message:'Unknown').slice(0,300));return new Response(JSON.stringify({error:'Não foi possível concluir a operação de demonstração. Tente novamente; confira o resultado antes de repetir.'}),{status:500,headers:cors});}
});

