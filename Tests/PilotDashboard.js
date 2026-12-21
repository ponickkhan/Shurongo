const fs = require('node:fs')
const assert = require('node:assert/strict')
const vm = require('node:vm')
const html = fs.readFileSync('Tools/PilotDashboard.html', 'utf8')
const code = html.split('<script>')[1].split('</script>')[0]
const elements = {}
function element() {
    return {style:{}, children:[], replaceChildren(){this.children=[]},append(e){this.children.push(e)},
        querySelector(s){return this[s]??=element()}}
}
const context = vm.createContext({
    document:{getElementById(id){return elements[id]??=element()},createElement:element},confirm:()=>true
})
vm.runInContext(code,context)
const totals = () => JSON.parse(vm.runInContext('JSON.stringify(counts([...reports.values()]))',context))
const run = async () => {
    assert.equal(totals()[0][1],0)
    elements.demo.onclick()
    assert.deepEqual(totals().map(r=>r.slice(1)),[[50,50],[35,50],[25,50],[20,50],[25,50],[12,35],[20,35],[4,20],[6,20]])
    const data = {version:1,receipt:require('node:crypto').randomUUID().toUpperCase(),joined: Math.floor(Date.now()/86400000)-8,
        connected:true,triedAgents:false,agentResult:false,day7:true,week7:true,week30:false,day30:false}
    const files = [data,{...data,triedAgents:true},data,{...data,address:'private'}].map(row=>({size:350,text:async()=>JSON.stringify(row)}))
    await elements.files.onchange({target:{files}})
    assert.deepEqual(totals()[4].slice(1),[1,1])
    assert.deepEqual(totals()[5].slice(1),[1,1])
    assert.deepEqual(totals()[7].slice(1),[0,0])
    assert.match(elements.message.textContent,/1 invalid/)
    elements.clear.onclick()
    assert.equal(totals()[0][1],0)
    console.log('PASS dashboard sample isolation, imports, duplicates, invalid fields, eligibility and clearing')
}
run().catch(e=>{console.error(e);process.exitCode=1})
