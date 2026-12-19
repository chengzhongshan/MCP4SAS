'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict');
const discovery=require('../src/detect'),core=require('../src/core'),routing=require('../src/routing');
const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
test('missing installer profiles are repaired only for the selected SAS target', async t=>{
  const repo=fs.mkdtempSync(path.join(os.tmpdir(),'mcp4sas-profile-'));
  t.after(()=>fs.rmSync(repo,{recursive:true,force:true}));
  const generated=path.join(repo,'detected-local-sas.py');
  const file=path.join(repo,'sascfg_winlocal_iom.py');
  const local={repo,saspyCfgname:'winlocal',saspyCfgfile:file};
  await assert.rejects(core.runtimeEnvironment(local),/sascfg_winlocal_iom\.py.*Switch SAS Target/);
  assert.equal(discovery.resolveProfile(local,generated),generated);
  assert.throws(()=>discovery.resolveProfile({...local,saspyCfgname:'oda'},generated),/Cannot read/);
  assert.throws(()=>discovery.resolveProfile({...local,saspyCfgfile:path.join(repo,'custom.py')},generated),/custom\.py/);
  fs.mkdirSync(file);
  assert.throws(()=>discovery.resolveProfile(local,generated),/Cannot read/);
  fs.rmdirSync(file);
  fs.writeFileSync(file,'# custom local settings');
  assert.equal(discovery.resolveProfile(local,generated),file);
  const oda={repo,saspyCfgname:'oda',saspyCfgfile:path.join(repo,'previous','sascfg_personal.py')};
  assert.throws(()=>discovery.resolveProfile(oda,generated),/Cannot read/);
  const current=path.join(repo,'sascfg_personal.py');
  fs.writeFileSync(current,'# current settings');
  assert.equal(discovery.resolveProfile(oda,generated),current);
  assert.equal(discovery.resolveProfile({...local,saspyCfgname:'winlocal_com',saspyCfgfile:generated},generated),generated);
});
for(const [platform,profile,python,sas] of [['win32','winlocal','C:/python.exe','C:/SAS/sas.exe'],['linux','linuxlocal','/usr/bin/python3','/licensed/sas']]) {
  test(`${platform}: ODA/local/ODA keeps independent interpreter, configuration and session port`,()=>{
    const oda={repo:'/repo',python:'/oda/python',saspyCfgname:'oda',saspyCfgfile:'/private/oda.py',sessionPort:41001};
    const found={platform,local:{candidate:python},oda:{candidate:'/oda/python',platform:'linux'},sas};
    let local=discovery.configuredTarget(oda,found,'local');
    assert.equal(local.saspyCfgname,profile);assert.equal(local.saspyCfgfile,undefined);
    local={...local,saspyCfgfile:'/private/local.py',sessionPort:41002};
    local.targets=discovery.rememberTargets(local);
    const returned=discovery.configuredTarget(local,found,'oda');
    assert.equal(returned.python,oda.python);assert.equal(returned.saspyCfgfile,oda.saspyCfgfile);assert.equal(returned.sessionPort,41001);
    const again=discovery.configuredTarget(returned,found,'local');
    assert.equal(again.saspyCfgfile,'/private/local.py');assert.equal(again.sessionPort,41002);
    assert.notEqual(routing.key(local),routing.key(returned));
    assert.notEqual(routing.key(local),routing.key({...local,sasExecutable:sas+'-new'}),'a changed SAS executable cannot reuse the old backend');
    assert.deepEqual(oda,{repo:'/repo',python:'/oda/python',saspyCfgname:'oda',saspyCfgfile:'/private/oda.py',sessionPort:41001});
  });
  test(`${platform}: active target is supplied without trusting stale assistant arguments`,()=>{
    const call={jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'run_sas_codes_or_files_in_ODA',arguments:{sas_codes_or_file:'proc print;run;'}}};
    const config={saspyCfgname:profile};
    assert.equal(routing.submission(call,config).params.arguments.saspy_cfgname,profile);
    assert.equal(call.params.arguments.saspy_cfgname,undefined);
    assert.throws(()=>routing.submission({...call,params:{...call.params,arguments:{saspy_cfgname:'oda'}}},config),/No SAS code was submitted/);
  });
}
test('target selection clears an inherited incompatible SASPy file but retains unrelated settings',()=>{
  const base={SASPY_CFGFILE:'/old/local.py',HTTPS_PROXY:'private-proxy'};
  const env=core.connectionEnvironment({saspyCfgname:'oda'},base);
  assert.equal(env.SASPY_CFGFILE,undefined);assert.equal(env.HTTPS_PROXY,base.HTTPS_PROXY);assert.equal(base.SASPY_CFGFILE,'/old/local.py');
});
test('legacy or changed connections get a fresh helper port without reusing another target',()=>{
 const oda={repo:'/repo',perl:'/perl',python:'/python',saspyCfgname:'oda',saspyCfgfile:'/oda.py',sessionPort:65055};
 assert.equal(discovery.needsSessionPort(oda),true,'a legacy shared port has no verified binding');
 oda.sessionBinding=discovery.sessionBinding(oda);
 assert.equal(discovery.needsSessionPort(oda),false);
 const found={platform:'win32',local:{candidate:'C:/python.exe'},oda:{candidate:'/python'},sas:'C:/SAS/sas.exe'};
 let local=discovery.configuredTarget(oda,found,'local');
 assert.equal(discovery.needsSessionPort(local),true);
 local={...local,saspyCfgfile:'C:/local.py',sessionPort:41002};local.sessionBinding=discovery.sessionBinding(local);
 assert.equal(discovery.needsSessionPort(local),false);
 const back=discovery.configuredTarget(local,found,'oda');
 assert.equal(back.sessionPort,65055);assert.equal(discovery.needsSessionPort(back),false,'a bound unchanged target keeps its own session');
 assert.equal(discovery.needsSessionPort({...local,saspyCfgfile:'C:/different.py'}),true);
 assert.equal(discovery.needsSessionPort({...local,python:'C:/different/python.exe'}),true);
});
test('polling a job ignores the new target and keeps the backend that owns its PID',()=>{
  const jobs=new Map(),backend={port:1234};
  const call={method:'tools/call',params:{name:'run_sas_codes_or_files_in_ODA',arguments:{}}};
  routing.rememberJob(call,{result:{content:[{text:'PID: 9876\nSTATUS: RUNNING'}]}},backend,jobs);
  const poll={method:'tools/call',params:{name:'run_sas_codes_or_script_in_ODA',arguments:{pid:9876,saspy_cfgname:'oda'}}};
  assert.equal(jobs.get(routing.jobId(poll)),backend);
  assert.equal(routing.submission(poll,{saspyCfgname:'linuxlocal'}),poll);
});
test('tool discovery identifies the current target without changing unrelated tools',()=>{
  const original={result:{tools:[{name:'run_sas_codes_or_files_in_ODA',inputSchema:{properties:{saspy_cfgname:{type:'string'}}}},{name:'unrelated'}]}};
  const reply=routing.describe(original,{saspyCfgname:'linuxlocal'});
  assert.equal(reply.result.tools[0].inputSchema.properties.saspy_cfgname.default,'linuxlocal');
  assert.match(reply.result.tools[0].description,/Selected VS Code SAS target: linuxlocal/);
  assert.equal(reply.result.tools[1],original.result.tools[1]);
  assert.equal(original.result.tools[0].inputSchema.properties.saspy_cfgname.default,undefined);
});
test('Windows COM defaults to one-shot and refuses an unsupported persistent request',()=>{
  const request={method:'tools/call',params:{name:'run_sas_codes_or_files_in_ODA',arguments:{sas_codes_or_file:'proc print;run;'}}};
  const config={saspyCfgname:'winlocal_com'};
  assert.equal(routing.submission(request,config).params.arguments.persistent,'false');
  assert.throws(()=>routing.submission({...request,params:{...request.params,arguments:{persistent:'true'}}},config),/creating thread/);
  const tools=routing.describe({result:{tools:[{name:request.params.name,inputSchema:{properties:{}}}]}},config);
  assert.equal(tools.result.tools[0].inputSchema.properties.persistent.default,'false');
});
