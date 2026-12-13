(() => {
  const terminal = new xterm.Terminal({
    fontFamily: 'Hack Nerd Font Mono, Hack Nerd Font, Menlo, monospace', fontSize: 16, lineHeight: 1.4,
    cursorBlink: true, scrollback: 5000,
    theme: {background:'#111313', foreground:'#f2f2eb', cursor:'#86dfbe',
      blue:'#8fafff', green:'#69deba', magenta:'#bd9afe', red:'#ff808f'}
  });
  const fit = new xterm.FitAddon();
  terminal.loadAddon(fit);
  const screen = document.getElementById('screen');
  terminal.open(screen);
  const send = message => window.webkit.messageHandlers.pty.postMessage(message);
  terminal.onData(input => send({input}));
  terminal.onResize(({cols,rows}) => send({cols,rows}));
  window.display = encoded => terminal.write(Uint8Array.from(atob(encoded), c => c.charCodeAt(0)));
  window.insertSnippet = command => terminal.paste(command);
  const graphite = {...terminal.options.theme};
  const palettes = {
    Graphite: graphite,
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
  window.appearance = (theme, size) => {
    const colors = palettes[theme] || graphite;
    terminal.options.theme = colors;
    document.body.style.background = colors.background;
    screen.style.background = colors.background;
    terminal.options.fontSize = Math.max(10, Math.min(26, size));
    fit.fit();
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
  window.activate = () => { fit.fit(); terminal.focus(); };
  new ResizeObserver(() => fit.fit()).observe(screen);
  window.activate();
  send({ready:true,cols:terminal.cols,rows:terminal.rows});
})();
