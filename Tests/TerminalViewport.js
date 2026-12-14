// Exercise the production session.js boundary, including the packaged xterm
// emulator. Only DOM geometry, focus, host messages and the frame clock are fakes.
const assert = require('node:assert/strict');
const path = require('node:path');
const base = path.resolve(process.argv[2] || path.join(__dirname,'../Terminal'));
global.window = global.self = global;
require(path.join(base,'xterm.js'));
const NativeTerminal = xterm.Terminal;
let terminal, resizeObserved, visibility, proposed, serial = 0, focused = 0;
const messages = [], frames = new Map(), sizes = [];
const screen = {clientWidth:800,clientHeight:420,isConnected:true,style:{},addEventListener(){}};
global.document = {
  hidden:false, getElementById:()=>screen, body:{style:{}},
  addEventListener(name,fn) { if (name === 'visibilitychange') visibility = fn; }
};
global.ResizeObserver = class { constructor(fn) { resizeObserved=fn; } observe() {} };
global.requestAnimationFrame = fn=>{ frames.set(++serial,fn); return serial; };
global.cancelAnimationFrame = id=>frames.delete(id);
global.webkit = {messageHandlers:{pty:{postMessage:m=>messages.push(m)}}};
global.createSessionSearch = ()=>({reveal(){},theme(){},selection(){return '';}});
global.xterm = {
  Terminal:class extends NativeTerminal {
    constructor(options) { super(options); terminal=this; }
    open() {}
    loadAddon() {}
    focus() { ++focused; }
    resize(cols,rows) { sizes.push([cols,rows]); super.resize(cols,rows); }
  },
  FitAddon:class {
    proposeDimensions() { return proposed; }
    fit() { if (proposed) terminal.resize(proposed.cols,proposed.rows); }
  }
};
function paint() {
  const pending = [...frames.values()];
  frames.clear();
  pending.forEach(fn=>fn());
}
function measure(cols,rows) { proposed={cols,rows}; resizeObserved(); }
require(path.join(base,'session.js'));
const write = text=>window.display(Buffer.from(text).toString('base64'));
(async()=>{
  assert.equal(focused,0,'background renderer grabbed focus');
  measure(2,1); paint();
  window.terminalAttached(true);
  measure(125,34); paint();
  await write('job-8472 Attempt 1 started\r\njob-8472 SMTP timeout\r\nRetry scheduled in 5 seconds\r\n');
  for (let i=0;i<20;i++) {
    measure(65,18);
    window.terminalAttached(false); paint();
    measure(2,1); paint();
    window.terminalAttached(true);
    window.activate(); paint();
    screen.clientWidth = 0; measure(10,8); paint();
    screen.clientWidth = 800;
    document.hidden = true; measure(45,12); paint();
    document.hidden = false; visibility();
    screen.isConnected = false; paint(); screen.isConnected = true;
    measure(NaN,4); paint();
    measure(80,33); paint();
    measure(2,1); measure(77,34); paint();
    measure(125,34); paint();
  }
  assert.deepEqual(sizes,[[125,34],...Array(20).fill([[80,33],[77,34],[125,34]]).flat()]);
  assert.deepEqual(messages.filter(m=>!m.ready).map(m=>[m.cols,m.rows]),sizes);
  const text = () => Array.from({length:terminal.buffer.normal.length},(_,i)=>
    terminal.buffer.normal.getLine(i).translateToString(true)).join('\n');
  assert.equal(text().match(/job-8472/g).length,2);
  assert.ok(text().includes('SMTP timeout'));
  measure(18,4); paint();
  assert.deepEqual(sizes.at(-1),[18,4]);
  measure(80,24); paint();
  await write('\x1b[2J\x1b[3J');
  assert.ok(!text().includes('job-8472'));
  terminal.dispose();
  console.log('PASS 20 detach/activate cycles, no invalid renderer or PTY resize, small pane and real clear');
})().catch(e=>{console.error(e);process.exitCode=1;});
