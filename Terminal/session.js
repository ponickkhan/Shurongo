(() => {
  const terminal = new xterm.Terminal({
    fontFamily: 'Hack Nerd Font Mono, Hack Nerd Font, Menlo, monospace', fontSize: 16, lineHeight: 1.25,
    allowProposedApi: true, cursorBlink: true, scrollback: 5000,
    theme: {background:'#111313', foreground:'#f2f2eb', cursor:'#86dfbe',
      blue:'#8fafff', green:'#69deba', magenta:'#bd9afe', red:'#ff808f'}
  });
  const fit = new xterm.FitAddon();
  terminal.loadAddon(fit);
  const screen = document.getElementById('screen');
  terminal.open(screen);
  const send = message => window.webkit.messageHandlers.pty.postMessage(message);
  const search = window.sessionSearch = createSessionSearch(terminal,send,screen);
  // Only cross the native bridge when leaving or returning to the live edge.
  // A full-screen application owns scrolling while the alternate buffer is active.
  let reading = false;
  function reportHistory() {
    const b = terminal.buffer.active;
    const away = b.type === 'normal' && b.viewportY < b.baseY;
    if (reading !== away) send({history:reading = away});
  }
  terminal.onScroll(reportHistory);
  terminal.onResize(reportHistory);
  terminal.buffer.onBufferChange(reportHistory);
  window.jumpToLatest = () => {
    if (terminal.buffer.active.type === 'normal') terminal.scrollToBottom();
    reportHistory();
  };
  let canFollow = false;
  terminal.onSelectionChange(() => {
    const valid = !!search.selection();
    if (valid !== canFollow) send({canFollow:canFollow = valid});
  });
  screen.addEventListener('focusin', () => send({focused:true}));
  // Keep xterm's normal bracketed-paste encoding. Mark even a paste
  // consisting of a single return so it can't look like a typed Enter.
  let paste = false;
  let unsafePaste = false;
  const markPaste = event => {
    const text = (event?.clipboardData || event?.dataTransfer)?.getData('text/plain') || event?.data || '';
    unsafePaste ||= /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]/.test(text);
    paste = true;
    // WebKit can run microtasks between capture and xterm's listener.
    setTimeout(() => { paste = false; unsafePaste = false; },0);
  };
  screen.addEventListener('paste',markPaste,true);
  screen.addEventListener('drop',markPaste,true);
  screen.addEventListener('beforeinput',event => {
    markGesture();
    if (event.inputType === 'insertFromPaste' || event.inputType === 'insertFromDrop') markPaste(event);
  },true);
  // xterm also emits device replies through onData when a background PTY
  // asks for status. Never classify a paste, key, IME event or snippet as a reply.
  let gesture = false;
  function markGesture() {
    gesture = true;
    setTimeout(() => { gesture = false; },0);
  }
  for (const event of ['keydown','input','compositionend']) {
    screen.addEventListener(event,markGesture,true);
  }
  terminal.onData(input => {
    if (paste) {
      // Separate xterm's own delimiters from untrusted text. Native code
      // filters the payload before restoring a single pair of delimiters.
      const wrapped = terminal.modes.bracketedPasteMode && input.startsWith('\x1b[200~') && input.endsWith('\x1b[201~');
      const message = {input:wrapped ? input.slice(6,-6) : input,paste:true};
      if (wrapped) message.bracketed = true;
      if (unsafePaste) message.unsafePaste = true;
      send(message);
    }
    else if (!gesture && /^\x1b(?:\[[?>0-9;]*[cnR]|\][0-9;]+rgb:[0-9a-f/]+\x1b\\)$/.test(input)) send({input,reply:true});
    else send({input});
  });
  terminal.parser.registerOscHandler(7,location => {
    send({directory:location.length <= 4096 ? location : ''});
    return true;
  });
  // FitAddon clamps a detached/zero-size view to 2 × 1. Even a single
  // resize to that sentinel reflows history and makes zsh redraw over it.
  // Validate before mutating xterm and send the same geometry to the PTY.
  let attached = false, frame = null, syncGrid = true;
  function fitWhenVisible() {
    if (frame !== null || !attached || document.hidden) return;
    frame = requestAnimationFrame(() => {
      frame = null;
      if (!attached || document.hidden || !screen.isConnected ||
          screen.clientWidth <= 0 || screen.clientHeight <= 0) return;
      const size = fit.proposeDimensions();
      if (!size) return;
      const {cols,rows} = size;
      if (!Number.isInteger(cols) || !Number.isInteger(rows) ||
          cols <= 2 || rows <= 1 || cols > 4096 || rows > 4096) return;
      // Sub-cell window changes need no PTY traffic. Always resync after
      // reattachment, even if the first few frames have unusable geometry.
      const changed = cols !== terminal.cols || rows !== terminal.rows;
      if (changed) terminal.resize(cols,rows);
      if (changed || syncGrid) {
        syncGrid = false;
        send({cols,rows});
      }
    });
  }
  window.terminalAttached = value => {
    attached = value;
    syncGrid = true;
    if (!attached && frame !== null) { cancelAnimationFrame(frame); frame = null; }
    if (attached) fitWhenVisible();
  };
  document.addEventListener('visibilitychange',fitWhenVisible);
  // Keep PTY chunks binary, including partial UTF-8 and escape sequences.
  // Older WebKit releases lack the typed-array decoder.
  function decodeChunk(encoded) {
    if (typeof Uint8Array.fromBase64 === 'function') return Uint8Array.fromBase64(encoded);
    const raw = atob(encoded);
    const bytes = new Uint8Array(raw.length);
    for (let i=0; i<raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }
  window.display = encoded => new Promise(resolve => {
    terminal.write(decodeChunk(encoded), () => resolve(true));
  });
  window.insertSnippet = command => { markPaste(); terminal.paste(command); };
  const graphite = {...terminal.options.theme};
  const palettes = {
    Graphite: graphite,
    Slate: {background:'#10141a',foreground:'#d9e1ea',cursor:'#669ffd',cursorAccent:'#121720',
      selectionBackground:'#394e6e',black:'#1d232b',red:'#fa8089',green:'#80d9b5',yellow:'#ebbb73',
      blue:'#79b6fe',magenta:'#c19df0',cyan:'#81cbde',white:'#d9e1ea',brightBlack:'#8994a3',
      brightRed:'#ff959b',brightGreen:'#99e6c6',brightYellow:'#ffd799',brightBlue:'#94c6ff',
      brightMagenta:'#d7b6ff',brightCyan:'#a0def1',brightWhite:'#f8fbff'},
    Lagoon: {...graphite, background:'#0b171c', foreground:'#d5e8ee', cursor:'#87dcff', green:'#78dec0', blue:'#6cbcf9', cyan:'#7ae0ed', selectionBackground:'#204e60'},
    Ember: {...graphite, background:'#1d1816', foreground:'#f0dfd2', cursor:'#f9b574', green:'#b5d59a', blue:'#90bfee', yellow:'#ecc07d', cyan:'#79cdc6', magenta:'#da9dba', selectionBackground:'#584029'},
    Ink: {...graphite, background:'#08090b', foreground:'#e1e4e8', cursor:'#ffffff', green:'#9edbc3', blue:'#9dbde9', cyan:'#a2d4df', selectionBackground:'#333a42'},
    Forest: {...graphite, background:'#0d1c19', foreground:'#d4eadf', cursor:'#67f5bb'},
    Midnight: {...graphite, background:'#10131b', foreground:'#d6dfed', cursor:'#72e7d2',green:'#62e7ce',blue:'#84bafa',cyan:'#67e6d0'},
    Clean: {background:'#ffffff', foreground:'#192c39', cursor:'#00695f', cursorAccent:'#ffffff',
      selectionBackground:'#ccece7', black:'#192c39', red:'#ac2828', green:'#126743', yellow:'#885311',
      blue:'#15539b', magenta:'#853364', cyan:'#006976', white:'#506173', brightBlack:'#647383',
      brightRed:'#b12029', brightGreen:'#00764c', brightYellow:'#985900', brightBlue:'#195aba',
      brightMagenta:'#8b3e90', brightCyan:'#007887', brightWhite:'#293d4b'},
    Paper: {background:'#faf8f2', foreground:'#24232a', cursor:'#226453', cursorAccent:'#ffffff',
      selectionBackground:'#d1e5da', black:'#24232a', red:'#a53129', green:'#146340', yellow:'#825512',
      blue:'#244ca1', magenta:'#763584', cyan:'#00656e', white:'#4c5952', brightBlack:'#646a63',
      brightRed:'#ad2621', brightGreen:'#13674a', brightYellow:'#885511', brightBlue:'#2055a9',
      brightMagenta:'#893c7d', brightCyan:'#006b73', brightWhite:'#303931'}
  };
  const fonts = {
    Automatic:terminal.options.fontFamily,
    Menlo:'Menlo, monospace', Monaco:'Monaco, Menlo, monospace',
    'SF Mono':'"SF Mono", ui-monospace, Menlo, monospace',
    'JetBrains Mono':'"JetBrains Mono", Menlo, monospace',
    'Hack Nerd Font':'"Hack Nerd Font Mono", "Hack Nerd Font", Menlo, monospace'
  };
  window.appearance = ({theme,size,font,height,cursor,blink,lines}) => {
    const colors = palettes[theme] || graphite;
    const light = theme === 'Clean' || theme === 'Paper';
    search.theme(light);
    document.body.style.colorScheme = light ? 'light' : 'dark';
    terminal.options.theme = colors;
    document.body.style.background = colors.background;
    screen.style.background = colors.background;
    document.body.style.padding = theme === 'Slate' ? '8px 12px' : '';
    terminal.options.fontFamily = fonts[font] || fonts.Automatic;
    terminal.options.fontSize = Math.max(10, Math.min(32, size));
    terminal.options.lineHeight = Math.max(1, Math.min(1.6,height));
    terminal.options.cursorStyle = ['bar','underline','block'].includes(cursor) ? cursor : 'block';
    terminal.options.cursorBlink = !!blink;
    terminal.options.scrollback = Math.max(1000,Math.min(50000,lines));
    fitWhenVisible();
  };
  window.findText = search.find;
  window.activate = () => { fitWhenVisible(); terminal.focus(); search.reveal(); };
  new ResizeObserver(fitWhenVisible).observe(screen);
  // Ready may precede the first native attachment. Start with xterm's
  // usable default grid and defer focus to the selected native pane.
  send({ready:true,cols:terminal.cols,rows:terminal.rows});
})();
