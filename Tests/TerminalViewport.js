// Exercise the production session.js boundary, including the packaged xterm
// emulator. Only DOM geometry, focus, host messages and the frame clock are fakes.
const assert = require('node:assert/strict');
const path = require('node:path');
const base = path.resolve(process.argv[2] || path.join(__dirname,'../Terminal'));
assert.match(require('node:fs').readFileSync(path.join(base,'index.html'),'utf8'), /body { padding:5px 13px;/);
global.window = global.self = global;
require(path.join(base,'xterm.js'));
const NativeTerminal = xterm.Terminal;
let terminal, resizeObserved, visibility, proposed, serial = 0, focused = 0;
const messages = [], frames = new Map(), sizes = [];
const listeners = {};
const screen = {clientWidth:800,clientHeight:420,isConnected:true,style:{},addEventListener(name,fn){listeners[name]=fn;}};
global.document = {
  hidden:false, getElementById:()=>screen, body:{style:{}},
  addEventListener(name,fn) { if (name === 'visibilitychange') visibility = fn; }
};
global.ResizeObserver = class { constructor(fn) { resizeObserved=fn; } observe() {} };
global.requestAnimationFrame = fn=>{ frames.set(++serial,fn); return serial; };
global.cancelAnimationFrame = id=>frames.delete(id);
global.webkit = {messageHandlers:{pty:{postMessage:m=>messages.push(m)}}};
let lightSearch;
global.createSessionSearch = ()=>({find(){},reveal(){},theme(day){lightSearch=day;},selection(){return '';}});
global.xterm = {
  Terminal:class extends NativeTerminal {
    constructor(options) { super(options); terminal=this; }
    open() { this._core.textarea = { value:"" }; }
    loadAddon() {}
    onRender(fn) { this.paintRows = fn; }
    registerCharacterJoiner(joiner) { this.joiner = joiner; }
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
const mixed = "X বাংলা 42 যুক্ত";
assert.deepEqual(terminal.joiner(mixed),[[2,2+"বাংলা".length],[mixed.indexOf("যুক্ত"),mixed.length]]);
const word={style:{},textContent:"প্রযুক্তি",scrollWidth:40};
screen.querySelector=()=>({children:[{children:[word]}]});
terminal._core._renderService={dimensions:{css:{cell:{width:8}}}};
terminal.paintRows({start:0,end:0});
assert.equal(word.style.width,"48px");
assert.equal(word.style.letterSpacing,"normal");
delete terminal._core._renderService;
delete screen.querySelector;
assert.deepEqual(terminal.joiner("abc123"),[]);
const write = text=>window.display(Buffer.from(text).toString('base64'));
(async()=>{
  for (const [theme,background,light] of [['Slate','#10141a',false],['Paper','#faf8f2',true],['Ember','#1d1816',false],
      ['Carbon','#101216',false],['Porcelain','#ffffff',true],['Clean','#ffffff',true],['Midnight','#10131b',false],['Lagoon','#0b171c',false],['Graphite','#111313',false]]) {
    window.appearance({theme,size:16,font:'Automatic',height:1.25,cursor:'block',blink:false,lines:5000});
    assert.equal(screen.style.background,background,theme);
    assert.equal(document.body.style.padding,undefined,'preserve the shared inset across themes');
    assert.equal(lightSearch,light,theme);
    assert.equal(document.body.style.colorScheme,light ? 'light' : 'dark',theme);
    if (light) assert.notEqual(terminal.options.theme.brightWhite,'#ffffff',theme+' has invisible bright text');
  }
  console.log('PASS terminal palettes and search contrast');
  const native = Uint8Array.fromBase64;
  try {
    for (const fast of [false,true]) {
      let calls = 0;
      Uint8Array.fromBase64 = fast ? s=>{ ++calls; return Uint8Array.from(Buffer.from(s,'base64')); } : undefined;
      const data = Buffer.from('\x1b[36mAé世界\x1b[0m');
      for (const byte of data) await window.display(Buffer.of(byte).toString('base64'));
      assert.equal(terminal.buffer.active.getLine(0).translateToString(true),'Aé世界');
      assert.equal(calls,fast ? data.length : 0);
      terminal.reset();
    }
  } finally { if (native) Uint8Array.fromBase64=native; else delete Uint8Array.fromBase64; }
  console.log('PASS fast and legacy decoders preserve split UTF-8 and ANSI sequences');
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
  const before = messages.length;
  for (let i=0;i<100;i++) { measure(125,34); paint(); }
  assert.equal(messages.length,before);
  window.terminalAttached(false);
  window.terminalAttached(true);
  measure(2,1); paint();
  measure(125,34); paint();
  measure(125,34); paint();
  assert.deepEqual(messages.slice(before),[{cols:125,rows:34}]);
  console.log('PASS 100 same-grid resizes and one reattachment sync');
  const text = () => Array.from({length:terminal.buffer.normal.length},(_,i)=>
    terminal.buffer.normal.getLine(i).translateToString(true)).join('\n');
  assert.equal(text().match(/job-8472/g).length,2);
  assert.ok(text().includes('SMTP timeout'));
  measure(18,4); paint();
  assert.deepEqual(sizes.at(-1),[18,4]);
  measure(80,24); paint();
  await write('\x1b[2J\x1b[3J');
  assert.ok(!text().includes('job-8472'));
  await write('\x1b]7;file://api.invalid/srv/my%20folder\x07');
  assert.equal(messages.at(-1).directory,'file://api.invalid/srv/my%20folder');
  await write('\x1b[5n');
  assert.deepEqual(messages.at(-1),{input:'\x1b[0n',reply:true});
  listeners.keydown();
  terminal.input('\x1b[0n');
  assert.deepEqual(messages.at(-1),{input:'\x1b[0n'});
  window.insertSnippet('echo hello');
  assert.deepEqual(messages.at(-1),{input:'echo hello',paste:true});
  listeners.paste();
  terminal.paste('line 1\nline 2');
  assert.deepEqual(messages.at(-1),{input:'line 1\rline 2',paste:true});
  await new Promise(resolve=>setTimeout(resolve,0));
  terminal.input('\r');
  assert.deepEqual(messages.at(-1),{input:'\r'});
  await write('\x1b[?2004h');
  listeners.paste({clipboardData:{getData:()=>'\x1b'}});
  terminal.paste('safe text');
  assert.deepEqual(messages.at(-1),{input:'safe text',paste:true,bracketed:true,unsafePaste:true});
  await write('\x1b[?2004l');
  await new Promise(resolve=>setTimeout(resolve,0));
  console.log('PASS OSC 7 path, xterm paste boundaries and typed Enter');
  const queue = terminal._core._writeBuffer;
  const hint = queue.handleUserInput;
  try {
    queue.handleUserInput = undefined;
    await write('compatibility');
    assert.ok(text().includes('compatibility'));
  } finally { queue.handleUserInput = hint; }
  const replies = messages.length;
  await Promise.all([write('x'.repeat(8192)),write('ordered'),write('-tail')]);
  assert.ok(text().replace(/\n/g,'').includes('ordered-tail'));
  assert.equal(messages.length,replies);
  console.log('PASS small replies stay ordered after bursts, no simulated input, optional scheduling hint');
  await write('row\r\n'.repeat(70));
  // No DOM viewport exists in the headless harness. Route scroll deltas back
  // through xterm's viewport callback so the real buffer emits onScroll.
  terminal._core.viewport = {scrollLines(n){ terminal._core.scrollLines(n,false,1); }};
  terminal.scrollLines(-5);
  terminal.scrollLines(-1);
  assert.deepEqual(messages.filter(m=>'history' in m),[{history:true}]);
  window.jumpToLatest();
  assert.equal(terminal.buffer.active.viewportY,terminal.buffer.active.baseY);
  assert.deepEqual(messages.filter(m=>'history' in m),[{history:true},{history:false}]);
  console.log('PASS scrollback and return to live edge send only state transitions');
  const edge = terminal.buffer.active.baseY;
  window.preserveViewport();
  terminal.scrollLines(-8);
  paint(); paint();
  assert.equal(terminal.buffer.active.viewportY,edge);
  terminal.scrollLines(-5);
  window.preserveViewport();
  terminal.scrollLines(-3);
  paint(); paint();
  assert.equal(terminal.buffer.active.viewportY,edge-5);
  window.preserveViewport();
  listeners.wheel();
  terminal.scrollLines(-2);
  paint(); paint();
  assert.equal(terminal.buffer.active.viewportY,edge-7);
  console.log('PASS pane moves preserve the live edge and scrollback, manual scrolling wins');
  messages.length=0;
  await window.replayHistory(Buffer.from('old device request\x1b[6n').toString('base64'));
  assert.equal(messages.some(m=>'input' in m),false);
  await write('\x1b[6n');
  assert.ok(messages.some(m=>m.reply && /R$/.test(m.input)));
  console.log('PASS no duplicate device replies during history replay, live device replies restored');
  terminal.dispose();
  console.log('PASS 20 detach/activate cycles, no invalid renderer or PTY resize, small pane and real clear');
})().catch(e=>{console.error(e);process.exitCode=1;});
