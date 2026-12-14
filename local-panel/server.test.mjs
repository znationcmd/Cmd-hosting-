import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,readFile,readdir,rm,symlink} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,dirname} from 'node:path';
const base=await mkdtemp(join(tmpdir(),'cmd-hosting-real-files-'));
const root=join(base,'CMD-Servers'),state=join(base,'private-state');
const dayz=join(root,'dayzPersonal','dayz'),ark=join(root,'arkOwner','ark-asa'),arma=join(root,'armaServer');
await mkdir(join(dayz,'mpmissions','dayzOffline.chernarusplus','db'),{recursive:true});
await mkdir(join(dayz,'mpmissions','dayzOffline.enoch','db'),{recursive:true});
await mkdir(join(ark,'ShooterGame','Binaries','Win64'),{recursive:true});
await mkdir(join(ark,'ShooterGame','Saved','Config','WindowsServer'),{recursive:true});
await mkdir(arma,{recursive:true});
await writeFile(join(dayz,'DayZServer_x64.exe'),'STUB ONLY (not a playable game)');
await writeFile(join(dayz,'serverDZ.cfg'),'hostname = "Test";\nclass Missions {class DayZ {template = "dayzOffline.chernarusplus";};};\n');
for(const mission of ['dayzOffline.chernarusplus','dayzOffline.enoch']){
 const dir=join(dayz,'mpmissions',mission);
 await writeFile(join(dir,'init.c'),'void main() {}');
 await writeFile(join(dir,'db','types.xml'),'<types/>');
}
await writeFile(join(ark,'ShooterGame','Binaries','Win64','ArkAscendedServer.exe'),'STUB ONLY');
await writeFile(join(ark,'ShooterGame','Saved','Config','WindowsServer','Game.ini'),'[ServerSettings]\nDifficultyOffset=1\n');
await writeFile(join(arma,'ArmaReforgerServer.exe'),'STUB ONLY');
await writeFile(join(arma,'config.json'),'{"game":{"scenarioId":"original"}}\n');
await mkdir(join(root,'custom','custom-rpg'),{recursive:true});
await writeFile(join(root,'custom','custom-rpg','settings.ini'),'[Game]\nMode=RP\n');
await writeFile(join(dayz,'auth.json'),'private credential');
process.env.CMD_SERVERS_ROOT=root;
process.env.CMD_FILES_STATE_DIR=state;
process.env.CMD_FILES_LISTEN_HOST='127.0.0.1';
process.env.CMD_FILES_PORT=String(41000+process.pid%14000);
const {start,normRel,within}=await import('./server.mjs');
const server=await start();
const url='http://127.0.0.1:'+server.address().port;
const token=(await readFile(join(state,'access-token.txt'),'utf8')).trim();
test.after(async()=>{await new Promise(resolve=>server.close(resolve));await rm(base,{recursive:true,force:true})});
async function call(route,{method='GET',body=null,auth=token,headers={}}={}){
 const result=await fetch(url+route,{method,body,headers:{authorization:auth?'Bearer '+auth:'',...headers}});
 const txt=await result.text();
 let json;try{json=JSON.parse(txt)}catch{}
 return {status:result.status,data:json,headers:result.headers,body:txt};
}
const id=encodeURIComponent;
test('host-only server, railway false, mandatory auth and protected headers',async()=>{
 let r=await call('/api/servers',{auth:''});assert.equal(r.status,401);
 r=await call('/api/status');assert.equal(r.status,200);
 assert.equal(r.data.railway,false);assert.equal(r.data.mode,'local-host');
 r=await call('/');assert.equal(r.status,200);assert.match(r.body,/Un jeu. Son serveur. Ses fichiers/);
 assert.match(r.headers.get('content-security-policy')||'',/frame-ancestors/);
});
test('auto-detect genuine root folders for DayZ, ARK and Arma from disk, never generated demo folders',async()=>{
 const r=await call('/api/servers');assert.equal(r.status,200);
 assert.ok(r.data.servers.some(v=>v.game==='dayz'&&v.installed));
 assert.ok(r.data.servers.some(v=>v.game==='ark-asa'&&v.installed));
 assert.ok(r.data.servers.some(v=>v.game==='arma-reforger'&&v.installed));
 assert.equal(r.data.servers.length,3);
});
test('real file listing opens installed DayZ mpmissions and ARK configs independently',async()=>{
 const servers=(await call('/api/servers')).data.servers;
 const dz=servers.find(v=>v.game==='dayz'),a=servers.find(v=>v.game==='ark-asa');
 const d=(await call('/api/files?id='+id(dz.id)+'&path=mpmissions')).data;
 assert.equal(d.realFiles,true);assert.ok(d.files.some(v=>v.name==='dayzOffline.chernarusplus'&&v.type==='folder'));
 assert.ok(!(await call('/api/files?id='+id(dz.id))).data.files.some(v=>v.name==='auth.json'));
 const arkFiles=(await call('/api/files?id='+id(a.id)+'&path=ShooterGame/Saved/Config/WindowsServer')).data.files;
 assert.ok(arkFiles.some(v=>v.name==='Game.ini'));
 const disallowed=await call('/api/files?id='+id(dz.id)+'&path=ShooterGame');
 assert.notEqual(disallowed.status,200);
});
test('read, edit with explicit stopped confirmation, atomic save and out-of-game backup',async()=>{
 const dz=(await call('/api/servers')).data.servers.find(v=>v.game==='dayz');
 const path='serverDZ.cfg';
 let r=await call('/api/file?id='+id(dz.id)+'&path='+id(path));
 assert.match(r.data.content,/dayzOffline.chernarusplus/);
 r=await call('/api/file?id='+id(dz.id)+'&path='+id(path),{method:'PUT',body:JSON.stringify({content:'template = "dayzOffline.enoch";'}) ,headers:{'content-type':'application/json'}});
 assert.equal(r.status,400);
 r=await call('/api/file?id='+id(dz.id)+'&path='+id(path),{method:'PUT',body:JSON.stringify({content:'template = "dayzOffline.enoch";',confirmStopped:true}),headers:{'content-type':'application/json'}});
 assert.equal(r.status,200);
 assert.equal(await readFile(join(dayz,path),'utf8'),'template = "dayzOffline.enoch";');
 const backups=await readdir(join(state,'backups',dz.id));
 assert.ok(backups.some(v=>v.startsWith('serverDZ.cfg.')&&v.endsWith('.bak')));
});
test('DayZ map lists only installed missions and modifies existing serverDZ.cfg, never creates fake terrain',async()=>{
 const dz=(await call('/api/servers')).data.servers.find(v=>v.game==='dayz');
 const r=await call('/api/maps?id='+id(dz.id));
 assert.equal(r.status,200);
 assert.deepEqual(new Set(r.data.maps.map(x=>x.id)),new Set(['dayzOffline.chernarusplus','dayzOffline.enoch']));
 const custom=join(dayz,'mpmissions','custom.moon');
 await mkdir(join(custom,'db'),{recursive:true});
 await writeFile(join(custom,'init.c'),'void main() {}');
 assert.ok(!(await call('/api/maps?id='+id(dz.id))).data.maps.some(x=>x.id==='custom.moon'));
 await writeFile(join(custom,'db','types.xml'),'<types/>');
 assert.ok((await call('/api/maps?id='+id(dz.id))).data.maps.some(x=>x.id==='custom.moon'));
 const selected=await call('/api/maps?id='+id(dz.id),{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({map:'custom.moon',confirmStopped:true})});
 assert.equal(selected.status,200);
 assert.match(await readFile(join(dayz,'serverDZ.cfg'),'utf8'),/custom[.]moon/);
 let res=await call('/api/maps?id='+id(dz.id),{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({map:'dayzOffline.chernarusplus'})});
 assert.equal(res.status,400);
 res=await call('/api/maps?id='+id(dz.id),{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({map:'dayzOffline.chernarusplus',confirmStopped:true})});
 assert.equal(res.status,200);assert.equal(res.data.restartRequired,true);
 assert.match(await readFile(join(dayz,'serverDZ.cfg'),'utf8'),/dayzOffline.chernarusplus/);
});
test('DayZ player slots are selectable and update real configuration safely',async()=>{
 const dz=(await call('/api/servers')).data.servers.find(v=>v.game==='dayz');
 const route='/api/slots?id='+id(dz.id);
 const post=(slots,confirmStopped=true,auth=token)=>call(route,{method:'POST',auth,headers:{'content-type':'application/json'},body:JSON.stringify({slots,confirmStopped})});
 assert.equal((await post(25,true,'')).status,401);
 assert.equal((await post(0)).status,400);
 assert.equal((await post(2)).status,400);
 assert.equal((await post(5)).status,400);
 assert.equal((await post(101)).status,400);
 assert.equal((await post(26,false)).status,409);
 for(const slots of [4,6,8,10,12,14,16,38,100,60]){
  const r=await post(slots);assert.equal(r.status,200);assert.equal(r.data.slots,slots);assert.equal(r.data.restartRequired,true);
  const cfg=await readFile(join(dayz,'serverDZ.cfg'),'utf8');
  assert.match(cfg,new RegExp('maxPlayers\\s*=\\s*'+slots+';'));
  assert.equal([...cfg.matchAll(/maxPlayers\s*=/gi)].length,1);
  assert.match(cfg,/dayzOffline.chernarusplus/);
  assert.equal((await call(route)).data.slots,slots);
 }
});
test('register arbitrary catalogue game only with existing directory inside authorized install root',async()=>{
 const custom=join(root,'custom','custom-rpg');
 let r=await call('/api/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({name:'Mon jeu non catalogue',game:'my-future-game',root:custom})});
 assert.equal(r.status,201);
 assert.ok((await call('/api/servers')).data.servers.some(v=>v.id===r.data.id&&v.installed===false));
 const installed=(await call('/api/files?id='+id(r.data.id))).data;
 assert.ok(installed.files.some(v=>v.name==='settings.ini'));
 r=await call('/api/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({name:'Interdit',game:'dayz',root:state})});
 assert.equal(r.status,403);
});
test('reject traversal, absolute paths, hidden authentication, unauthorised binary writes',async()=>{
 const dz=(await call('/api/servers')).data.servers.find(v=>v.game==='dayz');
 for(const path of ['../serverDZ.cfg','/etc/passwd','C:\\Windows\\System32','a/../../b','auth.json']){
  const r=await call('/api/file?id='+id(dz.id)+'&path='+id(path));
  assert.ok([400,403].includes(r.status),'unexpected status for '+path+': '+r.status);
 }
 const binary=await call('/api/file?id='+id(dz.id)+'&path=DayZServer_x64.exe',{method:'PUT',headers:{'content-type':'application/json'},body:JSON.stringify({confirmStopped:true,content:'REPLACE'})});
 assert.equal(binary.status,400);
 assert.match(await readFile(join(dayz,'DayZServer_x64.exe'),'utf8'),/STUB ONLY/);
 assert.throws(()=>normRel('..\\private'));
 assert.equal(within(dayz,state),false);
 if(process.platform!=='win32'){
  await symlink(state,join(dayz,'shortcut'));
  assert.equal((await call('/api/files?id='+id(dz.id)+'&path=shortcut')).status,403);
 }
});
test('upload new configuration only and preserve existing config',async()=>{
 const dz=(await call('/api/servers')).data.servers.find(v=>v.game==='dayz');
 const route='/api/upload?id='+id(dz.id)+'&path=custom.cfg';
 let r=await call(route,{method:'POST',headers:{'content-type':'application/octet-stream'},body:Buffer.from('created = true;')});
 assert.equal(r.status,201);
 r=await call(route,{method:'POST',headers:{'content-type':'application/octet-stream'},body:Buffer.from('overwrite')});
 assert.equal(r.status,409);
 assert.equal(await readFile(join(dayz,'custom.cfg'),'utf8'),'created = true;');
});


test('DayZ creator shows actual Windows eligibility and never invents a running server',async()=>{
 const r=await call('/api/install/dayz');
 assert.equal(r.status,200);
 assert.equal(r.data.allowed,process.platform==='win32');
 assert.equal(r.data.localBrowserRequired,true);
 assert.equal(r.data.localBrowser,true);
 assert.equal(r.data.installerAvailable,true);
 assert.equal(r.data.realGameFilesOnly,true);
 assert.equal(r.data.filesPresent,false);
 const beforeCount=(await call('/api/servers')).data.servers.length;
 const noAuth=await call('/api/install/dayz',{method:'POST',auth:'',headers:{'content-type':'application/json'},body:'{}'});
 assert.equal(noAuth.status,401);
 const refusal=await call('/api/install/dayz',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({confirmed:false,publisherTermsAccepted:false})});
 assert.equal(refusal.status,process.platform==='win32'?400:422);
 const after=await call('/api/servers');
 assert.equal(after.data.servers.length,beforeCount);
});
test('actual create action appears in the user interface with conditional consent',async()=>{
 const [ui,js]=await Promise.all([
  readFile(new URL('./index.html',import.meta.url),'utf8'),
  readFile(new URL('./app.js',import.meta.url),'utf8')
 ]);
 assert.match(ui,/id="createDayz"/);
 assert.match(ui,/id="dayzTerms"/);
 assert.match(js,/api\/install\/dayz/);
 assert.match(js,/publisherTermsAccepted:true/);
 assert.match(js,/status\.localBrowser/);
});


test('five CMD profiles are visible before official installation, with honest readiness and local-only action',async()=>{
 const result=await call('/api/profiles');
 assert.equal(result.status,200);
 assert.equal(result.data.profiles.length,5);
 assert.equal(result.data.oneGameAtATime,true);
 assert.equal(result.data.railway,false);
 assert.equal(result.data.localBrowser,true);
 const ids=result.data.profiles.map(p=>p.id).sort();
 assert.deepEqual(ids,['cmd-deer-isle','cmd-lux','cmd-namalsk','cmd-takistan-plus','cmd-valhalla-astraeos'].sort());
 for(const profile of result.data.profiles){
  assert.equal(profile.slots,100);
  assert.equal(profile.publiclyReachableVerified,false);
  assert.equal(profile.localOnly,true);
  assert.equal(profile.startedByThisPanel,false);
  assert.ok(Array.isArray(profile.blockers));
 }
 const noAuth=await call('/api/profiles',{auth:''});
 assert.equal(noAuth.status,401);
});
test('local start rejects missing consent, non-Windows and invalid IDs; never runs a mocked game',async()=>{
 const badId=await call('/api/profiles/start',{
  method:'POST',headers:{'content-type':'application/json'},
  body:JSON.stringify({id:'unknown-game',confirmLocal:true})
 });
 assert.equal(badId.status,process.platform==='win32'?400:403);
 const refusal=await call('/api/profiles/start',{
  method:'POST',headers:{'content-type':'application/json'},
  body:JSON.stringify({id:'cmd-lux',confirmLocal:false})
 });
 assert.equal(refusal.status,process.platform==='win32'?400:403);
 const noFiles=await call('/api/profiles/start',{
  method:'POST',headers:{'content-type':'application/json'},
  body:JSON.stringify({id:'cmd-lux',confirmLocal:true})
 });
 assert.equal(noFiles.status,process.platform==='win32'?409:403);
 assert.equal((await call('/api/profiles')).data.activeProfile,null);
 const denied=await call('/api/profiles/prepare',{method:'POST',auth:'',headers:{'content-type':'application/json'},
  body:JSON.stringify({id:'cmd-lux',confirmLocal:true})});
 assert.equal(denied.status,401);
});
test('the real panel shows named CMD profiles and disables unverified or remote game starts',async()=>{
 const [html,ui]=await Promise.all([
  readFile(new URL('./index.html',import.meta.url),'utf8'),
  readFile(new URL('./app.js',import.meta.url),'utf8')
 ]);
 assert.match(html,/Mes 5 serveurs CMD/);
 assert.match(html,/cmdProfileList/);
 assert.match(ui,/api\/profiles\/start/);
 assert.match(ui,/api\/profiles\/prepare/);
 assert.match(ui,/!data\.localBrowser\|\|!item\.ready/);
 assert.match(ui,/Astraeos|Valhalla|profile\.title|item\.title/);
});


test('Palworld Workshop lists ONLY actual Info.json files on Windows host; no imaginary mods',async()=>{
 const pal=join(root,'palworldWorld','palworld');
 const workshop=join(pal,'Mods','Workshop','4829200');
 await mkdir(workshop,{recursive:true});
 await writeFile(join(pal,'PalServer.exe'),'STUB LOCAL ONLY');
 await writeFile(join(pal,'Mods','PalModSettings.ini'),'[PalModSettings]\nbGlobalEnableMod=true\nActiveModList=CustomPalWorld\n');
 await writeFile(join(workshop,'Info.json'),JSON.stringify({PackageName:'CustomPalWorld',InstallRules:[{IsServer:true}]}));
 const response=await call('/api/servers');
 const game=response.data.servers.find(g=>g.game==='palworld');
 assert.ok(game);
 const mods=await call('/api/palworld/workshop?id='+id(game.id));
 assert.equal(mods.status,200);
 assert.equal(mods.data.game,'palworld');
 assert.equal(mods.data.installedMods.length,1);
 assert.equal(mods.data.installedMods[0].packageName,'CustomPalWorld');
 assert.equal(mods.data.installedMods[0].serverCompatible,true);
 assert.equal(mods.data.installedMods[0].enabled,true);
 assert.equal(mods.data.workshop,'https://steamcommunity.com/app/1623730/workshop/');
 const other=await call('/api/palworld/workshop?id='+id((response.data.servers.find(g=>g.game==='dayz')).id));
 assert.equal(other.status,422);
});


test('Palworld can toggle compatible Workshop mods in the real INI with backup; never claims runtime loading',async()=>{
 const pal=join(root,'palworldToggles','palworld');
 const dir=join(pal,'Mods','Workshop');
 await mkdir(join(dir,'100'),{recursive:true});
 await mkdir(join(dir,'200'),{recursive:true});
 await writeFile(join(pal,'PalServer.exe'),'STUB LOCAL ONLY');
 await writeFile(join(dir,'100','Info.json'),JSON.stringify({PackageName:'FarmingQuivern',InstallRules:[{IsServer:true}]}));
 await writeFile(join(dir,'200','Info.json'),JSON.stringify({PackageName:'ClientOnly',InstallRules:[{IsServer:false}]}));
 const ini=join(pal,'Mods','PalModSettings.ini');
 await writeFile(ini,'[PalModSettings]\r\nbGlobalEnableMod=false\r\nWorkshopRootDir=C:\\Steam\\Palworld\r\n[Other]\r\nKeepMe=1\r\n');
 const list=(await call('/api/servers')).data.servers;
 const palserver=list.find(x=>x.game==='palworld'&&x.root===pal);
 assert.ok(palserver);
 const route='/api/palworld/workshop?id='+id(palserver.id);
 const put=(data)=>call(route,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(data)});
 let result=await put({packageName:'FarmingQuivern',enabled:true});
 assert.equal(result.status,400);
 result=await put({packageName:'ClientOnly',enabled:true,confirmStopped:true});
 assert.equal(result.status,422);
 result=await put({packageName:'../outside',enabled:true,confirmStopped:true});
 assert.equal(result.status,400);
 if(process.platform!=='win32'){
  result=await put({packageName:'FarmingQuivern',enabled:true,confirmStopped:true});
  assert.equal(result.status,422);
  assert.doesNotMatch(await readFile(ini,'utf8'),/ActiveModList=FarmingQuivern/);
  return;
 }
 result=await put({packageName:'FarmingQuivern',enabled:true,confirmStopped:true});
 assert.equal(result.status,200);
 assert.equal(result.data.loadedVerified,false);
 assert.equal(result.data.restartRequired,true);
 assert.equal(result.data.backupCreated,true);
 let text=await readFile(ini,'utf8');
 assert.match(text,/ActiveModList=FarmingQuivern/);
 assert.match(text,/bGlobalEnableMod=true/);
 assert.match(text,/WorkshopRootDir=C:\\Steam\\Palworld/);
 assert.match(text,/\[Other\]\r\nKeepMe=1/);
 result=await put({packageName:'FarmingQuivern',enabled:true,confirmStopped:true});
 assert.equal(result.status,200);
 assert.equal(result.data.configUpdated,false);
 result=await put({packageName:'FarmingQuivern',enabled:false,confirmStopped:true});
 assert.equal(result.status,200);
 text=await readFile(ini,'utf8');
 assert.doesNotMatch(text,/ActiveModList=FarmingQuivern/);
 assert.match(text,/bGlobalEnableMod=false/);
 const backups=await readdir(join(state,'backups',palserver.id,'Mods'));
 assert.ok(backups.includes('PalModSettings.ini')===false); // backups stored with timestamp suffix
 assert.ok(backups.some(name=>name.startsWith('PalModSettings.ini.')&&name.endsWith('.bak')));
});


