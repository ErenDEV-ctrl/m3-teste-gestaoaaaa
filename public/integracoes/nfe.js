'use strict';
const {centavos}=typeof module!=='undefined'?require('./regras.cjs'):globalThis.M3Regras;
function extrairNFe(xml,DOMParser) {
  if(typeof xml!=='string'||xml.length>5_000_000||/<!DOCTYPE|<!ENTITY/i.test(xml))throw new Error('XML inválido ou não permitido');
  const doc=new DOMParser().parseFromString(xml,'application/xml');
  if(doc.getElementsByTagName('parsererror').length)throw new Error('XML malformado');
  if(!['NFe','nfeProc'].includes(doc.documentElement?.localName))throw new Error('Documento não é NF-e');
  const ns='http://www.portalfiscal.inf.br/nfe';
  const elementos=(el,n)=>Array.from(el.getElementsByTagNameNS(ns,n));
  const unico=(el,n)=>{const a=elementos(el,n);if(a.length!==1)throw new Error('Campo ausente ou repetido: '+n);return a[0];};
  const campo=(el,n)=>unico(el,n).textContent.trim();
  const inf=unico(doc,'infNFe'),emit=unico(inf,'emit'),ide=unico(inf,'ide');
  const chave=(inf.getAttribute('Id')||'').replace(/^NFe/,'');
  if(!/^\d{44}$/.test(chave))throw new Error('Chave NF-e inválida');
  let soma=0,peso=2;for(let i=42;i>=0;i--){soma+=Number(chave[i])*peso;peso=peso===9?2:peso+1;}const resto=soma%11;
  if(Number(chave[43])!==(resto<2?0:11-resto))throw new Error('Dígito da chave NF-e inválido');
  const decimal=(el,n)=>{const t=campo(el,n);if(!/^\d+(?:\.\d+)?$/.test(t))throw new Error('Número inválido: '+n);const v=Number(t);if(!Number.isFinite(v))throw new Error('Número inválido: '+n);return v;};
  const itens=elementos(inf,'det').map(det=>{const p=unico(det,'prod');const quantidade=decimal(p,'qCom'),valorUnitario=decimal(p,'vUnCom'),valorTotal=decimal(p,'vProd');
    if(quantidade<=0)throw new Error('Quantidade inválida');
    // NF-e unit prices may have more than two decimals: total is the authoritative money amount.
    if(Math.abs(Math.round(quantidade*valorUnitario*100)-centavos(valorTotal))>1)throw new Error('Total do item divergente');
    const ad=elementos(det,'infAdProd');return {id:det.getAttribute('nItem'),codigoFornecedor:campo(p,'cProd'),descricao:campo(p,'xProd'),unidade:campo(p,'uCom'),quantidade,valorUnitario,valorTotal,serie:null,observacoes:ad[0]?.textContent.trim()||''};});
  if(!itens.length||new Set(itens.map(i=>i.id)).size!==itens.length||itens.some(i=>!i.id))throw new Error('Itens ausentes ou duplicados');
  const cnpj=campo(emit,'CNPJ');if(!/^\d{14}$/.test(cnpj))throw new Error('CNPJ inválido');
  return {chave,numero:campo(ide,'nNF'),serieDocumento:campo(ide,'serie'),fornecedor:campo(emit,'xNome'),cnpj,itens,status:'aguardando_conferencia',assinaturaVerificada:false};
}
if(typeof module!=='undefined')module.exports={extrairNFe};else globalThis.M3NFe={extrairNFe};
