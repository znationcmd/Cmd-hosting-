#!/usr/bin/env node
/**
 * Read-only check of actual public Railway service. No credentials or writes.
 * Frontend is served by the original Railway app; V12 live compatibility script is
 * deployed as a public env-backed asset, not the currently unused GitHub HTML/CSS.
 */
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const base='https://cmd-hosting-web-production.up.railway.app';
async function get(route){
 const ctrl=new AbortController(),t=setTimeout(()=>ctrl.abort(),18000);
 try{let last;
  for(let attempt=0;attempt<4;attempt++){
   if(attempt)await new Promise(done=>setTimeout(done,1500*attempt));
   const r=await fetch(base+route,{signal:ctrl.signal,redirect:'follow',
    headers:{'Accept':'text/html,text/javascript,application/json'},cache:'no-store'});
   last={status:r.status,body:await r.text(),type:r.headers.get('content-type')||''};
   if(r.status!==502&&r.status!==503)break;
  }
  return last}
 finally{clearTimeout(t)}
}
const sha=x=>createHash('sha256').update(x).digest('hex').slice(0,16);
let errors=0;
try{
 const index=await get('/');
 console.log('PUBLIC WEBSITE '+index.status+' bytes='+Buffer.byteLength(index.body));
 if(index.status!==200)errors++;
 const [publicJS,expected,shop,expectedShop]=await Promise.all([
  get('/catalog-compat.js?v=20261130-live15'),
  readFile(new URL('../diagnostics/production-catalog-compat-20261130-v15.js',import.meta.url),'utf8'),
  get('/catalog-ui.js?v=20261130-live15'),
  readFile(new URL('../web/public/catalog-ui.js',import.meta.url),'utf8')
 ]);
 for(const [name,actual,wanted] of [['NAVIGATION V15',publicJS,expected],['BOUTIQUE V15',shop,expectedShop]]){
  const match=actual.status===200&&sha(actual.body)===sha(wanted);
  console.log(name+' HTTP '+actual.status+' deployed='+sha(actual.body)+' expected='+sha(wanted)+' exact_match='+match);
  if(!match)errors++;
 }
 for(const [name,ok] of [['menu unique',publicJS.body.includes('__CMD_LIVE_SHOP_V15__')],['ancienne bibliothèque redirigée',publicJS.body.includes("function shop(){page('cmdCatalogSection')}")],['ANOMALIA boutique',shop.body.includes('canonicalShopRecords')],['configuration directe',shop.body.includes('configureFromShop')]]){
  console.log('UI FEATURE '+name+'='+ok);if(!ok)errors++;
 }
 const catalog=await get('/api/catalog');
 let count=0;try{const j=JSON.parse(catalog.body);count=Array.isArray(j.games)?j.games.length:0}catch{}
 console.log('CATALOGUE '+catalog.status+' games='+count);
 if(catalog.status!==200||count<100)errors++;
 if(errors){console.error('CHECK FAILED: '+errors+' issues — frontend not confirmed live.');process.exitCode=2}
 else console.log('SUCCESS: V15 navigation and shop assets match actual Railway public site; game API retained.');
}catch(e){console.error('NETWORK CHECK FAILED: '+e.message);process.exitCode=3}
