'use strict';
(() => {
  const el = id => document.getElementById(id);
  const svg = (parent, tag, attrs) => {
    const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
    for (const [name, value] of Object.entries(attrs)) node.setAttribute(name, value);
    parent.append(node);
    return node;
  };

  // Two families of nested curves echo the flowing shape of the Shurongo mark.
  const curves = [
    t => 'M-100 '+(155+470*t)+' C160 '+(-120+585*t)+' 260 '+(590-260*t)+' 610 '+(538+124*t)
      +' S1020 '+(630+180*t)+' 1290 '+(378+127*t)+' S1510 '+(143+390*t)+' 1710 '+(122+470*t),
    t => 'M-100 '+(222+412*t)+' C215 '+(605-420*t)+' 248 '+(212+364*t)+' 594 '+(570+147*t)
      +' S1003 '+(690+162*t)+' 1302 '+(437-162*t)+' S1560 '+(165+594*t)+' 1720 '+(270+305*t)
  ];
  curves.forEach((curve, band) => {
    const stroke = band ? 'url(#tide)' : 'url(#swell)';
    for (let n=0; n<65; n++) {
      const t = n/64;
      const d = curve(t);
      const opacity = 0.055 + Math.sin(t*Math.PI)**2 * (band ? 0.30 : 0.47);
      svg(el('lines'), 'path', {d,stroke,opacity,'stroke-width':n%8 === 0 ? 1.5 : 0.86});
      if (n%13 === 5) {
        const glint = svg(el('lines'), 'path', {d,stroke:'#c7fff5',opacity:.75,'stroke-width':2.3,class:'glint',pathLength:1903});
        glint.style.animationDelay = -(n*1.71 + band*4) + 's';
        glint.style.animationDirection = band ? 'reverse' : 'normal';
      }
    }
  });
  let seed = 17;
  const random = () => (seed=seed*16807%2147483647)/2147483647;
  for (let i=0; i<340; i++) {
    const x = random()*1600;
    if (Math.abs(800-x) < 420) continue;
    svg(el('stars'),'circle',{cx:x,cy:random()*780,r:random()*1.15+.25,fill:'#87f4ef',opacity:random()*.52});
  }

  const labels = {
    hosts:'Choose a sample SSH, S3 or SFTP host to open its workspace.',
    keys:'Sample identity only. No keys are loaded or stored.',
    files:'Pause a sample S3 download or switch to another workspace view.',
    terminal:'Try a command below the prompt. All output is simulated.',
    tunnels:'Stop and restart the sample PostgreSQL tunnel.',
    history:'See what changed as you explored the demo.'
  };
  const buttons = [...document.querySelectorAll('[data-panel]')];
  function show(panel) {
    for (const b of buttons) {
      const selected = b.dataset.panel === panel;
      b.setAttribute('aria-pressed',String(selected));
      el(b.dataset.panel).hidden = !selected;
    }
    el('caption').textContent = labels[panel];
  }
  for (const b of buttons) b.onclick = () => show(b.dataset.panel);
  const search = el('find-host');
  const filters = [...document.querySelectorAll('.filters button')];
  const hosts = [...document.querySelectorAll('[data-service]')];
  let service = 'All';
  function filterHosts() {
    const term = search.value.trim().toLowerCase();
    for (const b of filters) b.setAttribute('aria-pressed',String(b.textContent === service));
    for (const b of hosts) {
      b.hidden = (service !== 'All' && service !== b.dataset.service)
        || !b.textContent.toLowerCase().includes(term);
    }
    el('no-hosts').hidden = hosts.some(b => !b.hidden);
  }
  search.oninput = () => { show('hosts'); filterHosts(); };
  for (const b of filters) b.onclick = () => { service = b.textContent; filterHosts(); };
  el('saved').onclick = () => {
    search.value = '';
    service = 'All';
    filterHosts();
    show('hosts');
  };
  function provider(sftp) {
    const path = el('provider');
    path.querySelector('use').setAttribute('href',sftp ? '#server' : '#cloud');
    el('provider-name').textContent = sftp ? 'Design team' : 'Amazon S3';
    path.querySelector('strong').textContent = sftp ? 'project' : 'studio-assets';
    el('remote-archive').classList.toggle('selected',!sftp);
  }
  for (const b of hosts) b.onclick = () => {
    if (b.dataset.open !== 'terminal') provider(b.dataset.open === 'sftp');
    show(b.dataset.open === 'terminal' ? 'terminal' : 'files');
  };
  const theme = el('appearance');
  theme.onchange = () => el('demo').setAttribute('data-theme',theme.value);

  const events = el('events');
  function record(text) {
    const item = document.createElement('li');
    const dot = document.createElement('i');
    dot.className = 'event-dot';
    const time = document.createElement('time');
    time.textContent = new Date().toLocaleTimeString([], {hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:false});
    item.append(dot,text,time);
    events.prepend(item);
    if (events.children.length > 6) events.lastChild.remove();
  }
  const examples = {
    date: () => new Date().toUTCString(),
    disk: () => '2.4G    .',
    system: () => 'Darwin'
  };
  const command = el('command');
  for (const b of document.querySelectorAll('[data-cmd]')) {
    b.onclick = () => {
      const output = document.createElement('div');
      output.className = 'out';
      output.textContent = examples[b.dataset.cmd]();
      command.replaceChildren('$ '+b.textContent,output);
    };
  }

  let tunnel = true;
  const toggle = el('tunnel-toggle');
  function paintTunnel() {
    const status = el('tunnel-status');
    status.classList.toggle('off',!tunnel);
    status.replaceChildren(document.createElement('i'),tunnel ? 'Running' : 'Stopped');
    toggle.textContent = tunnel ? 'Stop tunnel' : 'Start tunnel';
  }
  toggle.onclick = () => {
    tunnel = !tunnel;
    record(tunnel ? 'Started PostgreSQL tunnel' : 'Stopped PostgreSQL tunnel');
    paintTunnel();
  };

  const pause = el('pause');
  const progress = document.querySelector('progress');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  let paused, percent, visible = false;
  function paintDownload() {
    const finished = percent === 100;
    const verb = finished ? 'Replay' : paused ? 'Resume' : 'Pause';
    const glyph = finished ? 'replay' : paused ? 'play' : 'pause-mark';
    progress.value = percent;
    el('percent').textContent = percent+'%';
    el('state').textContent = (finished ? 'Downloaded' : paused ? 'Paused' : 'Downloading')+' studio.zip';
    el('incoming').textContent = finished ? '2 GB' : (percent*.02).toFixed(2)+' GB';
    pause.title = verb+' sample download';
    pause.setAttribute('aria-label',pause.title);
    pause.querySelector('use').setAttribute('href','#'+glyph);
  }
  pause.onclick = () => {
    if (percent === 100) {
      percent = 0;
      paused = false;
      record('Started S3 download');
    } else {
      paused = !paused;
      record(paused ? 'Paused S3 download' : 'Resumed S3 download');
    }
    paintDownload();
  };
  function resetDemo() {
    search.value = '';
    service = 'All';
    filterHosts();
    provider(false);
    events.replaceChildren();
    command.replaceChildren();
    tunnel = true;
    percent = 64;
    paused = reduced;
    record('Connected to Studio');
    record('Started PostgreSQL tunnel');
    record('Started S3 download');
    if (paused) record('Paused S3 download');
    paintTunnel();
    paintDownload();
  }
  resetDemo();
  el('reset').onclick = () => {resetDemo(); show('files'); buttons.find(b => b.dataset.panel === 'files').focus({preventScroll:true});};
  new IntersectionObserver(entries => {visible = entries[0].isIntersecting;}).observe(el('demo'));
  setInterval(() => {
    if (!visible || document.hidden || paused || percent >= 100) return;
    percent++;
    if (percent === 100) record('S3 download complete');
    paintDownload();
  }, 540);
})();

const brewCopy = document.getElementById('brew-copy');
if (brewCopy) brewCopy.onclick = async () => {
  const line = document.getElementById('brew-command');
  try {
    await navigator.clipboard.writeText(line.textContent);
    brewCopy.textContent = 'Copied';
  } catch {
    const selection = window.getSelection();
    selection.selectAllChildren(line);
    brewCopy.textContent = 'Press ⌘C';
  }
  setTimeout(() => { brewCopy.textContent = 'Copy'; }, 2200);
};