test('Palworld imports subscribed Steam Workshop folders, never arbitrary ZIPs or imagined server mods',async()=>{
 const steam=join(base,'SteamLibrary','steamapps','workshop','content','1623730');
 const source=join(steam,'123456789');
 const target=join(root,'palworldImport','palworld');
 await mkdir(source,{recursive:true});
 await mkdir(join(target,'Mods','Workshop'),{recursive:true});
 await writeFile(join(target,'PalServer.exe'),'TEST STUB');
 await writeFile(join(target,'Mods','PalModSettings.ini'),'[PalModSettings]\nbGlobalEnableMod=false\n');
 await writeFile(join(source,'Info.json'),JSON.stringify({PackageName:'FarmingQuivern',Version:'1.0.0',InstallRules:[{IsServer:true}]}));
 await writeFile(join(source,'content.pak'),'TEST WORKSHOP PAYLOAD');
 const prior=process.env.CMD_PALWORLD_STEAM_WORKSHOP_DIR;
 process.env.CMD_PALWORLD_STEAM_WORKSHOP_DIR=steam;
 try{
  const registered=(await call('/api/servers')).data.servers.find(x=>x.game==='palworld'&&x.root===target);
  assert.ok(registered);
  const serverId=id(registered.id);
  const catalogue=await call('/api/palworld/steam-library?id='+serverId);
  assert.equal(catalogue.status,200);
  assert.equal(catalogue.data.mods.length,1);
  assert.equal(catalogue.data.mods[0].serverCompatible,true);
  assert.equal(catalogue.data.downloadNotPerformed,true);
  const route='/api/palworld/import?id='+serverId;
  const post=data=>call(route,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(data)});
  let response=await post({workshopId:'123456789'});
  assert.equal(response.status,400);
  response=await post({workshopId:'../private',confirmStopped:true});
  assert.equal(response.status,400);
  response=await post({workshopId:'123456789',confirmStopped:true});
  if(process.platform==='win32'){
   assert.equal(response.status,201,JSON.stringify(response.data));
   assert.equal(response.data.loadedVerified,false);
   assert.equal(response.data.enabled,false);
   assert.equal(await readFile(join(target,'Mods','Workshop','123456789','content.pak'),'utf8'),'TEST WORKSHOP PAYLOAD');
   assert.equal(await readFile(join(target,'Mods','PalModSettings.ini'),'utf8'),'[PalModSettings]\nbGlobalEnableMod=false\n');
   const duplicate=await post({workshopId:'123456789',confirmStopped:true});
   assert.equal(duplicate.status,409);
  }else{
   assert.equal(response.status,422);
   assert.equal((await readdir(join(target,'Mods','Workshop'))).length,0);
  }
  const unauth=await call(route,{method:'POST',auth:'',headers:{'content-type':'application/json'},
   body:JSON.stringify({workshopId:'123456789',confirmStopped:true})});
  assert.equal(unauth.status,401);
  const wrongGame=(await call('/api/servers')).data.servers.find(x=>x.game==='dayz');
  const cross=await call('/api/palworld/steam-library?id='+id(wrongGame.id));
  assert.equal(cross.status,422);
 }finally{
  if(prior===undefined)delete process.env.CMD_PALWORLD_STEAM_WORKSHOP_DIR;
  else process.env.CMD_PALWORLD_STEAM_WORKSHOP_DIR=prior;
 }
});
test('Palworld local import controls are attached to the actual server profile, not a global fake server',async()=>{
 const [html,ui]=await Promise.all([
  readFile(new URL('./index.html',import.meta.url),'utf8'),
  readFile(new URL('./app.js',import.meta.url),'utf8')
 ]);
 assert.match(html,/id="palworldSteamImport"/);
 assert.match(html,/id="palworldSteamList"/);
 assert.match(ui,/api\/palworld\/steam-library/);
 assert.match(ui,/api\/palworld\/import/);
 assert.match(ui,/confirmStopped:true/);
 assert.match(ui,/refreshPalworldSteam/);
});

