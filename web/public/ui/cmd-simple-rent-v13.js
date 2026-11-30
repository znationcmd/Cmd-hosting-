/* V13: single navigation and honest rental availability. */
(()=>{
'use strict';
if(window.__CMD_SIMPLE_RENT_V13__)return;
window.__CMD_SIMPLE_RENT_V13__=true;
const $=id=>document.getElementById(id);
const mk=(tag,text)=>{const e=document.createElement(tag);if(text)e.textContent=text;return e};
const buttons=[
 ['Louer un serveur','cmdCatalogSection'],
 ['Mes serveurs','cmdRenterProfile'],
 ['Mes machines','machines'],
 ['Mon compte','compte'],
 ['Aide','aide']
];
const extra=[['Locations et renouvellements','rentals'],['Brouillons enregistrés','configurations'],['Portefeuille','wallet'],['Administration','admin']];
let pending=false;
function openPage(id){
 if(['cmdIntegratedGames','jeux','cmdGameDecor','cmdGamesDecor'].includes(id))id='cmdCatalogSection';
 const destination=$(id);
 if(!destination)return;
 const original=[...document.querySelectorAll('[data-page]')].find(x=>x.dataset.page===id&&!x.closest('#cmdSimpleNavV13'));
 if(original)original.click();else if(typeof window.show==='function')window.show(id);
 else document.querySelectorAll('.page').forEach(p=>p.classList.toggle('hide',p!==destination));
 $('cmdSimpleDrawerV13')?.removeAttribute('open');
 $('cmdSimpleMenuV13')?.setAttribute('aria-expanded','false');
}
function entry(label,id){
 const b=mk('button',label);b.type='button';b.dataset.cmdSimpleRoute=id;
 b.addEventListener('click',()=>openPage(id));return b;
}
async function status(){
 const info=$('cmdRentStateV13');if(!info)return;
 try{
  const [a,b]=await Promise.all([fetch('/api/auth/me',{credentials:'include',cache:'no-store'}),fetch('/api/status',{credentials:'include',cache:'no-store'})]);
  if(!a.ok||!b.ok)throw Error('État indisponible');
  const account=await a.json(),state=await b.json();
  info.replaceChildren();
  if(!account.user){info.append(mk('p','Connecte-toi pour accéder à ton compte et à tes serveurs.'),entry('Connexion','compte'));return}
  if(state.ordersEnabled!==true){
   info.append(mk('p','Location non ouverte : le service ne confirme pas encore la disponibilité des installations. Aucun paiement ne sera demandé.'),entry('Associer mon PC / mes machines','machines'),entry('Mes serveurs','cmdRenterProfile'));
  }else{
   info.append(mk('p','Vérifie la disponibilité de ton jeu et de ta machine avant toute commande. Les brouillons ne créent pas un serveur.'),entry('Mes serveurs','cmdRenterProfile'));
  }
 }catch{info.textContent='Impossible de vérifier les locations. Aucun serveur ni paiement confirmé.'}
}
function refresh(){
 const main=document.querySelector('main.wrap')||document.querySelector('main');
 if(!main)return;
 if(!$('cmdSimpleNavV13')){
  const bar=mk('nav');bar.id='cmdSimpleNavV13';bar.setAttribute('aria-label','Menu principal CMD Hosting');
  const row=mk('div');row.className='cmd-simple-bar';
  const brand=mk('strong','CMD HOSTING');
  const menu=mk('button','Menu');menu.id='cmdSimpleMenuV13';menu.type='button';menu.setAttribute('aria-expanded','false');
  const drawer=mk('details');drawer.id='cmdSimpleDrawerV13';
  const summary=mk('summary','Navigation');summary.className='cmd-simple-sr';drawer.append(summary);
  const primary=mk('div');primary.className='cmd-simple-links';
  for(const [label,id] of buttons){if($(id))primary.append(entry(label,id))}
  const advanced=mk('details');advanced.id='cmdSimpleAdvancedV13';advanced.append(mk('summary','Plus d’options'));
  for(const [label,id] of extra){if(id==='admin')continue;if($(id))advanced.append(entry(label,id))}
  drawer.append(primary,advanced);row.append(brand,menu);bar.append(row,drawer);
  menu.onclick=()=>{drawer.open=!drawer.open;menu.setAttribute('aria-expanded',String(drawer.open))};
  main.before(bar);
 }
 const adv=$('cmdSimpleAdvancedV13');
 const admin=$('adminTab');
 if(adv&&admin&&!admin.classList.contains('hide')&&!admin.hidden&&$('admin')&&!adv.querySelector('[data-cmd-simple-route="admin"]'))adv.append(entry('Administration','admin'));
 if(adv&&admin&&(admin.hidden||admin.classList.contains('hide')))adv.querySelector('[data-cmd-simple-route="admin"]')?.remove();
 // Original controls stay intact for their event handlers; no removal of user data.
 for(const id of ['cmdSidebar','cmdPrimary','cmdOriginalNav','nav','cmdMenu','cmdNav','cmdTopbar','cmdHeader','menu']){
  const node=$(id);if(node&&!node.contains($('cmdSimpleNavV13'))&&!node.contains(main))node.dataset.cmdSimpleLegacy='1';
 }
 for(const node of document.querySelectorAll('header.top')){
  if(!node.contains($('cmdSimpleNavV13'))&&!node.contains(main))node.dataset.cmdSimpleLegacy='1';
 }
 // Retire the duplicate HD browser, retain server-specific settings and files.
 const obsolete=new Set(['jeux et decors hd','jeux & decors hd','jeux et configurations','bibliotheque hd','jeux et decors']);
 for(const root of document.querySelectorAll('#cmdSidebar,#cmdPrimary,#cmdOriginalNav,#nav')){
  for(const node of root.querySelectorAll('button,a')){
   const label=String(node.textContent||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/[^a-zA-Z0-9& ]/g,' ').replace(/\s+/g,' ').trim().toLowerCase();
   if(obsolete.has(label)||node.dataset.page==='cmdIntegratedGames')node.dataset.cmdSimpleLegacy='1';
  }
 }
 if(location.hash==='#cmdIntegratedGames'||location.hash==='#cmdGameDecor'||location.hash==='#cmdGamesDecor'){
  if($('cmdCatalogSection'))openPage('cmdCatalogSection');
 }
 const order=$('commande');
 if(order&&!$('cmdRentStateV13')){
  const panel=mk('div');panel.id='cmdRentStateV13';panel.className='cmd-simple-state';panel.setAttribute('role','status');
  panel.textContent='Vérification de la disponibilité…';order.prepend(panel);
  const heading=order.querySelector('h2');if(heading)heading.textContent='Louer un serveur';
  const form=$('orderform');if(form){const submit=form.querySelector('button[type="submit"]');if(submit)submit.textContent='Enregistrer un brouillon (sans location)'}
  status();
 }
}
function schedule(){if(pending)return;pending=true;requestAnimationFrame(()=>{pending=false;refresh()})}
function init(){
 const css=mk('style');css.textContent='#cmdSimpleNavV13{display:block;position:sticky;top:0;z-index:10000;background:#10213a;border-bottom:1px solid #6176ac;padding:12px;color:#fff}html body [data-cmd-simple-legacy="1"]{display:none!important}.cmd-simple-bar{display:flex;align-items:center;justify-content:space-between;gap:12px}.cmd-simple-links,#cmdSimpleAdvancedV13{display:grid;gap:8px;margin-top:8px}#cmdSimpleNavV13 button,#cmdRentStateV13 button{width:100%;min-height:44px;padding:10px 12px;border:1px solid #738fcb;border-radius:8px;background:#233f68;color:white;font:600 14px system-ui;text-align:left}#cmdSimpleMenuV13{width:auto!important}#cmdSimpleDrawerV13{max-height:70vh;overflow:auto}#cmdSimpleDrawerV13:not([open])>*:not(summary){display:none!important}.cmd-simple-sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}#cmdSimpleAdvancedV13:not([open])>button{display:none!important}#cmdRentStateV13{padding:14px;margin-bottom:16px;border:1px solid #738fcb;border-radius:10px;background:#142b45}#cmdRentStateV13 button{margin:4px 0}';document.head.append(css);
 refresh();new MutationObserver(schedule).observe(document.body,{childList:true,subtree:true,attributes:true,attributeFilter:['class','hidden']});
 window.addEventListener('hashchange',()=>{if(location.hash==='#commande')status()});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();
