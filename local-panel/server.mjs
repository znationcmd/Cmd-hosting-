#!/usr/bin/env node
/**
 * CMD Hosting • Fichiers des vrais serveurs (autonome, sans Railway).
 * Node 22+; zero NPM dependency. Standalone host-side file service.
 * A registered game server exposes its own on-disk installation, never a demo tree.
 * Localhost only by default. Do NOT port-forward HTTP to the public Internet.
 */
import http from 'node:http';
import {spawn} from 'node:child_process';
import {PROFILES,knownProfile,profileChecks,prepareProfile} from './game-profiles.mjs';
import {lifetimeRegistry,GAME_SUGGESTIONS} from './persistent-profiles.mjs';
import {acquireGameLock,gameProcessesRunning,releaseGameLock} from './exclusive-game-lock.mjs';
import {togglePalworldModSettings} from './palworld-mod-settings.mjs';
import {listSteamPalworldMods,importSteamPalworldMod} from './palworld-steam-library.mjs';
import {randomBytes,timingSafeEqual} from 'node:crypto';
import {readFile,readdir,writeFile,rename,mkdir,lstat,realpath,copyFile,open,stat} from 'node:fs/promises';
import {createReadStream} from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {fileURLToPath} from 'node:url';
const HERE=path.dirname(fileURLToPath(import.meta.url));
const stateDir=path.resolve(process.env.CMD_FILES_STATE_DIR||path.join(os.homedir(),'.cmdhosting','files-panel'));
const defaultServersRoot=process.env.CMD_SERVERS_ROOT||(
 process.platform==='win32'?path.join(process.env.SystemDrive||'C:','CMD-Servers'):path.join(os.homedir(),'CMD-Servers'));
const installRoot=path.resolve(defaultServersRoot);
const manifestPath=path.join(stateDir,'servers.json');
const keyFile=path.join(stateDir,'access-token.txt');
const lifetime=lifetimeRegistry({file:path.join(stateDir,'persistent-game-profiles.json')});
const listenHost=process.env.CMD_FILES_LISTEN_HOST||'127.0.0.1';
const lanInstallEnabled=listenHost==='0.0.0.0'&&process.env.CMD_FILES_LAN_INSTALL==='1';
const port=Number(process.env.CMD_FILES_PORT||8788);
const DAYZ_SCRIPT=path.resolve(HERE,'..','scripts','Installer-DayZ-PC-1-clic.ps1');
let dayzSetup={state:'idle',startedAt:null,finishedAt:null,exitCode:null};
const mapRegistry=JSON.parse(await readFile(path.join(HERE,'map-catalog.json'),'utf8'));
const mapCatalogue=mapRegistry.games;
const localInstallJobs=new Map();
const localInstaller=path.resolve(HERE,'..','scripts','Installer-CMDGame-Local.ps1');
const localInstallGames=Object.freeze({
 dayz:{auto:true,maps:['chernarusplus','livonia','sakhal','nasdara','namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux','the-moon']},
 'ark-asa':{auto:true,maps:['the-island','the-center','scorched-earth','aberration','extinction','ragnarok','valguero','astraeos','lost-colony','dragontopia','community']},
 'arma-reforger':{auto:true,maps:['everon-conflict','everon-gm','arland-gm','kolguyev-gm','everon-north-conflict','community']},
 '7dtd':{auto:true,maps:['navezgane','random-world']},
 palworld:{auto:true,maps:['existing-world']},
 'ark-ase':{auto:false,maps:[]},'arma-3':{auto:false,maps:[]},
 satisfactory:{auto:false,maps:[]},'conan-exiles':{auto:false,maps:[]}
});
const profileSessions=new Map();
const profileManagerPaths=new Map([
 ['dayz',path.resolve(HERE,'..','dayz-worlds','manager.mjs')],
 ['ark-asa',path.resolve(HERE,'..','asa-astraeos','manager.mjs')]
]);
function activeSession(){
 for(const [id,item] of profileSessions)if(item.state==='démarrage'||item.state==='processus-actif')return {id,...item};
 return null;
}
async function gameProfileStatus(){
 const checked=await profileChecks(),active=activeSession();
 return checked.map(p=>({...p,
  localOnly:true,startedByThisPanel:active?.id===p.id,
  processState:profileSessions.get(p.id)?.state||'arrêté',
  processId:profileSessions.get(p.id)?.pid||null,
  // A running launcher is NOT proof the actual game is reachable from the Internet.
  publiclyReachableVerified:false}));
}
const locallyRequested=req=>{
 const ip=req.socket.remoteAddress||'';
 return ip==='127.0.0.1'||ip==='::1'||ip==='::ffff:127.0.0.1';
};
// Called only after the existing bearer-token and origin checks.
// Never expose install commands to Internet clients, forwarded headers or other networks.
function privateIPv4(value){
 const ip=String(value||'').replace(/^::ffff:/i,'');
 const octets=ip.split('.');
 if(octets.length!==4||octets.some(x=>!/^\d{1,3}$/.test(x)||Number(x)>255))return null;
 const n=octets.map(Number);
 if(!(n[0]===10||n[0]===192&&n[1]===168||n[0]===172&&n[1]>=16&&n[1]<=31))return null;
 return n.reduce((a,b)=>(a*256+b)>>>0,0);
}
function samePrivateNetwork(remote,interfaces){
 const ip=privateIPv4(remote);if(ip===null)return false;
 return Object.values(interfaces).flat().some(info=>{
  if(!info||info.internal||info.family!=='IPv4')return false;
  const host=privateIPv4(info.address);
  const bytes=String(info.netmask||'').split('.');
  if(host===null||bytes.length!==4||bytes.some(x=>!/^\d{1,3}$/.test(x)||Number(x)>255))return false;
  const mask=bytes.reduce((a,b)=>(a*256+Number(b))>>>0,0);
  return mask!==0&&(ip&mask)===(host&mask);
 });
}
const mayInstallFromRequest=req=>process.platform==='win32'&&(locallyRequested(req)||(lanInstallEnabled&&!req.headers.forwarded&&!req.headers['x-forwarded-for']&&samePrivateNetwork(req.socket.remoteAddress,os.networkInterfaces())));
function localNetworkAddresses(){
 if(listenHost==='127.0.0.1'||listenHost==='::1')return [];
 const found=[];
 for(const items of Object.values(os.networkInterfaces())){
  for(const info of items||[]){
   if(info.internal||info.family!=='IPv4')continue;
   const addr=info.address;
   // Display private LAN addresses only, never publish public network interfaces.
   if(!(/^10\\./.test(addr)||/^192\\.168\\./.test(addr)||/^172\\.(1[6-9]|2[0-9]|3[01])\\./.test(addr)))continue;
   found.push('http://'+addr+':'+port);
  }
 }
 return [...new Set(found)];
}
async function dayzSetupStatus(){
 let installerAvailable=false;
 try{installerAvailable=(await stat(DAYZ_SCRIPT)).isFile()}catch{}
 const gameDir=path.join(installRoot,'cmd-dayz-personnel','dayz');
 let exeFound=false,manifestFound=false;
 try{exeFound=(await stat(path.join(gameDir,'DayZServer_x64.exe'))).isFile()}catch{}
 try{manifestFound=(await stat(path.join(gameDir,'steamapps','appmanifest_223350.acf'))).isFile()}catch{}
 return {allowed:process.platform==='win32',installerAvailable,installRoot,gameDir,
  filesPresent:exeFound&&manifestFound,realGameFilesOnly:true,...dayzSetup};
}

