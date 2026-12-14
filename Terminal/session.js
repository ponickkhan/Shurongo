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
  let canFollow = false;
  terminal.onSelectionChange(() => {
    const valid = !!search.selection();
    if (valid !== canFollow) send({canFollow:canFollow = valid});
  });
  screen.addEventListener('focusin', () => send({focused:true}));
  terminal.onData(input => send({input}));
  // FitAddon clamps a detached/zero-size view to 2 × 1. Even a single
  // resize to that sentinel reflows history and makes zsh redraw over it.
  // Validate before mutating xterm and send the same geometry to the PTY.
  let attached = false, frame = null;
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
      if (cols !== terminal.cols || rows !== terminal.rows) terminal.resize(cols,rows);
      // Resync even on reattachment at the same size. Native code deduplicates.
      send({cols,rows});
    });
  }
  window.terminalAttached = value => {
    attached = value;
    if (!attached && frame !== null) { cancelAnimationFrame(frame); frame = null; }
    if (attached) fitWhenVisible();
  };
  document.addEventListener('visibilitychange',fitWhenVisible);
  window.display = encoded => new Promise(resolve => {
    const raw = atob(encoded);
    const bytes = new Uint8Array(raw.length);
    for (let i=0; i<raw.length; i++) bytes[i] = raw.charCodeAt(i);
    terminal.write(bytes, () => resolve(true));
  });
  window.insertSnippet = command => terminal.paste(command);
  const graphite = {...terminal.options.theme};
  const palettes = {
    Graphite: graphite,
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
    Paper: {background:'#faf8f2', foreground:'#24232a', cursor:'#6248ac',
      green:'#146340', blue:'#244ca1', yellow:'#885d12', cyan:'#00717c', magenta:'#763584'}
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
    search.theme(theme === 'Clean' || theme === 'Paper');
    terminal.options.theme = colors;
    document.body.style.background = colors.background;
    screen.style.background = colors.background;
    terminal.options.fontFamily = fonts[font] || fonts.Automatic;
    terminal.options.fontSize = Math.max(10, Math.min(32, size));
    terminal.options.lineHeight = Math.max(1, Math.min(1.6,height));
    terminal.options.cursorStyle = ['bar','underline','block'].includes(cursor) ? cursor : 'block';
    terminal.options.cursorBlink = !!blink;
    terminal.options.scrollback = Math.max(1000,Math.min(50000,lines));
    fitWhenVisible();
  };
  let match = -1, previous = '';
  window.findText = (query, backwards) => {
    if (query !== previous) { match = -1; previous = query; }
    const buffer = terminal.buffer.active;
    const step = backwards ? -1 : 1;
    if (!query || !buffer.length) { terminal.clearSelection(); return false; }
    for (let i = 1; i <= buffer.length; i++) {
      const row = ((match < 0 && backwards ? 0 : match) + step*i + buffer.length) % buffer.length;
      const line = buffer.getLine(row).translateToString(true).toLowerCase();
      const column = line.indexOf(query.toLowerCase());
      if (column >= 0) {
        match = row;
        terminal.scrollToLine(Math.max(0,row-3));
        terminal.select(column,row,query.length);
        return true;
      }
    }
    terminal.clearSelection();
    return false;
  };
  window.activate = () => { fitWhenVisible(); terminal.focus(); search.reveal(); };
  new ResizeObserver(fitWhenVisible).observe(screen);
  // Ready may precede the first native attachment. Start with xterm's
  // usable default grid and defer focus to the selected native pane.
  send({ready:true,cols:terminal.cols,rows:terminal.rows});
})();
