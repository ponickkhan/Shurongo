// Use the exact bundled xterm emulator. Only browser layout, selection and
// scrolling are stand-ins. This does not test WKWebView or remote logins.
const assert = require('node:assert/strict');
const path = require('node:path');
const terminal = path.resolve(process.argv[2] || path.join(__dirname,'../Terminal'));
global.self = global.window = global;
require(path.join(terminal,'xterm.js'));
require(path.join(terminal,'search.js'));
const wait = ms => new Promise(resolve=>setTimeout(resolve,ms));
async function until(condition) {
  for (let n=0; n<2000; ++n) { if (condition()) return; await wait(3); }
  assert.fail('Timed out waiting for terminal results');
}
function fixture(cols=80,rows=12,scrollback=5000) {
  const t = new xterm.Terminal({allowProposedApi:true,cols,rows,scrollback});
  let generation = 0, done, selected, value = '', input = 0, top;
  const hits = new Map(), packets = [];
  t.onData(()=>++input);
  t.select = (...args)=> { selected = args; };
  t.scrollToLine = y=> { top = y; };
  t.getSelection = ()=> value;
  t.getSelectionPosition = ()=> selected;
  t.clearSelection = ()=> { selected = null; };
  const engine = createSessionSearch(t,({search:p})=>{
    assert.equal(p.generation,generation);
    if (p.reset) { hits.clear(); return; }
    assert.ok(p.adds.length <= 32 && p.removes.length <= 500);
    for (const id of p.removes) hits.delete(id);
    for (const {id,excerpt} of p.adds) {
      assert.ok(excerpt.length <= 240 && !hits.has(id));
      hits.set(id,excerpt);
    }
    packets.push(p);
    done = p.done;
  });
  const command = (action,id)=>engine.command({action,generation,id});
  return {
    t,command,hits,packets,
    write: s=>new Promise(resolve=>t.write(s,resolve)),
    start(query='job-8472',live=true,sensitive=false) {
      hits.clear(); packets.length=0; done=false;
      assert.ok(engine.command({action:'start',generation:++generation,query,sensitive,live}));
    },
    get done() { return done; },
    find(...args) { return engine.find(...args) ? selected : null; },
    select(s) { value=s; return engine.selection(); },
    jump(id) { assert.ok(command('jump',id)); assert.equal(input,0); return {selected,top}; },
    close() { engine.clear(); assert.equal(input,0); t.dispose(); }
  };
}
async function demo(paused) {
  const api=fixture(), worker=fixture(), retry=fixture(), all=[api,worker,retry];
  const produce = role => require('node:child_process').execFileSync('/bin/sh',
    [path.join(__dirname,'FollowFixture.sh'),role,'0'],{encoding:'utf8'}).replace(/\n/g,'\r\n');
  await api.write(produce('api-01'));
  await worker.write(produce('worker-01'));
  all.forEach(f=>f.start());
  await until(()=>all.every(f=>f.done));
  assert.deepEqual(all.map(f=>f.hits.size),[2,2,0]);
  assert.deepEqual(worker.jump(2).selected,[15,1,8]);
  if (paused) all.forEach(f=>f.command('pause'));
  await retry.write(produce('worker-02'));
  if (paused) {
    await wait(35); assert.equal(retry.hits.size,0);
    all.forEach(f=>f.command('resume'));
  }
  await until(()=>retry.hits.size===2);
  await retry.write('unrelated\r\n');
  await wait(30);
  assert.deepEqual(all.map(f=>f.hits.size),[2,2,2]);
  assert.deepEqual(worker.jump(2).selected,[15,1,8]);
  assert.deepEqual(retry.jump(2).selected,[12,2,8]);
  all.forEach(f=>f.close());
}
async function rendering() {
  const f=fixture(12,4);
  assert.equal(f.select(' \t'),'');
  assert.equal(f.select('a\nb'),'');
  assert.equal(f.select('[.*{}'),'[.*{}');
  await f.write('😀界e\u0301 \x1b[31mjob-84');
  f.start();
  await until(()=>f.done);
  await f.write('72\x1b[0m job-8472 বাংলা\r\n'+'line\r\n'.repeat(9));
  await until(()=>f.hits.size===1);
  assert.equal(f.hits.get(1),'😀界e\u0301 job-8472 job-8472 বাংলা');
  assert.deepEqual(f.jump(1).selected,[5,0,8]);
  f.t.resize(9,4);
  await wait(15);
  assert.deepEqual(f.jump(1).selected,[5,0,8]);
  assert.equal(f.hits.size,1);
  f.start('বাংলা');
  await until(()=>f.done);
  assert.equal(f.hits.size,1);
  f.jump(1);
  f.start('[.*{}');
  await f.write('[.*{} ok\r\n');
  await until(()=>f.hits.size===1);
  await f.write('\x1b[?1049h[.*{} alternate');
  await until(()=>f.packets.at(-1).alternate);
  assert.equal(f.command('jump',1),false);
  await f.write('\x1b[?1049l[.*{} ok\r\n');
  await until(()=>f.hits.size===2);
  await f.write('\x1b[3J');
  assert.equal(f.hits.size,0);
  f.close();
  const g=fixture();
  await g.write('SYNC 1%');
  g.start('sync',false,true);
  await until(()=>g.done); assert.equal(g.hits.size,0);
  g.start('sync',false);
  await until(()=>g.done); assert.equal(g.hits.size,1);
  await g.write('\r\nSYNC 2%'); await wait(20);
  assert.equal(g.hits.size,1);
  g.start('sync');
  await until(()=>g.hits.size===2);
  await g.write('\rSYNC 9%');
  await until(()=>[...g.hits.values()].includes('SYNC 9%'));
  assert.equal(g.hits.size,2);
  assert.equal(g.command('jump',2),false);
  await g.write('\r\x1b[Kdone');
  await until(()=>g.hits.size===1);
  g.close();
}
async function stress() {
  const f=fixture(80,6,50000);
  await f.write('line\r\n'.repeat(49999));
  f.start('line');
  await until(()=>f.hits.size>0);
  f.start('new');
  await f.write('new line\r\n');
  await until(()=>f.done && f.hits.size===1);
  assert.equal([...f.hits.values()][0],'new line');
  f.close();
  const g=fixture(80,6,650);
  await g.write('item\r\n'.repeat(620));
  g.start('item');
  await until(()=>g.done);
  assert.equal(g.hits.size,500); assert.ok(g.packets.at(-1).capped);
  assert.equal(g.command('jump',1),false);
  g.command('pause');
  await g.write('gap\r\n'.repeat(700)+'item '+'.'.repeat(400)+'\r\n');
  g.command('resume');
  await until(()=>g.hits.size===1);
  assert.ok(g.packets.at(-1).expired);
  assert.equal([...g.hits.values()][0].length,240);
  g.close();
}
async function benchmark() {
  const all=Array.from({length:8},()=>fixture());
  await Promise.all(all.map(f=>f.write('background event\r\n'.repeat(4999)+'job-8472 last\r\n')));
  const first=[],live=[];
  for(let i=0;i<20;++i) {
    const start=performance.now();
    all.forEach(f=>f.start());
    await until(()=>all.some(f=>f.hits.size));
    first.push(performance.now()-start);
    await until(()=>all.every(f=>f.done));
    const f=all[i%8], count=f.hits.size;
    await f.write('job-8472 next\r\n');
    const printed=performance.now();
    await until(()=>f.hits.size>count);
    live.push(performance.now()-printed);
  }
  const p95=a=>a.sort((a,b)=>a-b)[18].toFixed(1);
  console.log('Headless 8 × 5000 rows, 20 runs, p95 ms to first '+p95(first)+', live '+p95(live));
  all.forEach(f=>f.close());
}
(async()=>{
  const local = fixture(10,5);
  await local.write('界 A a A\r\nabcde123456789\r\n');
  assert.deepEqual(local.find('a'),[3,0,1]);
  assert.deepEqual(local.find('a'),[5,0,1]);
  assert.deepEqual(local.find('a',true),[3,0,1]);
  assert.deepEqual(local.find('a',true),[0,1,1]);
  assert.deepEqual(local.find('A',false,true),[3,0,1]);
  assert.deepEqual(local.find('A',false,true),[7,0,1]);
  assert.deepEqual(local.find('45678'),[8,1,5]);
  assert.deepEqual(local.find('45678',true),[8,1,5]);
  assert.equal(local.find('[bad regex'),null);
  await local.write('\x1b[?1049h\x1b[Htop 99');
  assert.deepEqual(local.find('99'),[4,0,2]);
  assert.equal(local.find('45678'),null);
  await local.write('\x1b[2J\x1b[H123456789界X');
  assert.deepEqual(local.find('X'),[2,1,1]);
  local.close();
  console.log('PASS local Find repeated hits, reverse wrap, case, wide and wrapped cells, alternate screen and no input');
  await demo(false); await demo(true);
  console.log('PASS 4 → 6 matches, pause/resume, retry, per-session selection, no input');
  await rendering();
  console.log('PASS literal selection, case, ANSI, Unicode, reflow, alternate, snapshot and progress');
  await stress();
  console.log('PASS cancellation, 50k rows, eviction, 500 results and 240-unit excerpts');
  if (process.env.BENCHMARK) await benchmark();
})().catch(err=>{ console.error(err); process.exitCode=1; });