const MAX_TEXT=2*1024*1024,MAX_UPLOAD=25*1024*1024;
const TEXT=/\.(?:cfg|json|xml|ini|txt|c|conf|config|yaml|yml|properties|log|rpt|adm|lua|toml|bat|ps1|md|csv)$/i;
const SECURE=/^(?:\.env(?:\..*)?|auth\.json|credentials?\.(?:json|txt)|access-token\.txt|machine-token\.dpapi)$/i;
const profiles={
 dayz:{name:'DayZ PC',landmark:'DayZServer_x64.exe',configs:['serverDZ.cfg','mpmissions'],maps:'mission'},
 'ark-asa':{name:'ARK Survival Ascended',landmark:'ShooterGame/Binaries/Win64/ArkAscendedServer.exe',configs:['ShooterGame/Saved/Config/WindowsServer/Game.ini','ShooterGame/Saved/Config/WindowsServer/GameUserSettings.ini']},
 'ark-ase':{name:'ARK Survival Evolved',landmark:'ShooterGame/Binaries/Win64/ShooterGameServer.exe',configs:['ShooterGame/Saved/Config/WindowsServer/Game.ini','ShooterGame/Saved/Config/WindowsServer/GameUserSettings.ini']},
 'arma-reforger':{name:'Arma Reforger',landmark:'ArmaReforgerServer.exe',configs:['config.json']},
 'arma-3':{name:'Arma 3',landmark:'arma3server_x64.exe',configs:['server.cfg','basic.cfg','mpmissions']},
 '7dtd':{name:'7 Days to Die',landmark:'7DaysToDieServer.exe',configs:['serverconfig.xml']},
 palworld:{name:'Palworld',landmark:'PalServer.exe',configs:['Pal/Saved/Config/WindowsServer/PalWorldSettings.ini','Mods/PalModSettings.ini','Mods/Workshop']},
 fs25:{name:'Farming Simulator 25',landmark:'dedicatedServer.exe',configs:['dedicatedServer.xml','mods','serverProfile/mods']},
 satisfactory:{name:'Satisfactory',landmark:'FactoryServer.exe',configs:['FactoryGame/Saved/Config/WindowsServer/Game.ini']},
 anomalia:{name:'ANOMALIA’Z PRIGIMALIA',landmark:'AnomaliaServer.exe',configs:[]}
};
function bad(code,message){const err=new Error(message);err.status=code;return err}
function validId(input){return typeof input==='string'&&/^[A-Za-z0-9][A-Za-z0-9_-]{1,63}$/.test(input)}
function normRel(v,{root=false}={}){
 if(root&&(v===undefined||v===null||v===''))return '';
 if(typeof v!=='string'||v.length>700||v.includes('\0')||v.startsWith('/')||v.startsWith('\\')||/^[a-z]:/i.test(v))throw bad(400,'Chemin invalide');
 const parts=v.replaceAll('\\','/').split('/');
 if(parts.some(x=>!x||x==='.'||x==='..'||x.includes(':')))throw bad(400,'Chemin hors du serveur interdit');
 if(parts.some(x=>SECURE.test(x)))throw bad(403,'Fichier de connexion protégé');
 return parts.join('/');
}
function within(root,child){
 const rel=path.relative(root,child);
 return rel===''||(!rel.startsWith('..'+path.sep)&&rel!=='..'&&!path.isAbsolute(rel));
}
async function pathChecked(root,rel,{exists=true,dir=false}={}){
 const rootEntry=await lstat(root);
 if(rootEntry.isSymbolicLink())throw bad(403,'Racine liée non autorisée');
 const realRoot=await realpath(root);
 const parts=rel?rel.split('/'):[];
 let current=realRoot;
 for(let i=0;i<parts.length;i++){
  current=path.join(current,parts[i]);
  if(!within(realRoot,current))throw bad(403,'Sortie du serveur interdite');
  let entry;
  try{entry=await lstat(current)}catch(e){if(e.code==='ENOENT'&&!exists&&i===parts.length-1)return current;throw e}
  if(entry.isSymbolicLink())throw bad(403,'Lien symbolique interdit');
  if(i<parts.length-1&&!entry.isDirectory())throw bad(400,'Parent non dossier');
 }
 if(dir&&!(await lstat(current)).isDirectory())throw bad(400,'Ce n’est pas un dossier');
 return current;
}
async function config(){
 try {
  const v=JSON.parse(await readFile(manifestPath,'utf8'));
  if(!Array.isArray(v.servers)||v.servers.length>500)throw Error('Manifest incompatible');
  return v;
 }catch(e){if(e.code==='ENOENT')return {schema:'cmd-hosting/file-panel-v1',servers:[]};throw e}
}
async function saveManifest(doc){
 await mkdir(stateDir,{recursive:true,mode:0o700});
 const tmp=manifestPath+'.'+process.pid+'.tmp';
 await writeFile(tmp,JSON.stringify(doc,null,2)+'\n',{flag:'wx',mode:0o600});
 await rename(tmp,manifestPath);
}
function isGameDir(name){return Object.hasOwn(profiles,name)}
async function discover(){
 const found=[],seen=new Set();
 async function inspect(folder,depth){
  let entries;try{entries=await readdir(folder,{withFileTypes:true})}catch{return}
  for(const p of entries){
   if(!p.isDirectory()||p.isSymbolicLink()||p.name.startsWith('.'))continue;
   const candidate=path.join(folder,p.name);
   for(const [game,spec] of Object.entries(profiles)){
    if(game==='anomalia')continue; // no verified ANOMALIA dedicated server published
    try{
     const exe=await pathChecked(candidate,normRel(spec.landmark));
     if((await lstat(exe)).isFile()){
      const key=path.resolve(candidate).toLowerCase();
      if(!seen.has(key)){seen.add(key);found.push({id:'detected-'+found.length,game,name:spec.name+' · '+p.name,root:candidate,detected:true});}
     }
    }catch{/*not an installation*/}
   }
   if(depth>0)await inspect(candidate,depth-1);
  }
 }
 await inspect(installRoot,2);
 return found;
}
async function instances(){
 const manual=(await config()).servers;
 const detected=await discover();
 const saved=(await lifetime.list()).filter(p=>p.directory).map(p=>({
  id:p.id,game:p.gameKey,name:p.name,root:p.directory,detected:false,
  persistentProfile:true,gameName:p.gameName,map:p.map,slots:p.slots
 }));
 const known=new Set([...manual,...saved].map(x=>path.resolve(x.root).toLowerCase()));
 return [...manual.map(x=>({...x,detected:false})),...saved,
  ...detected.filter(x=>!known.has(path.resolve(x.root).toLowerCase()))];
}
async function selected(id){
 const item=(await instances()).find(x=>x.id===id);
 if(!item)throw bad(404,'Serveur non enregistré');
 if(!within(installRoot,path.resolve(item.root)))throw bad(403,'Installation hors du dossier autorisé');
 // Windows realpath may canonicalize 8.3 short-directory names; compare canonical
 // roots, not the original spelling, while rejecting junction escapes.
 const actualRoot=await realpath(item.root);
 const actualInstallRoot=await realpath(installRoot);
 if(!within(actualInstallRoot,actualRoot)||actualRoot===actualInstallRoot)
  throw bad(403,'Racine réelle du serveur hors du disque autorisé');
 const st=await lstat(item.root);
 if(!st.isDirectory()||st.isSymbolicLink())throw bad(400,'Dossier indisponible');
 await pathChecked(item.root,'',{dir:true});
 return item;
}
async function listed(){
 const all=await instances();
 return Promise.all(all.map(async x=>{
  const spec=profiles[x.game];
  const expected=spec?.landmark||'';
  let installed=false;
  if(expected)try{const p=await pathChecked(x.root,normRel(expected));installed=(await lstat(p)).isFile()}catch{}
  const configs=[];
  for(const rel of spec?.configs||[])try{await pathChecked(x.root,normRel(rel));configs.push(rel)}catch{}
  return {id:x.id,game:x.game,name:x.name,root:x.root,installed,detected:x.detected,
   configFiles:configs,expectedBinary:expected,kind:spec?'verified-adapter':'custom-directory',
   note:installed?'Binaire du serveur détecté. Démarrage et connexion non vérifiés.':'Fichiers officiels non vérifiés. Aucun serveur actif revendiqué.'};
 }));
}
function reply(res,status,data){const body=JSON.stringify(data);res.writeHead(status,{'content-type':'application/json; charset=utf-8','cache-control':'no-store','x-content-type-options':'nosniff'});res.end(body)}
async function body(req,limit=MAX_TEXT+10000){
 const chunks=[];let len=0;for await(const chunk of req){len+=chunk.length;if(len>limit)throw bad(413,'Fichier trop volumineux');chunks.push(chunk)}
 return Buffer.concat(chunks);
}
async function jsonBody(req,limit){try{return JSON.parse((await body(req,limit)).toString('utf8'))}catch(e){if(e.status)throw e;throw bad(400,'JSON invalide')}}
async function backUp(instance,rel,file){
 const safe=normRel(rel);
 const dest=path.join(stateDir,'backups',instance.id,...safe.split('/'));
 await mkdir(path.dirname(dest),{recursive:true,mode:0o700});
 const stamp=new Date().toISOString().replace(/[:.]/g,'-');
 await copyFile(file,dest+'.'+stamp+'.bak');
}
async function atomicSave(instance,rel,content,{create=false}={}){
 if(!TEXT.test(rel))throw bad(400,'Edition limitée aux fichiers texte de configuration');
 const target=await pathChecked(instance.root,rel,{exists:!create});
 const dir=path.dirname(target);
 if(!create){const before=await lstat(target);if(!before.isFile()||before.size>MAX_TEXT)throw bad(400,'Fichier binaire ou trop volumineux');await backUp(instance,rel,target)}
 else {try{await lstat(target);throw bad(409,'Le fichier existe déjà')}catch(e){if(e.status)throw e;if(e.code!=='ENOENT')throw e}}
 const tmp=target+'.cmdhosting-'+process.pid+'-'+randomBytes(4).toString('hex')+'.tmp';
 try{await writeFile(tmp,content,{mode:0o600,flag:'wx'});await rename(tmp,target)}finally{
  try{const {unlink}=await import('node:fs/promises');await unlink(tmp)}catch{}
 }
}
const workshopSources=Object.freeze({
 dayz:{name:'Steam Workshop DayZ PC',url:'https://steamcommunity.com/app/221100/workshop/'},
 'ark-asa':{name:'CurseForge ARK Survival Ascended',url:'https://www.curseforge.com/ark-survival-ascended/mods'},
 'ark-ase':{name:'Steam Workshop ARK Survival Evolved',url:'https://steamcommunity.com/app/346110/workshop/'},
 'arma-reforger':{name:'Arma Reforger Workshop',url:'https://reforger.armaplatform.com/workshop'},
 palworld:{name:'Steam Workshop Palworld',url:'https://steamcommunity.com/app/1623730/workshop/'},
 fs25:{name:'ModHub officiel GIANTS Farming Simulator 25',url:'https://www.farming-simulator.com/mods.php?lang=fr&title=fs2025&platform=pc'}
});
async function profileModView(id){
 const known=knownProfile(id);
 const personal=known?null:(await lifetime.list()).find(x=>x.id===id);
 if(!known&&!personal)throw bad(404,'Profil introuvable.');
 const game=known?.game||personal.gameKey;
 let mods=[],map=known?.map||personal?.map||'';
 if(known){
  const manifestFile=path.resolve(HERE,'..',known.game==='dayz'?'dayz-worlds':'asa-astraeos','manifest.json');
  const raw=JSON.parse(await readFile(manifestFile,'utf8'));
  const snapshot=known.game==='dayz'?raw.profiles.find(x=>x.id===id):raw;
  if(!snapshot)throw bad(404,'Profil de mods introuvable.');
  mods=(snapshot.mods||[]).map(m=>({
   name:m.name,sourceId:m.workshopId||m.curseForgeId||null,
   enabled:m.enabled!==false,installedVerified:false,
   state:'prévu — installation à vérifier'
  }));
 }
 // ZIPs found in the REAL linked FS25 server directory, never pretend enabled by GIANTS.
 if(game==='fs25'&&personal?.directory){
  const base=path.resolve(personal.directory);
  if(within(installRoot,base)&&base!==installRoot){
   for(const rel of ['mods','serverProfile/mods']){
    try{
     const dir=await pathChecked(base,rel,{dir:true});
     for(const ent of (await readdir(dir,{withFileTypes:true})).slice(0,400)){
      if(!ent.isFile()||!/^FS25_[A-Za-z0-9._-]+\.zip$/i.test(ent.name))continue;
      const entry=await lstat(path.join(dir,ent.name));
      mods.push({name:ent.name,sourceId:null,installedVerified:entry.size>0,
       activeVerified:false,state:'ZIP sur disque — activation GIANTS non vérifiée'});
     }
    }catch{}
   }
  }
 }
 return {id,game,map,mods,workshop:workshopSources[game]||null,
  filesInstalledNotAssumed:game!=='fs25',source:game==='fs25'?'ZIP réellement présents sur le disque local':'manifest local sur le PC',
  note:mods.length?(game==='fs25'?'ZIP détectés sur disque, activation en jeu non vérifiée.':'Liste demandée : aucune installation de mod affirmée sans contrôle disque.'):
  'Les mods disponibles dépendent des fichiers du serveur installé et des conditions du jeu.'};
}
async function action(req,res,url){
 const route=url.pathname,method=req.method;
 if(route==='/api/status'&&method==='GET')return reply(res,200,{name:'CMD Hosting Fichiers',mode:'local-host',railway:false,defaultRoot:installRoot,bind:listenHost,pcOnline:true,lanEnabled:listenHost==='0.0.0.0',lanAddresses:localNetworkAddresses(),remoteInternetEnabled:false,phoneRequiresSameWifi:true,phoneInstallEnabled:lanInstallEnabled&&process.platform==='win32',gameServerInstalledNotImplied:true});
 if(route==='/api/worker/setup'&&method==='POST'){
  if(!locallyRequested(req)||process.platform!=='win32')throw bad(403,'Association depuis le PC Windows hôte uniquement.');
  const data=await jsonBody(req,1024);
  if(data.confirmed!==true)throw bad(400,'Confirme l’association de ce PC.');
  const file=path.resolve(HERE,'..','scripts','Setup-CMDHostingWorker.ps1');
  if(!(await stat(file)).isFile())throw bad(503,'Installateur absent.');
  const script=String.raw`Start-Process -FilePath powershell.exe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$env:CMD_HOSTING_SETUP_FILE+'"'))`;
  const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-Command',script],{env:{...process.env,CMD_HOSTING_SETUP_FILE:file},windowsHide:true,stdio:'ignore'});
  await new Promise((resolve,reject)=>{child.once('error',reject);child.once('exit',code=>code===0?resolve():reject(bad(500,'Impossible d’ouvrir l’installateur Windows.')))});
  return reply(res,202,{opened:true,pairedVerified:false,note:'Termine l’association dans la fenêtre Windows. Ne partage jamais tes identifiants Steam.'});
 }
 if(route==='/api/servers'&&method==='GET')return reply(res,200,{servers:await listed(),catalogueNote:'Tous les jeux avec des fichiers sur un hôte peuvent être enregistrés; aucune arborescence fictive.'});
 if(route==='/api/profile/workshop'&&method==='GET')return reply(res,200,await profileModView(url.searchParams.get('id')));
 if(route==='/api/library/maps'&&method==='GET'){
  const game=String(url.searchParams.get('game')||'').trim();
  const q=String(url.searchParams.get('q')||'').trim().normalize('NFC').toLowerCase().slice(0,120);
  const kind=String(url.searchParams.get('kind')||'').trim();
  const normalize=s=>s.normalize('NFC').toLowerCase();
  const rows=Object.entries(mapCatalogue).filter(([k])=>!game||k===game)
   .flatMap(([gameKey,maps])=>maps.filter(m=>(!kind||m.kind===kind)&&(!q||normalize(m.name).includes(q))).map(m=>({...m,gameKey,source:mapRegistry.sources?.[gameKey]||null})));
  return reply(res,200,{total:rows.length,maps:rows,inventoryVerified:false,installationVerified:false});
 }
 if(route==='/api/library/catalogue'&&method==='GET'){
  return reply(res,200,{suggestions:GAME_SUGGESTIONS.map(g=>({...g,maps:mapCatalogue[g.key]||[],mapSource:mapRegistry.sources?.[g.key]||null,mapOptions:mapRegistry.options?.[g.key]||null})),freeGameName:true,serverSoftwareMayBeUnavailable:true,
   note:'Choisis un jeu ou saisis le nom de n’importe quel jeu du catalogue. Profil sans échéance ; logiciel serveur officiel nécessaire pour jouer.'});
 }
 if(route==='/api/library/profiles'&&method==='GET'){
  const saved=await lifetime.rentalView(),available=await listed();
  return reply(res,200,{profiles:saved.map(p=>({...p,linkedFilesAvailable:available.some(x=>x.id===p.id),
   gameInstalledVerified:available.some(x=>x.id===p.id&&x.installed),runningVerified:false,
   dayzStartAllowed:p.gameKey==='dayz'&&available.some(x=>x.id===p.id&&x.installed)&&mayInstallFromRequest(req),
   launchState:p.gameKey==='dayz'?profileSessions.get(p.id)||null:null,
   installer:localInstallGames[p.gameKey]||null,expectedDirectory:localInstallGames[p.gameKey]?path.join(installRoot,p.id,p.gameKey):null,installJob:localInstallJobs.get(p.id)||null,localInstallAllowed:mayInstallFromRequest(req)})),
   oneGameRunningAtATime:true,autoDelete:false,expiryDays:null,
   rentalPeriodsDays:[3,30,90,365],rentalExpiryAction:'suspend-without-deletion',dataRetention:'until-owner-explicit-deletion',billingConnected:false,
   serverCreatedDoesNotMeanInstalled:true});
 }
 if(route==='/api/library/profiles/export'&&method==='GET')return reply(res,200,await lifetime.snapshot());
 if(route==='/api/library/profiles'&&method==='POST'){
  const data=await jsonBody(req,4096),created=await lifetime.create(data);
  return reply(res,201,{created:true,profile:created,gameInstalled:false,
   note:'Profil conservé sans date de suppression. Location de 30 jours en attente de paiement vérifié ; aucun serveur activé automatiquement.'});
 }
 if(route==='/api/library/profiles'&&method==='PATCH'){
  const data=await jsonBody(req,4096);
  if(!validId(data.id))throw bad(400,'Identifiant de profil invalide.');
  const updated=await lifetime.modify(data.id,data);
  return reply(res,200,{updated:true,profile:updated});
 }
 if(route==='/api/library/profiles/install'&&method==='POST'){
  if(!mayInstallFromRequest(req))throw bad(403,'Installation autorisée sur le PC hôte ou depuis le réseau Wi-Fi privé explicitement autorisé.');
  const data=await jsonBody(req,2048);
  if(!validId(data.id)||data.confirmed!==true||data.publisherTermsAccepted!==true)throw bad(400,'Confirme le téléchargement et les conditions éditeurs.');
  const profile=(await lifetime.list()).find(p=>p.id===data.id);
  if(!profile)throw bad(404,'Profil inconnu.');
  const spec=localInstallGames[profile.gameKey];
  if(!spec)throw bad(422,'Installateur officiel non intégré pour ce jeu.');
  if(profile.directory)throw bad(409,'Dossier déjà associé : ne pas réinstaller.');
  if(!Number.isInteger(profile.slots)||profile.slots<4||profile.slots>100||profile.slots%2)throw bad(400,'Choisis 4 à 100 slots, de deux en deux.');
  if(!['pc','crossplay'].includes(profile.platform))throw bad(422,'Fournisseur console agréé requis.');
  if(profile.gameKey==='7dtd'&&profile.platform==='crossplay'&&profile.slots>8)throw bad(422,'7DTD crossplay : maximum 8 slots.');
  const selectedMoon=profile.gameKey==='dayz'&&String(profile.map||'').trim().toLowerCase()==='the moon';
  const mapId=String(data.mapId||(selectedMoon?'the-moon':spec.maps[0])||'');
  const catalogueMap=(mapCatalogue[profile.gameKey]||[]).find(m=>m.name.toLowerCase()===String(profile.map||'').trim().toLowerCase());
  if(catalogueMap?.kind==='announced')throw bad(422,'Carte annoncée : disponibilité éditeur à confirmer avant installation.');
  if(spec.auto&&!spec.maps.includes(mapId))throw bad(422,'Sélectionne une carte officiellement intégrée.');
  if([...localInstallJobs.values()].some(j=>j.state==='installation')||activeSession()||gameProcessesRunning())throw bad(409,'Un serveur ou une installation est déjà actif.');
  try{
   if(!(await stat(localInstaller)).isFile())throw bad(503,'Installateur Windows absent de cette version de CMD Hosting.');
  }catch(e){
   if(e.code==='ENOENT')throw bad(503,'Installateur Windows absent de cette version de CMD Hosting.');
   throw e;
  }
  const directory=path.join(installRoot,profile.id,profile.gameKey);
  const existingDirectory=await lstat(directory).catch(e=>{if(e.code!=='ENOENT')throw e;return null});
  if(existingDirectory){
   const conflict=()=>bad(409,'Dossier existant avec fichiers ou lien : associe une installation complète sans écraser ses fichiers.');
   if(!existingDirectory.isDirectory()||existingDirectory.isSymbolicLink())throw conflict();
   if(await realpath(directory)!==path.join(await realpath(installRoot),profile.id,profile.gameKey))throw conflict();
   const entries=await readdir(directory,{withFileTypes:true});
   const emptySteamApps=entries.length===1&&entries[0].name==='steamapps'&&entries[0].isDirectory()&&!entries[0].isSymbolicLink()
    &&(await readdir(path.join(directory,'steamapps'))).length===0;
   if(entries.length&&!emptySteamApps)throw conflict();
  }
  const args=['-NoProfile','-ExecutionPolicy','Bypass','-File',localInstaller,'-GameKey',profile.gameKey,'-ServerId',profile.id,'-InstallRoot',installRoot,'-Slots',String(profile.slots),'-Platform',profile.platform,'-AcceptPublisherTerms'];
  if(spec.auto)args.push('-MapId',mapId,'-Start');
  const steamUser=String(data.steamUser||'').trim();
  if(steamUser&&!/^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$/.test(steamUser))throw bad(400,'Nom de compte Steam invalide.');
  if(profile.gameKey==='dayz'&&(!steamUser||steamUser.toLowerCase()==='anonymous'))throw bad(400,'Steam refuse DayZ en mode anonyme : compte Steam disposant du jeu requis.');
  if(steamUser)args.push('-SteamUser',steamUser);
  const modIds=Array.isArray(data.modIds)?[...new Set(data.modIds)]:[];
  const validMod=profile.gameKey==='arma-reforger'?/^[0-9a-f]{16}$/i:['ark-asa','dayz'].includes(profile.gameKey)?/^[1-9]\d{0,12}$/:null;
  if(modIds.length>100||modIds.some(id=>typeof id!=='string'||!validMod||!validMod.test(id)))throw bad(400,'Identifiants de mods non valides pour ce jeu.');
  if(profile.gameKey==='dayz'&&(modIds.length||['namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux','the-moon'].includes(mapId))&&!steamUser)throw bad(400,'Compte Steam DayZ requis pour Workshop.');
  if(modIds.length)args.push('-ModIdList',modIds.join(','));
  if(mapId==='community'){
   const v=String(data.customMapValue||'');
   const valid=profile.gameKey==='arma-reforger'?/^\{[a-f0-9]{16}\}Missions\/[a-z0-9_./ -]+\.conf$/i:/^[a-z0-9_]{2,100}$/i;
   if(!modIds.length||!valid.test(v)||v.includes('..'))throw bad(400,'Nom de lancement et IDs des mods requis.');
   args.push('-CustomMapValue',v);
  }
  if(['sakhal','nasdara','lost-colony','astraeos','dragontopia'].includes(mapId)){
   if(data.publisherEntitlementApproved!==true)throw bad(400,'Confirme les droits nécessaires pour cette carte.');
   args.push('-PublisherEntitlementApproved');
  }
  const phases={preflight:'Vérification des ressources et dossiers',steamcmd:'Préparation de SteamCMD','disk-space':'Espace disque insuffisant sur le disque des installations','steam-install-failed':'SteamCMD a refusé la connexion ou interrompu le téléchargement','steam-incomplete':'SteamCMD n’a pas livré le serveur dédié','game-download':'Connexion Steam et téléchargement du jeu (voir la fenêtre SteamCMD)',workshop:'Téléchargement de la carte et des mods Workshop',configuration:'Configuration du serveur',startup:'Démarrage du processus de jeu','runtime-verified':'Processus de jeu détecté','moon-mission-unavailable':'Mission The Moon introuvable ou ambiguë dans le Workshop et sur le GitHub du créateur'};
  const job={state:'installation',stage:phases.preflight,at:new Date().toISOString()};
  localInstallJobs.set(profile.id,job);
  const child=spawn('powershell.exe',args,{cwd:path.dirname(localInstaller),windowsHide:false,stdio:['inherit','pipe','pipe']});
  // Only accept known phase identifiers, never expose arbitrary installer output or credentials.
  let pending='';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data',chunk=>{
   pending+=chunk;
   const lines=pending.split(/\r?\n/);pending=lines.pop().slice(-1024);
   for(const line of lines){const match=/^CMD_LOCAL_STAGE:([a-z-]+)$/.exec(line.trim());if(match&&Object.hasOwn(phases,match[1]))job.stage=phases[match[1]];}
  });
  child.stderr.resume();
  let spawnFailed=false;
  child.once('error',e=>{
   spawnFailed=true;
   const error=e.code==='ENOENT'?'Windows PowerShell ou le dossier de l’installateur est introuvable.':e.message;
   localInstallJobs.set(profile.id,{state:'erreur',stage:job.stage,error});
  });
  child.once('close',async code=>{
   if(spawnFailed)return;
   try{
    const startupFailed=code!==0&&job.stage===phases.startup;
    if(code!==0&&job.stage===phases['disk-space'])throw Error('Libère de la place sur le disque affiché dans Dossier prévu ou relance CMD Hosting avec CMD_SERVERS_ROOT sur un disque disposant de suffisamment d’espace.');
    if(code!==0&&job.stage===phases['steam-install-failed'])throw Error('Vérifie le compte propriétaire du jeu et valide Steam Guard dans la fenêtre SteamCMD si demandé. Un dossier vide peut être réutilisé.');
    if(code!==0&&job.stage===phases['steam-incomplete'])throw Error('Exécutable du serveur dédié absent. Consulte Espace disque et le journal SteamCMD dans tools/steamcmd/logs.');
    if(code!==0&&!startupFailed)throw Error('Installation interrompue (code '+code+'). Vérifie la dernière étape et la fenêtre SteamCMD. Les fichiers sont conservés.');
    const receipt=JSON.parse(await readFile(path.join(directory,'cmdhosting-steam-validation.json'),'utf8'));
    if(receipt.steamValidated!==true)throw Error('Validation Steam manquante.');
    await lifetime.link(profile.id,directory);
    if(startupFailed)throw Error('Fichiers validés et associés. Le démarrage a échoué (code '+code+').');
    localInstallJobs.set(profile.id,{state:spec.auto?'processus démarré selon le rapport local':'fichiers installés ; configuration requise',networkVerified:false});
   }catch(e){localInstallJobs.set(profile.id,{state:'erreur',stage:job.stage,error:e.message});}
  });
  return reply(res,202,{requested:true,state:'installation',autoStart:spec.auto,networkVerified:false});
 }
 if(route==='/api/library/profiles/start'&&method==='POST'){
  if(!mayInstallFromRequest(req))throw bad(403,'Démarrage autorisé sur le PC hôte ou depuis le Wi-Fi privé autorisé.');
  const data=await jsonBody(req,2048);
  if(!validId(data.id))throw bad(400,'Identifiant de profil invalide.');
  const profile=(await lifetime.list()).find(p=>p.id===data.id);
  if(!profile)throw bad(404,'Profil inconnu.');
  if(profile.gameKey!=='dayz'||!profile.directory)throw bad(409,'Associe d’abord une installation DayZ existante.');
  const directory=await pathChecked(profile.directory,'',{dir:true}).catch(e=>{
   if(e.code==='ENOENT')throw bad(409,'Le dossier DayZ associé est introuvable.');
   throw e;
  });
  if(!within(await realpath(installRoot),directory))throw bad(403,'Dossier réel hors de CMD-Servers.');
  let executable,modIds=[];
  try{
   executable=await pathChecked(directory,'DayZServer_x64.exe');
   if(!(await lstat(executable)).isFile())throw bad(409,'Exécutable DayZ absent.');
   const cfg=await readFile(await pathChecked(directory,'serverDZ.cfg'),'utf8');
   const mission=/\btemplate\s*=\s*"([a-z0-9_.-]+)"/i.exec(cfg)?.[1];
   if(!mission||mission==='.'||mission==='..')throw bad(409,'La mission DayZ configurée est introuvable.');
   await pathChecked(directory,'mpmissions/'+mission+'/init.c');
   await pathChecked(directory,'mpmissions/'+mission+'/db/types.xml');
   try{
    const workshop=JSON.parse(await readFile(await pathChecked(directory,'cmdhosting-workshop.json'),'utf8'));
    if(workshop.schema!=='cmd-hosting/dayz-workshop-v1'||workshop.serverId!==profile.id||
     !Array.isArray(workshop.modIds)||workshop.modIds.length>100||
     workshop.modIds.some(id=>typeof id!=='string'||!/^[1-9]\d{0,12}$/.test(id)))
     throw bad(409,'La configuration Workshop de ce profil est invalide.');
    modIds=workshop.modIds;
   }catch(e){if(e.code!=='ENOENT')throw e;}
   if(mission.toLowerCase()==='dayzoffline.lux'&&
    !['1559212036','2545327648','3371742728'].every(id=>modIds.includes(id)))
    throw bad(409,'Lux Redux requiert la carte et ses dépendances Workshop dans la configuration de ce serveur.');
   for(const id of modIds){
    if(!(await stat(path.join(directory,'@CMD_'+id,'addons'))).isDirectory())
     throw bad(409,'Dossier addons Workshop absent.');
   }
  }catch(e){
   if(e.code==='ENOENT')throw bad(409,'Installation DayZ incomplète. Vérifie l’exécutable, la mission et les mods Workshop.');
   if(e instanceof SyntaxError)throw bad(409,'La configuration Workshop de ce profil est illisible.');
   throw e;
  }
  if(activeSession()||[...localInstallJobs.values()].some(j=>j.state==='installation'))
   throw bad(409,'Un serveur ou une installation est déjà actif.');
  profileSessions.set(profile.id,{state:'démarrage'});
  let locked=false;
  try{
   await acquireGameLock('dayz');
   locked=true;
   const args=['-config=serverDZ.cfg','-port=2302','-profiles=profiles','-dologs','-adminlog','-netlog'];
   if(modIds.length)args.push('-mod='+modIds.map(id=>'@CMD_'+id).join(';'));
   const child=spawn(executable,args,{cwd:directory,stdio:'ignore',windowsHide:false});
   const finish=async (state,error)=>{
    try{await releaseGameLock()}catch(e){console.error(e.message)}
    profileSessions.set(profile.id,{state,error});
   };
   child.once('exit',code=>void finish(code===0?'arrêté':'erreur',code===0?undefined:'DayZ s’est arrêté (code '+code+').'));
   await new Promise((resolve,reject)=>{child.once('spawn',resolve);child.once('error',reject);});
   profileSessions.set(profile.id,{state:'processus-actif',pid:child.pid});
   return reply(res,202,{requested:true,gameRunningVerified:false,publiclyReachableVerified:false});
  }catch(e){
   if(locked)await releaseGameLock();
   profileSessions.set(profile.id,{state:'erreur',error:e.code==='ENOENT'?'Exécutable DayZ introuvable au lancement.':e.message});
   throw bad(409,profileSessions.get(profile.id).error);
  }
 }
 if(route==='/api/library/profiles/rental'&&method==='POST'){
  const data=await jsonBody(req,2048);
  if(!validId(data.id))throw bad(400,'Profil de location invalide.');
  const periodDays=Number(data.periodDays);
  if(![3,30,90,365].includes(periodDays))throw bad(400,'Durée autorisée : 3, 30, 90 ou 365 jours.');
  const updated=await lifetime.configurePeriod(data.id,periodDays);
  return reply(res,200,{updated:true,profile:updated,paymentCaptured:false,
   autoDelete:false,expiredAction:'suspend',renewalRequiresVerifiedPayment:true,
   note:'Durée enregistrée. Aucun paiement encaissé ni serveur activé. À expiration, fichiers, cartes, mods et sauvegardes conservés.'});
 }
 if(route==='/api/library/profiles/link'&&method==='POST'){
  if(!locallyRequested(req))throw bad(403,'Association de dossiers réels autorisée depuis le PC hôte uniquement.');
  const data=await jsonBody(req,4096);
  if(!validId(data.id)||typeof data.directory!=='string'||data.directory.length>800)
   throw bad(400,'Dossier invalide.');
  const profile=(await lifetime.list()).find(p=>p.id===data.id);
  if(!profile)throw bad(404,'Profil inconnu.');
  if(localInstallJobs.get(profile.id)?.state==='installation')throw bad(409,'Installation en cours : les fichiers seront associés automatiquement après validation.');
  const physical=path.resolve(data.directory);
  if(!within(installRoot,physical)||physical===installRoot)
   throw bad(403,'Choisis un dossier de serveur sous CMD-Servers.');
  try{
   await pathChecked(physical,'',{dir:true});
   const canonical=await realpath(physical),root=await realpath(installRoot);
   if(!within(root,canonical)||canonical===root)throw bad(403,'Dossier réel hors de CMD-Servers.');
  }catch(e){if(e.code==='ENOENT')throw bad(404,'Dossier introuvable : '+physical+'. Termine le téléchargement du jeu avant de l’associer.');throw e}
  if(localInstallGames[profile.gameKey]){
   const spec=profiles[profile.gameKey];
   if(spec?.landmark){
    try{if(!(await lstat(await pathChecked(physical,normRel(spec.landmark)))).isFile())throw bad(409,'Exécutable du jeu absent.');}
    catch(e){if(e.code==='ENOENT')throw bad(409,'Installation incomplète : exécutable du jeu absent.');throw e}
   }
   if(path.resolve(installRoot,profile.id,profile.gameKey).toLowerCase()===physical.toLowerCase()){
    try{const receipt=JSON.parse(await readFile(await pathChecked(physical,'cmdhosting-steam-validation.json'),'utf8'));if(receipt.steamValidated!==true)throw Error('not validated');}
    catch{throw bad(409,'Installation CMD Hosting non validée par SteamCMD. Termine le téléchargement avant association.');}
   }
  }
  const existing=(await lifetime.list()).filter(p=>p.directory&&p.id!==data.id);
  if(existing.some(p=>path.resolve(p.directory).toLowerCase()===physical.toLowerCase()))
   throw bad(409,'Ce dossier appartient déjà à un autre serveur : chaque monde doit avoir ses sauvegardes séparées.');
  const linked=await lifetime.link(data.id,physical);
  return reply(res,200,{linked:true,profile:linked,note:'Dossier réel associé, démarrage non déclenché.'});
 }
 if(route==='/api/library/profiles'&&method==='DELETE'){
  const data=await jsonBody(req,2048);
  if(!validId(data.id)||typeof data.confirmName!=='string')throw bad(400,'Confirmation de suppression invalide.');
  const result=await lifetime.remove(data.id,data.confirmName);
  return reply(res,200,{...result,note:'Suppression demandée par le propriétaire : les fichiers et les sauvegardes restent sur le disque.'});
 }
 if(route==='/api/profiles'&&method==='GET'){
  return reply(res,200,{profiles:await gameProfileStatus(),localBrowser:locallyRequested(req),
   oneGameAtATime:true,railway:false,activeProfile:activeSession()?.id||null,
   notice:'Un profil enregistré n’est pas un serveur installé ni joignable. Le démarrage exige les exécutables et mods officiels sur cette machine.'});
 }
 if(route==='/api/profiles/prepare'&&method==='POST'){
  if(!locallyRequested(req)||process.platform!=='win32')
   throw bad(403,'Préparation de serveurs autorisée depuis le PC Windows hôte uniquement.');
  const data=await jsonBody(req,2048);
  if(data?.confirmLocal!==true||!knownProfile(data?.id))throw bad(400,'Profil inconnu ou préparation locale non confirmée.');
  const output=await prepareProfile(data.id);
  return reply(res,200,{prepared:true,profile:data.id,output,
   gameInstalled:false,note:'Configurations créées ou conservées ; téléchargement du jeu et connexion restent séparés.'});
 }
 if(route==='/api/profiles/start'&&method==='POST'){
  if(!locallyRequested(req)||process.platform!=='win32')
   throw bad(403,'Démarrage réservé au PC hôte. Depuis un téléphone, seul l’état est consultable.');
  const data=await jsonBody(req,2048);
  const profile=knownProfile(data?.id);
  if(data?.confirmLocal!==true||!profile)throw bad(400,'Sélectionne et confirme un profil autorisé.');
  if(activeSession())throw bad(409,'Un serveur CMD est déjà lancé dans ce panneau ; un seul à la fois.');
  if(gameProcessesRunning())throw bad(409,'DayZ ou ARK fonctionne déjà sur Windows. Arrête-le normalement avant de changer de serveur.');
  const found=(await profileChecks()).find(x=>x.id===profile.id);
  if(!found?.ready)throw bad(409,'Fichiers ou mods non prêts : '+(found?.blockers?.slice(0,4).join(' ; ')||'installation manquante'));
  const executable=profileManagerPaths.get(profile.game);
  if(!(await stat(executable)).isFile())throw bad(503,'Gestionnaire officiel absent du paquet Windows.');
  profileSessions.set(profile.id,{state:'démarrage',pid:null,at:new Date().toISOString()});
  try{
   const args=[executable,'start',...(profile.game==='dayz'?[profile.id]:[])];
   const child=spawn(process.execPath,args,{cwd:path.dirname(executable),stdio:'inherit',windowsHide:false,env:process.env});
   child.once('error',err=>{profileSessions.set(profile.id,{state:'erreur',error:err.code||'spawn failed',pid:null})});
   child.once('exit',(code,signal)=>{profileSessions.set(profile.id,{state:code===0?'arrêté':'erreur',
     exitCode:code,signal,pid:null,endedAt:new Date().toISOString()})});
   profileSessions.set(profile.id,{state:'processus-actif',pid:child.pid||null,at:new Date().toISOString()});
   return reply(res,202,{requested:true,profile:profile.id,
    state:'lancement demandé',localWindows:true,gameRunningVerified:false,publiclyReachableVerified:false,
    note:'Le programme natif effectue encore ses propres contrôles. Vérifier son journal Windows et la connexion en jeu.'});
  }catch(error){
   profileSessions.set(profile.id,{state:'erreur',error:String(error.code||'launch failed')});
   throw bad(500,'Impossible de lancer le gestionnaire Windows. Consulter le terminal local.');
  }
 }

 if(route==='/api/install/dayz'&&method==='GET'){
  return reply(res,200,{...await dayzSetupStatus(),localBrowserRequired:true,localBrowser:locallyRequested(req),note:'Création DayZ PC : fichiers officiels installés sur CE Windows seulement.'});
 }
 if(route==='/api/install/dayz'&&method==='POST'){
  // Owner-initiated installation requires physical approval on this Windows workstation.
  // Never accept an install request across the local network or from a remote visitor.
  if(!locallyRequested(req))throw bad(403,'Installation autorisée uniquement depuis le navigateur du PC hôte (127.0.0.1).');
  if(process.platform!=='win32')throw bad(422,'Le programme de création DayZ est réservé à Windows.');
  const request=await jsonBody(req,2048);
  if(request?.confirmed!==true||request?.publisherTermsAccepted!==true)
   throw bad(400,'Confirme l’installation des fichiers officiels et les conditions des éditeurs.');
  const steamUser=String(request.steamUser||'').trim();
  if(steamUser.toLowerCase()==='anonymous'||!/^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$/.test(steamUser))throw bad(400,'Compte Steam disposant de DayZ requis.');
  const slots=request.slots??4;
  if(!Number.isInteger(slots)||slots<4||slots>100||slots%2!==0)throw bad(400,'Slots DayZ : 4, 6, 8… jusqu’à 100.');
  const status=await dayzSetupStatus();
  if(!status.installerAvailable)throw bad(503,'Installateur DayZ absent du paquet Windows. Extrais le ZIP complet.');
  if(dayzSetup.state==='starting'||dayzSetup.state==='running')throw bad(409,'Une installation DayZ est déjà en cours sur ce PC.');
  if(status.filesPresent)throw bad(409,'DayZ existe déjà dans CMD-Servers. Clique Actualiser pour voir ton serveur.');
  dayzSetup={state:'starting',startedAt:new Date().toISOString(),finishedAt:null,exitCode:null};
  try{
   const child=spawn('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',DAYZ_SCRIPT,'-InstallRoot',installRoot,'-Slots',String(slots),'-SteamUser',steamUser,'-NoStartPrompt','-StartAfterInstall'],{
    cwd:path.dirname(DAYZ_SCRIPT),windowsHide:false,stdio:'inherit',detached:false
   });
   child.once('error',error=>{
    dayzSetup={...dayzSetup,state:'error',finishedAt:new Date().toISOString(),error:'Impossible d’ouvrir PowerShell : '+error.code};
   });
   child.once('exit',(code)=>{
    dayzSetup={...dayzSetup,state:code===0?'finished':'error',exitCode:code,finishedAt:new Date().toISOString()};
   });
   // No remote shell, arbitrary command, path, executable or game ID supplied by callers.
   dayzSetup.state='running';
   return reply(res,202,{ok:true,state:'running',slots,message:'Confirme sur le PC hôte : installation officielle, '+slots+' slots, puis démarrage réel. La connexion publique reste à vérifier.'});
  }catch(e){
   dayzSetup={...dayzSetup,state:'error',finishedAt:new Date().toISOString()};
   throw bad(500,'Impossible de lancer le programme DayZ local.');
  }
 }

 if(route==='/api/register'&&method==='POST'){
  const {game,name,root}=await jsonBody(req);
  if(typeof game!=='string'||game.length>120||typeof name!=='string'||name.length>150||typeof root!=='string'||root.length>800)
   throw bad(400,'Serveur invalide');
  const physical=path.resolve(root);
  if(!within(installRoot,physical)||physical===installRoot)throw bad(403,'Sélectionne un dossier de jeu sous CMD-Servers');
  await pathChecked(physical,'',{dir:true});
  const manifest=await config();
  if(manifest.servers.some(x=>path.resolve(x.root).toLowerCase()===physical.toLowerCase()))throw bad(409,'Serveur déjà associé');
  const id='server-'+randomBytes(6).toString('hex');
  manifest.servers.push({id,game:game.trim().toLowerCase(),name:name.trim(),root:physical});
  await saveManifest(manifest);
  return reply(res,201,{ok:true,id});
 }
 const id=url.searchParams.get('id');if(!validId(id))throw bad(400,'Identifiant de serveur invalide');
 const instance=await selected(id);
 const rel=normRel(url.searchParams.get('path'),{root:true});
 if(route==='/api/palworld/workshop'&&method==='GET'){
  if(instance.game!=='palworld')throw bad(422,'Choisis un vrai serveur Palworld.');
  const workshop='Mods/Workshop',settings='Mods/PalModSettings.ini';
  let entries=[],active=[],enabledGlobal=false;
  try{
   const cfg=await readFile(await pathChecked(instance.root,settings),'utf8');
   enabledGlobal=/^\s*bGlobalEnableMod\s*=\s*true\s*$/mi.test(cfg);
   active=[...cfg.matchAll(/^\s*ActiveModList\s*=\s*([^\r\n#;]+)/gmi)].map(m=>m[1].trim());
  }catch(e){if(e.code!=='ENOENT')throw e}
  try{
   const folder=await pathChecked(instance.root,workshop,{dir:true});
   const packages=await readdir(folder,{withFileTypes:true});
   for(const item of packages.slice(0,250)){
    if(!item.isDirectory()||item.isSymbolicLink()||SECURE.test(item.name))continue;
    try{
     const info=await pathChecked(instance.root,workshop+'/'+item.name+'/Info.json');
     const details=await lstat(info);
     if(!details.isFile()||details.size>32768)continue;
     const data=JSON.parse(await readFile(info,'utf8'));
     const name=typeof data.PackageName==='string'?data.PackageName:'';
     if(!/^[A-Za-z0-9_.-]{1,100}$/.test(name))continue;
     const compatible=Array.isArray(data.InstallRules)&&data.InstallRules.some(rule=>rule?.IsServer===true);
     entries.push({folder:item.name,packageName:name,serverCompatible:compatible,
      enabled:enabledGlobal&&active.includes(name),exists:true});
    }catch{/* No fake mods from absent/broken manifests */}
   }
  }catch(e){if(e.code!=='ENOENT')throw e}
  return reply(res,200,{game:'palworld',installedMods:entries,activePackageNames:active,
   enabledGlobal,workshop:'https://steamcommunity.com/app/1623730/workshop/',
   publisherGuide:'https://docs.palworldgame.com/settings-and-operation/mod/',
   note:'Seuls les vrais dossiers Mods/Workshop/Info.json sont affichés. Windows dédié requis pour les mods serveur.'});
 }
 if(route==='/api/palworld/steam-library'&&method==='GET'){
  if(instance.game!=='palworld')throw bad(422,'Choisis ton serveur Palworld.');
  const library=await listSteamPalworldMods();
  return reply(res,200,{game:'palworld',...library,
   windowsServerModsOnly:true,installedNotImplied:true,downloadNotPerformed:true});
 }
 if(route==='/api/palworld/import'&&method==='POST'){
  if(instance.game!=='palworld')throw bad(422,'Choisis ton serveur Palworld.');
  const data=await jsonBody(req,4096);
  if(data.confirmStopped!==true)throw bad(400,'Arrête le serveur avant l’import et confirme.');
  if(typeof data.workshopId!=='string'||!/^[1-9][0-9]{0,19}$/.test(data.workshopId))
   throw bad(400,'Identifiant Steam Workshop invalide');
  if(process.platform!=='win32')throw bad(422,'Import des mods serveur Palworld réservé à Windows.');
  const binary=await pathChecked(instance.root,'PalServer.exe');
  if(!(await lstat(binary)).isFile())throw bad(409,'Fichiers PalServer.exe absents');
  if(gameProcessesRunning())throw bad(409,'Un serveur dédié est en cours d’exécution sur ce PC.');
  // Never create a fake PalServer installation. Only create Workshop under genuine Mods/.
  await pathChecked(instance.root,'Mods',{dir:true});
  try{await pathChecked(instance.root,'Mods/Workshop',{dir:true})}
  catch(e){
   if(e.code!=='ENOENT')throw e;
   await mkdir(path.join(instance.root,'Mods','Workshop'));
  }
  let imported;
  try{imported=await importSteamPalworldMod({workshopId:data.workshopId,serverRoot:instance.root})}
  catch(e){throw bad(409,e.message)}
  return reply(res,201,{ok:true,...imported,source:'local_subscribed_steam_workshop',
   backupOfWorldNotCreated:true,serverRunningVerified:false,gameStarted:false});
 }
 if(route==='/api/palworld/workshop'&&method==='POST'){
  if(instance.game!=='palworld')throw bad(422,'Choisis un véritable serveur Palworld.');
  const data=await jsonBody(req,4096);
  if(data.confirmStopped!==true)throw bad(400,'Arrête le serveur et confirme avant de modifier les mods.');
  if(typeof data.packageName!=='string'||!/^[A-Za-z0-9_.-]{1,100}$/.test(data.packageName)||typeof data.enabled!=='boolean')
   throw bad(400,'PackageName ou activation invalide.');
  if(process.platform!=='win32')throw bad(422,'Les mods serveur Palworld Steam Workshop sont pris en charge sur Windows uniquement.');
  const executable=await pathChecked(instance.root,'PalServer.exe');
  if(!(await lstat(executable)).isFile())throw bad(409,'PalServer.exe absent.');
  if(gameProcessesRunning())throw bad(409,'Un serveur dédié est actif sur ce PC. Arrête-le avant de modifier les mods.');
  let found=0,compatible=false;
  const root=await pathChecked(instance.root,'Mods/Workshop',{dir:true});
  for(const entry of (await readdir(root,{withFileTypes:true})).slice(0,500)){
   if(!entry.isDirectory()||entry.isSymbolicLink()||!/^[A-Za-z0-9_.-]{1,150}$/.test(entry.name))continue;
   try{
    const info=await pathChecked(instance.root,'Mods/Workshop/'+entry.name+'/Info.json');
    const statInfo=await lstat(info);if(!statInfo.isFile()||statInfo.size>32768)continue;
    const parsed=JSON.parse(await readFile(info,'utf8'));
    if(parsed.PackageName!==data.packageName)continue;
    found++;if(Array.isArray(parsed.InstallRules)&&parsed.InstallRules.some(rule=>rule?.IsServer===true))compatible=true;
   }catch(e){if(e.status===403)throw e}
  }
  if(found!==1)throw bad(409,found?'PackageName dupliqué : corrige les dossiers Workshop.':'Mod absent : importe son dossier Workshop avec Info.json.');
  if(data.enabled&&!compatible)throw bad(422,'Ce mod ne déclare pas IsServer=true : activation sur serveur refusée.');
  const settingsPath='Mods/PalModSettings.ini';
  let old;
  try{old=await readFile(await pathChecked(instance.root,settingsPath),'utf8')}
  catch(e){if(e.code==='ENOENT')throw bad(409,'Démarre PalServer une première fois pour générer PalModSettings.ini, puis arrête-le.');throw e}
  let result;
  try{result=togglePalworldModSettings(old,data.packageName,data.enabled)}
  catch(e){throw bad(409,e.message)}
  if(result.changed)await atomicSave(instance,settingsPath,result.content);
  return reply(res,200,{ok:true,packageName:data.packageName,enabled:data.enabled,
   activePackageNames:result.activePackageNames,backupCreated:result.changed,
   configUpdated:result.changed,restartRequired:true,gameStarted:false,loadedVerified:false,
   note:'PalModSettings.ini mis à jour. Seul un redémarrage réel du serveur Windows et la vérification des journaux confirment le chargement.'});
 }
 if(route==='/api/files'&&method==='GET'){
  const folder=await pathChecked(instance.root,rel,{dir:true});
  const entries=await readdir(folder,{withFileTypes:true}),files=[];
  for(const ent of entries.slice(0,1500)){
   if(ent.isSymbolicLink()||SECURE.test(ent.name))continue;
   const full=path.join(folder,ent.name);let st;try{st=await lstat(full)}catch{continue}
   files.push({name:ent.name,path:[rel,ent.name].filter(Boolean).join('/'),type:st.isDirectory()?'folder':st.isFile()?'file':'other',bytes:st.isFile()?st.size:null,editable:st.isFile()&&TEXT.test(ent.name)&&st.size<=MAX_TEXT,modified:st.mtime.toISOString()});
  }
  files.sort((a,b)=>(a.type===b.type?a.name.localeCompare(b.name,'fr'):a.type==='folder'?-1:1));
  return reply(res,200,{id,path:rel,files,truncated:entries.length>1500,realFiles:true});
 }
 if(route==='/api/file'&&method==='GET'){
  if(!rel)throw bad(400,'Fichier manquant');
  const target=await pathChecked(instance.root,rel);
  const st=await lstat(target);
  if(!st.isFile())throw bad(400,'Pas un fichier');
  const download=url.searchParams.get('download')==='1';
  if(download){
   res.writeHead(200,{'content-type':'application/octet-stream','content-disposition':'attachment; filename="'+path.basename(target).replace(/[^\w.-]/g,'_')+'"','content-length':st.size,'cache-control':'no-store','x-content-type-options':'nosniff'});
   createReadStream(target).pipe(res);return;
  }
  if(!TEXT.test(rel)||st.size>MAX_TEXT)throw bad(415,'Ce fichier est binaire ou trop volumineux : téléchargement seulement');
  return reply(res,200,{path:rel,content:await readFile(target,'utf8'),bytes:st.size});
 }
 if(route==='/api/file'&&method==='PUT'){
  if(!rel)throw bad(400,'Nom de fichier manquant');
  const data=await jsonBody(req);
  if(typeof data.content!=='string'||Buffer.byteLength(data.content)>MAX_TEXT||data.confirmStopped!==true)
   throw bad(400,'Arrête d’abord le serveur et confirme avant de modifier la configuration');
  await atomicSave(instance,rel,data.content,{create:data.create===true});
  return reply(res,200,{ok:true,path:rel,backup:true});
 }
 if(route==='/api/upload'&&method==='POST'){
  if(!rel)throw bad(400,'Nom de fichier manquant');
  const target=await pathChecked(instance.root,rel,{exists:false});
  // Don't overwrite or execute server binaries over the browser.
  if(!TEXT.test(rel)||!(req.headers['content-type']||'').startsWith('application/octet-stream'))throw bad(415,'Import limité aux nouveaux fichiers texte de configuration');
  const payload=await body(req,MAX_UPLOAD);
  if(payload.length>MAX_TEXT)throw bad(413,'Configuration trop volumineuse');
  await atomicSave(instance,rel,payload,{create:true});
  return reply(res,201,{ok:true,path:rel});
 }
 if(route==='/api/slots'&&(method==='GET'||method==='POST')){
  if(instance.game!=='dayz')throw bad(422,'Réglage direct des slots disponible pour DayZ PC.');
  const cfg=await pathChecked(instance.root,'serverDZ.cfg');
  const original=await readFile(cfg,'utf8');
  const rx=/^([ \t]*maxPlayers[ \t]*=[ \t]*)\d+([ \t]*;)/gim;
  const found=[...original.matchAll(rx)];
  if(found.length>1||(!found.length&&/\bmaxPlayers\s*=/i.test(original)))throw bad(409,'Configuration maxPlayers ambiguë.');
  const current=found.length?Number(/\d+/.exec(found[0][0])[0]):null;
  if(method==='GET')return reply(res,200,{slots:current,min:4,max:100,step:2,restartRequired:true});
  if(!locallyRequested(req))throw bad(403,'Modification autorisée depuis le PC hôte.');
  const data=await jsonBody(req,2048);
  if(!Number.isInteger(data.slots)||data.slots<4||data.slots>100||data.slots%2!==0)throw bad(400,'Slots : 4, 6, 8… jusqu’à 100.');
  if(data.confirmStopped!==true||gameProcessesRunning())throw bad(409,'Arrête les serveurs dédiés avant le changement.');
  const updated=found.length?original.replace(rx,(_,a,b)=>a+data.slots+b):'maxPlayers = '+data.slots+';\n'+original;
  await atomicSave(instance,'serverDZ.cfg',updated);
  return reply(res,200,{ok:true,slots:data.slots,backup:true,restartRequired:true});
 }
 if(route==='/api/maps'&&method==='GET'){
  if(instance.game!=='dayz')return reply(res,200,{mode:'config-only',maps:[],note:'Ouvre les fichiers de configuration pour ce jeu; aucune carte fictive.'});
  let folders=[];try{folders=await readdir(await pathChecked(instance.root,'mpmissions',{dir:true}),{withFileTypes:true})}catch{}
  const choices=[];
  for(const entry of folders.filter(x=>x.isDirectory()&&!x.isSymbolicLink())){
   const n=entry.name;if(!/^[A-Za-z0-9_-]{1,64}\.[A-Za-z0-9_-]{1,64}$/.test(n))continue;
   const relMission='mpmissions/'+n;
   try{await pathChecked(instance.root,relMission+'/init.c');await pathChecked(instance.root,relMission+'/db/types.xml');
    choices.push({id:n,label:n,installed:true});
   }catch{}
  }
  let active=null;
  try{const cfg=await readFile(await pathChecked(instance.root,'serverDZ.cfg'),'utf8');active=/template\s*=\s*"([^"]+)"/i.exec(cfg)?.[1]||null}catch{}
  return reply(res,200,{mode:'dayz-mission',maps:choices,active,note:'Seules les missions réellement installées apparaissent.'});
 }
 if(route==='/api/maps'&&method==='POST'){
  if(instance.game!=='dayz')throw bad(422,'Changement de mission disponible uniquement pour DayZ');
  const data=await jsonBody(req);
  if(data.confirmStopped!==true)throw bad(400,'Confirme que le serveur DayZ est arrêté');
  if(typeof data.map!=='string'||!/^[A-Za-z0-9_-]{1,64}\.[A-Za-z0-9_-]{1,64}$/.test(data.map))throw bad(400,'Carte invalide');
  const mapDir='mpmissions/'+data.map;
  await pathChecked(instance.root,mapDir+'/init.c');
  await pathChecked(instance.root,mapDir+'/db/types.xml');
  const configPath=await pathChecked(instance.root,'serverDZ.cfg');
  const original=await readFile(configPath,'utf8');
  const rx=/template\s*=\s*"([^"]+)"\s*;/gi;
  const found=[...original.matchAll(rx)];
  if(found.length!==1)throw bad(409,'Configuration DayZ ambiguë : modifie serverDZ.cfg manuellement');
  const updated=original.replace(rx,'template = "'+data.map+'";');
  await atomicSave(instance,'serverDZ.cfg',updated);
  return reply(res,200,{ok:true,selected:data.map,backup:true,restartRequired:true,gameStarted:false});
 }
 throw bad(404,'Fonction introuvable');
}
async function start(){
 if(!Number.isInteger(port)||port<1024||port>65535)throw Error('Port invalide');
 await mkdir(stateDir,{recursive:true,mode:0o700});
 let token;
 try{token=(await readFile(keyFile,'utf8')).trim()}catch(e){if(e.code!=='ENOENT')throw e;token=randomBytes(32).toString('hex');await writeFile(keyFile,token+'\n',{flag:'wx',mode:0o600})}
 if(token.length<32)throw Error('Jeton administrateur invalide');
 const server=http.createServer(async(req,res)=>{
  try{
   const url=new URL(req.url||'/', 'http://localhost');
   res.setHeader('x-content-type-options','nosniff');
   res.setHeader('referrer-policy','no-referrer');
   res.setHeader('content-security-policy',"default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
   if(url.pathname==='/'&&req.method==='GET'){
    const html=await readFile(path.join(HERE,'index.html'));
    res.writeHead(200,{'content-type':'text/html; charset=utf-8','cache-control':'no-store'});return res.end(html);
   }
   if(url.pathname==='/style.css'&&req.method==='GET'){
    const css=await readFile(path.join(HERE,'style.css'));
    res.writeHead(200,{'content-type':'text/css; charset=utf-8','cache-control':'no-store'});return res.end(css);
   }
   if(url.pathname==='/profile-unified.js'&&req.method==='GET'){
    const js=await readFile(path.join(HERE,'profile-unified.js'));
    res.writeHead(200,{'content-type':'text/javascript; charset=utf-8','cache-control':'no-store'});return res.end(js);
   }
   if(url.pathname==='/app.js'&&req.method==='GET'){
    const js=await readFile(path.join(HERE,'app.js'));
    res.writeHead(200,{'content-type':'text/javascript; charset=utf-8','cache-control':'no-store'});return res.end(js);
   }
   if(!url.pathname.startsWith('/api/'))throw bad(404,'Ressource introuvable');
   const provided=(req.headers.authorization||'').replace(/^Bearer /i,'');
   const a=Buffer.from(provided),b=Buffer.from(token);
   if(a.length!==b.length||!timingSafeEqual(a,b))throw bad(401,'Connecte-toi avec la clé affichée sur la machine hôte');
   if(req.headers.origin&&new URL(req.headers.origin).host!==req.headers.host)throw bad(403,'Origine non autorisée');
   await action(req,res,url);
  }catch(e){if(res.headersSent)return;reply(res,e.status||500,{error:e.status?e.message:'Erreur locale : '+(e.code||'inspecter le terminal du panneau')})}
 });
 await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(port,listenHost,resolve)});
 console.log('\nCMD HOSTING — FICHIERS RÉELS / sans Railway');
 console.log('Interface : http://'+listenHost+':'+port);
 console.log('Dossier des installations : '+installRoot);
 console.log('Clé administrateur locale : '+token);
 console.log('Ne partage jamais la clé ni le port sur Internet. Démarrage de jeux non automatique.\n');
 return server;
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url))start().catch(e=>{console.error(e);process.exitCode=1});
export {start,normRel,within,pathChecked,profiles,samePrivateNetwork};