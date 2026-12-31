// Fixed entry point inside the isolated container. Do not install packages or run lifecycle hooks.
const fs=require('node:fs')
const {spawnSync}=require('node:child_process')
const path=require('node:path')
const {source, tests}=JSON.parse(fs.readFileSync(0,'utf8'))
for (const [file,body] of Object.entries(source)) {
  if (path.isAbsolute(file)||file.split('/').some(part=>!part||part==='..'||part==='.'))throw Error('Invalid path')
  fs.mkdirSync(path.dirname(file),{recursive:true})
  fs.writeFileSync(file,body,{flag:'wx'})
}
function run(bin,args){
  const proc=spawnSync(bin,args,{timeout:8000,encoding:'utf8',maxBuffer:65536,env:{PATH:'/usr/local/bin:/usr/bin:/bin',HOME:'/work',TMPDIR:'/work'}})
  if(proc.status!==0){
    console.error(proc.error?.message||'',proc.stdout||'',proc.stderr||'')
    process.exit(1)
  }
  process.stdout.write(proc.stdout||'')
}
for(const file of Object.keys(source)){
  if(/\.(?:php|phtml)$/i.test(file))run('/usr/local/bin/php',['-n','-l','./'+file])
}
const js=tests.filter(f=>/\.[cm]?js$/i.test(f))
if(js.length)run(process.execPath,['--test','--test-concurrency=1',...js.map(f=>'./'+f)])
for(const file of tests.filter(f=>/\.php$/i.test(f))){
  run('/usr/local/bin/php',['-n','-d','zend.assertions=1','-d','assert.exception=1','./'+file])
  console.log('Passed',file)
}
