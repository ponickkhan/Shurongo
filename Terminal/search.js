// One engine per renderer. Cross-session search uses normal history. Local Find uses the active buffer. No PTY/input access.
window.createSessionSearch = function (term, send, screen) {
  const limit = 500, batch = 32;
  const normal = () => term.buffer.normal;
  const alternate = () => term.buffer.active.type !== 'normal';
  const cursor = () => normal().baseY + normal().cursorY;
  const anchor = row => term.registerMarker(row - cursor());
  let state, timer, frame, layer, light = false;
  function first(row, b = normal()) {
    while (row > 0 && b.getLine(row)?.isWrapped) --row;
    return row;
  }
  function read(row, b = normal()) {
    let text = '', next = row;
    do {
      const line = b.getLine(next++);
      if (!line) break;
      const wrap = b.getLine(next)?.isWrapped;
      // xterm leaves a padding cell when a double-width glyph wraps.
      const pad = wrap && b.getLine(next).getCell(0)?.getWidth() === 2 &&
        line.getCell(line.length - 1)?.getCode() === 0;
      text += line.translateToString(!wrap, 0, line.length - (pad ? 1 : 0));
    } while (b.getLine(next)?.isWrapped);
    return {text, next};
  }
  // Convert UTF-16 offsets to xterm cells only for visible matches or a jump.
  function ranges(row, text, next, expression, buffer = normal()) {
    const found = [];
    let offset = 0, match = expression.exec(text);
    for (let y = row; y < next && match; ++y) {
      const line = buffer.getLine(y);
      for (let x = 0; x < line.length && match; ++x) {
        const cell = line.getCell(x), width = cell.getWidth();
        if (!width) continue;
        if (x === line.length - 1 && y+1 < next && !cell.getCode() &&
            buffer.getLine(y+1).getCell(0)?.getWidth() === 2) continue;
        const end = offset + (cell.getChars().length || 1);
        if (end > match.index) {
          const prev = found[found.length - 1];
          if (prev && prev.y === y && prev.end === x && prev.at === match.index) prev.end += width;
          else found.push({x,y,end:x+width,at:match.index});
          while (match && match.index + match[0].length <= end) match = expression.exec(text);
        }
        offset = end;
      }
    }
    expression.lastIndex = 0;
    return found;
  }
  function excerpt(text, index) {
    // Avoid retaining a large input via a substring. Preserve a printed time prefix.
    if (text.length <= 240) return text;
    const prefix = index > 180 ? text.slice(0,32) + ' … ' : '';
    const start = prefix ? index - 28 : 0;
    return Array.from(prefix + text.slice(start,start+239-prefix.length)).join('') + '…';
  }
  function draw() {
    frame = null;
    if (!layer) return;
    layer.replaceChildren();
    const s = state;
    if (!s || alternate()) return;
    const top = normal().viewportY, bottom = top + term.rows;
    const start = first(top);
    const frag = document.createDocumentFragment();
    for (const hit of s.hits.values()) {
      const y = hit.marker.line;
      if (y < start || y >= bottom) continue;
      const {text,next} = read(y);
      if (text !== hit.text) continue;
      for (const part of ranges(y,text,next,s.expression)) {
        if (part.y < top || part.y >= bottom) continue;
        const box = document.createElement('span');
        const active = hit.id === s.selected;
        box.style.cssText = 'position:absolute;box-sizing:border-box;pointer-events:none';
        Object.assign(box.style,{
          top:(part.y-top)*100/term.rows+'%',height:100/term.rows+'%',
          left:part.x*100/term.cols+'%',width:(part.end-part.x)*100/term.cols+'%',
          background:active ? (light ? '#1471d942' : '#56b5ff52') : (light ? '#efb80050' : '#ffcd4747'),
          boxShadow:active ? 'inset 0 -2px '+(light ? '#004db0' : '#8bd4ff') : 'none'
        });
        frag.appendChild(box);
      }
    }
    layer.appendChild(frag);
  }
  function repaint(immediate = false) {
    if (!layer) return;
    if (immediate) {
      if (frame != null) cancelAnimationFrame(frame);
      draw();
    } else if (!document.hidden && frame == null) frame = requestAnimationFrame(draw);
  }
  if (screen) {
    layer = document.createElement('div');
    layer.style.cssText = 'position:absolute;inset:0;pointer-events:none;overflow:hidden;z-index:6';
    layer.setAttribute('aria-hidden','true');
    document.addEventListener('visibilitychange', () => {
      if (!document.hidden && state) repaint();
    });
    screen.querySelector('.xterm-screen').appendChild(layer);
    term.onRender(() => { if (state) repaint(); });
    term.onScroll(() => { if (state) repaint(); });
  }
  function flush(s, done = false) {
    if (state !== s) return;
    do {
      send({search:{generation:s.generation, adds:s.adds.splice(0,batch), removes:s.removes.splice(0,limit),
        snapshot:!s.caughtUp, done:done && s.adds.length === 0, alternate:alternate(), expired:s.expired, capped:s.capped}});
    } while (s.adds.length || s.removes.length);
    repaint();
  }
  function drop(s, hit) {
    s.hits.delete(hit.id);
    hit.marker.dispose();
    s.removes.push(hit.id);
    if (s.selected === hit.id) deselect(s);
  }
  function clear() {
    clearTimeout(timer); timer = null;
    if (!state) return;
    deselect(state);
    for (const hit of state.hits.values()) hit.marker.dispose();
    for (const m of [state.scan,state.end,state.tail]) m?.dispose();
    state = null;
    layer?.replaceChildren();
  }
  function invalidate() {
    if (!state) return false;
    const generation = state.generation;
    clear();
    send({search:{generation,reset:true}});
    return false; // allow the original xterm handler to run
  }
  term.parser.registerCsiHandler({final:'J'}, args => args[0] === 3 ? invalidate() : false);
  term.parser.registerEscHandler({final:'c'}, invalidate);
  function schedule() {
    if (!state || timer != null) return;
    timer = setTimeout(tick,0);
  }
  function scan(s, row) {
    s.scan?.dispose(); s.end?.dispose();
    s.scan = anchor(first(row));
    s.end = anchor(normal().length-1);
    s.dirty = false;
    s.tail?.dispose();
    s.tail = anchor(first(normal().baseY));
  }
  function tick() {
    timer = null;
    const s = state;
    if (!s || alternate()) return;
    // Revalidate markers that were evicted or are in the mutable screen.
    const existing = new Map();
    for (const hit of s.hits.values()) {
      const row = hit.marker.line;
      if (row < 0 || row >= normal().length || (row >= normal().baseY && !s.paused &&
          read(row).text !== hit.text)) {
        if (row < 0) s.expired = true;
        drop(s,hit);
      } else existing.set(row,hit);
    }
    if (s.paused) { if (s.removes.length) flush(s); return; }
    if (s.initial) { s.initial = false; scan(s,0); }
    if (!s.scan && s.live && s.dirty) {
      if (s.tail.line < 0) s.expired = true;
      scan(s, Math.max(0,Math.min(s.tail.line,normal().baseY)));
    }
    if (!s.scan) { if (s.removes.length || s.status) flush(s,true); s.status=false; return; }
    if (s.scan.line < 0) s.expired = true;
    let row = first(Math.max(0,s.scan.line));
    const until = performance.now()+5;
    let steps = 0;
    while (row <= s.end.line && row < normal().length) {
      const {text,next} = read(row);
      const old = existing.get(row);
      if (old && old.text !== text) drop(s,old);
      if (!old || old.text !== text) {
        const at = text.search(s.expression);
        if (at >= 0) {
          if (s.hits.size === limit) {
            s.capped = true;
            drop(s,s.hits.values().next().value);
          }
          const id = ++s.serial;
          s.hits.set(id,{id,marker:anchor(row),text});
          s.adds.push({id,excerpt:excerpt(text,at)});
        }
      }
      row = next;
      if (s.adds.length === batch) flush(s);
      if (++steps >= 256 || performance.now() >= until) break;
    }
    s.scan.dispose();
    s.scan = row <= s.end.line && row < normal().length ? anchor(row) : null;
    if (!s.scan) { s.end.dispose(); s.end = null; }
    const done = !s.scan && !(s.live && s.dirty);
    if (s.adds.length || s.removes.length || s.status || (done && !s.reported)) flush(s,done);
    if (done) s.reported = true;
    s.status = false;
    if (!s.scan) s.caughtUp = true;
    if (!done) schedule();
  }
  function written() {
    if (!state) return;
    state.dirty = true;
    schedule();
  }
  term.onWriteParsed(written);
  term.onResize(() => {
    if (!state) return;
    state.status = true;
    written(); repaint();
  });
  term.buffer.onBufferChange(() => {
    if (!state) return;
    state.status = true;
    flush(state); written();
  });
  function deselect(s) {
    if (s.selected && s.position && JSON.stringify(term.getSelectionPosition()) === s.position) term.clearSelection();
    s.selected = s.position = null;
    repaint();
  }
  function jump(s,id) {
    if (alternate()) return false;
    const hit = s.hits.get(id);
    if (!hit || hit.marker.line < 0) return false;
    const row = first(hit.marker.line);
    const {text,next} = read(row);
    if (row !== hit.marker.line || text !== hit.text) return false;
    const spans = ranges(row,text,next,s.expression);
    if (!spans.length) return false;
    const a = spans[0], b = spans.filter(p=>p.at===a.at).pop();
    term.scrollToLine(Math.max(0,a.y-3));
    term.select(a.x,a.y,(b.y-a.y)*term.cols + b.end-a.x);
    s.selected = id;
    s.position = JSON.stringify(term.getSelectionPosition());
    repaint(true);
    return true;
  }
  // Local Find shares cell mapping with multi-session search, but never changes
  // its markers, selection state, or query. Re-read the live buffer on each step.
  let previousFind;
  function find(query, backwards = false, sensitive = false) {
    if (!query || query.length > 512) { previousFind = undefined; return false; }
    const b = term.buffer.active;
    const re = new RegExp(query.replace(/[.*+?^$()|[\]\\{}]/g,'\\$&'), sensitive ? 'gu' : 'giu');
    const prev = previousFind;
    const resume = prev && prev.buffer === b && prev.query === query && prev.sensitive === sensitive &&
      prev.position === JSON.stringify(term.getSelectionPosition()) && prev.row < b.length;
    const start = resume ? first(prev.row,b) : backwards ? first(b.length-1,b) : 0;
    let row = start, wrap;
    function select(hit) {
      term.scrollToLine(Math.max(0,hit.y-3));
      term.select(hit.x,hit.y,hit.length);
      previousFind = {buffer:b,query,sensitive,row:hit.y,at:hit.at,position:JSON.stringify(term.getSelectionPosition())};
      return true;
    }
    do {
      const {text,next} = read(row,b);
      const parts = ranges(row,text,next,re,b);
      if (backwards) parts.reverse();
      for (let i=0; i<parts.length;) {
        const a = parts[i++];
        let z = a;
        while (i < parts.length && parts[i].at === a.at) z = parts[i++];
        const from = backwards ? z : a, to = backwards ? a : z;
        const hit = {x:from.x,y:from.y,at:a.at,length:(to.y-from.y)*term.cols + to.end-from.x};
        if (!resume || row !== start || (backwards ? hit.at < prev.at : hit.at > prev.at)) return select(hit);
        wrap ??= hit;
      }
      row = backwards ? first(row ? row-1 : b.length-1,b) : next < b.length ? next : 0;
    } while (row !== start);
    previousFind = undefined;
    if (wrap) return select(wrap);
    if (resume) term.clearSelection();
    return false;
  }
  return {
    find,
    reveal() { if (state) repaint(true); },
    theme(value) { light = value; repaint(); },
    selection() {
      const text = term.getSelection();
      return text.trim() && !/[\r\n\u2028\u2029]/.test(text) && text.length <= 512 ? text : '';
    },
    command({action,generation,query,sensitive,live,id}) {
      if (action === 'start') {
        clear();
        if (!query?.trim() || query.length > 512) return false;
        const expression = new RegExp(query.replace(/[.*+?^$()|[\]\\{}]/g,'\\$&'), sensitive ? 'gu' : 'giu');
        state = {generation,expression,live,initial:true,hits:new Map(),serial:0,adds:[],removes:[],
          expired:false,capped:false,dirty:false,paused:false};
        if (alternate()) flush(state); else schedule();
        return true;
      }
      if (!state || state.generation !== generation) return false;
      if (action === 'clear') clear();
      else if (action === 'jump') return jump(state,id);
      else if (action === 'deselect') deselect(state);
      else if (action === 'pause') state.paused = true;
      else if (action === 'resume') { state.paused=false; state.live=true; written(); }
      return true;
    },
    clear
  };
};