test('The full owner map inventory is exposed without claiming installation',async()=>{
 const r=await call('/api/library/catalogue');
 assert.equal(r.status,200);
 const expected={dayz:85,'arma-reforger':159,'ark-ase':59,'ark-asa':36,'arma-3':83,fs25:31,'conan-exiles':8,'7dtd':16,minecraft:27,'minecraft-bedrock':6,rust:15,unturned:31,anomalia:59};
 for(const [key,count] of Object.entries(expected)){
  const maps=r.data.suggestions.find(g=>g.key===key).maps;
  assert.equal(maps.length,count);
  assert.equal(new Set(maps.map(m=>m.name)).size,count);
  assert.deepEqual(maps.filter(m=>m.availabilityVerified).map(m=>m.name), key==='ark-asa'?['Dragontopia']:[]);
 }
 assert.ok(r.data.suggestions.find(g=>g.key==='dayz').maps.some(m=>m.name==='Nasdara (Badlands)'));
 assert.equal(r.data.suggestions.find(g=>g.key==='ark-asa').maps.filter(m=>m.kind==='announced').length,4);
});

test('Map search, category filtering and ANOMALIA without surface metadata',async()=>{
 const m=(await call('/api/library/maps?game=anomalia&q=CHERNASKALUXRIA')).data;
 assert.equal(m.total,1);assert.equal(m.maps[0].name,'CHERNASKALUXRIA');assert.equal('areaKm2' in m.maps[0],false);assert.equal('landKm2' in m.maps[0],false);assert.equal('waterKm2' in m.maps[0],false);
 const a=(await call('/api/library/maps?game=anomalia&kind=announced')).data;assert.equal(a.total,57);
 assert.equal((await call('/api/library/maps?game=dayz&q=nasdara')).data.total,1);
 assert.equal((await call('/api/library/maps',{auth:''})).status,401);
});

test('Phone installation same-subnet guard rejects public and unrelated networks',async()=>{
 const {samePrivateNetwork}=await import('./server.mjs');
 const net={wifi:[{address:'192.168.10.2',netmask:'255.255.255.0',family:'IPv4',internal:false}]};
 assert.equal(samePrivateNetwork('::ffff:192.168.10.9',net),true);
 assert.equal(samePrivateNetwork('192.168.11.9',net),false);
 assert.equal(samePrivateNetwork('8.8.8.8',net),false);
 assert.equal(samePrivateNetwork('127.0.0.1',net),false);
 assert.equal(samePrivateNetwork('192.168.10.999',net),false);
});
