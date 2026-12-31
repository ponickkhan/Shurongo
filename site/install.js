for (const button of document.querySelectorAll('.command button')) {
  const label = button.getAttribute('aria-label');
  const original = button.textContent;
  let reset;
  button.addEventListener('click', async () => {
    const command = button.closest('.command').querySelector('code');
    try {
      await navigator.clipboard.writeText(command.textContent);
      button.textContent = 'Copied';
    } catch {
      window.getSelection().selectAllChildren(command);
      button.textContent = '⌘C';
    }
    button.setAttribute('aria-label',button.textContent === 'Copied' ? 'Copied' : 'Selection ready. Press Command C');
    clearTimeout(reset);
    reset = setTimeout(() => {
      button.textContent = original;
      button.setAttribute('aria-label',label);
    }, 2000);
  });
}

const root = document.documentElement;
const hero = document.querySelector('.hero-art [data-shot=poster]');
const overview = hero ? {dark: hero.getAttribute('src'), light: hero.dataset.lightSrc} : null;
const system = matchMedia('(prefers-color-scheme: dark)');
const controls = document.querySelectorAll('[data-mode]');
const preview = document.querySelector('#preview');
const example = document.querySelector('#example');
const modal = document.querySelector('dialog');
const video = modal?.querySelector('video');
const enlarged = modal?.querySelector('img');
const description = modal?.querySelector('p');
let preference = ['light','dark'].includes(savedTheme) ? savedTheme : 'auto';
function asset(name,extension) {
  return name + (root.dataset.theme === 'light' ? '-light' : '') + '.' + extension;
}

// Keep the previous frame visible while loading a new theme or tab.
const browse = document.querySelector('#browse');
if (browse) {
  const views = [...document.querySelectorAll('[data-feature]')];
  views.forEach(button => browse.add(new Option(button.textContent, button.dataset.feature)));
  browse.addEventListener('change', () => views[browse.selectedIndex].click());
  document.querySelectorAll('[data-browse]').forEach(button => button.addEventListener('click', () => {
    browse.selectedIndex = (browse.selectedIndex + Number(button.dataset.browse) + views.length) % views.length;
    views[browse.selectedIndex].click();
  }));
}
const pending = new WeakMap();
function paint(image, name = image.dataset.shot, button = null) {
  const url = image === hero ? overview[root.dataset.theme] : asset(name,'png');
  const link = image.closest('[data-zoom],.examples a');
  const caption = image === example ? document.querySelector('#step-caption') :
    image.id === 'studio-view' ? document.querySelector('#studio-caption') :
    image === preview ? document.querySelector('#caption') : null;
  const commit = () => {
    image.dataset.shot = name;
    if (image.getAttribute('src') !== url) image.src = url;
    if (link && image.id !== 'studio-detail') link.href = url;
    if (!button) return;
    image.alt = button.dataset.alt;
    if (link && link.hasAttribute('aria-label')) link.setAttribute('aria-label','Enlarge '+image.alt);
    if (image === preview) link.className = button.dataset.frame || 'app-window';
    caption.textContent = button.dataset.description || button.querySelector('span').textContent;
    if (button.dataset.feature && browse) browse.value = name;
    button.parentElement.querySelectorAll('button').forEach(b => b.setAttribute('aria-pressed', String(b === button)));
  };
  pending.delete(image);
  if (image.getAttribute('src') === url) { commit(); return; }
  const next = new Image();
  pending.set(image, next);
  const unavailable = () => {
    if (pending.get(image) !== next) return;
    pending.delete(image);
    if (caption) caption.textContent = 'Preview unavailable. Showing the previous view.';
  };
  next.onerror = unavailable;
  next.onload = async () => {
    if (next.decode) {
      try { await next.decode(); } catch { unavailable(); return; }
    }
    if (pending.get(image) !== next) return;
    pending.delete(image);
    commit();
  };
  next.src = url;
}
function appearance() {
  root.dataset.theme = preference === 'auto' ? (system.matches ? 'dark' : 'light') : preference;
  controls.forEach(b => b.setAttribute('aria-pressed',String(b.dataset.mode === preference)));
  document.querySelectorAll('[data-shot]').forEach(image => paint(image));
  document.querySelectorAll('[data-work-film]').forEach(link => link.href = asset('studio-work','mp4'));
  document.querySelectorAll('[data-studio-film]').forEach(link => link.href = asset('studio-demo','mp4'));
  document.querySelectorAll('[data-film]').forEach(link => link.href = asset('tour','mp4'));
}
controls.forEach(b => b.addEventListener('click',() => {
  preference = b.dataset.mode;
  try { localStorage.setItem('appearance',preference); } catch {}
  appearance();
}));
system.addEventListener('change',appearance);
appearance();
for (const button of document.querySelectorAll('[data-work]')) {
  button.addEventListener('click', () => paint(document.getElementById('studio-view'), button.dataset.work, button));
}
for (const button of document.querySelectorAll('[data-step],[data-feature]')) {
  button.addEventListener('click',() => {
    const {step,feature} = button.dataset;
    paint(step ? example : preview,step || feature,button);
  });
}
document.querySelectorAll('[data-zoom]').forEach(link => link.addEventListener('click',event => {
  if (event.metaKey || event.ctrlKey || !modal?.showModal) return;
  event.preventDefault();
  const shot = link.querySelector('img');
  enlarged.src = shot.currentSrc || shot.src;
  enlarged.alt = shot.alt;
  enlarged.hidden = false;
  video.hidden = true;
  description.textContent = enlarged.alt;
  modal.showModal();
}));
document.querySelectorAll('[data-film],[data-studio-film],[data-work-film]').forEach(link => link.addEventListener('click',event => {
  if (event.metaKey || event.ctrlKey || !modal?.showModal) return;
  event.preventDefault();
  const studio = link.hasAttribute('data-studio-film');
  const workspace = link.hasAttribute('data-work-film');
  video.poster = asset(workspace ? 'studio-poster' : studio ? 'studio-demo' : 'poster','png');
  video.querySelector('track').setAttribute('src',workspace ? 'studio-work.en.vtt' : studio ? 'studio-demo.en.vtt' : 'tour.en.vtt');
  video.setAttribute('aria-label',workspace ? 'Shurongo Studio with split editors, a saved draft and Git' : studio ? 'Studio terminal path completion and fuzzy history' : 'Shurongo product film with English captions');
  video.src = link.href;
  video.hidden = false;
  enlarged.hidden = true;
  description.textContent = workspace ? 'Studio editor · 0:15 · Screen recording with sound and English captions' : studio ? 'Studio terminal · 0:13 · Silent walkthrough with keyboard shortcuts' : 'Shurongo · 1:05 · Simulated connections and scripted AI replies';
  video.querySelector('track').default = studio;
  modal.showModal();
  video.play().catch(() => {});
}));
video?.addEventListener('error',() => {
  if (!video.hidden) description.textContent = 'Video unavailable. Close this window and try again.';
});
modal?.querySelector('.close').addEventListener('click',() => modal.close());
modal?.addEventListener('click',event => { if (event.target === modal) modal.close(); });
modal?.addEventListener('close',() => video.pause());

const navButton = document.querySelector('.mobile-nav');
const header = navButton.closest('header');
function toggleNav(open) {
  header.classList.toggle('open',open);
  navButton.setAttribute('aria-expanded',String(open));
}
navButton.addEventListener('click',() => toggleNav(!header.classList.contains('open')));
document.addEventListener('click', event => {
  if (!header.contains(event.target) || event.target.closest('nav a')) toggleNav(false);
});
document.addEventListener('keydown',event => {
  if (event.key==='Escape' && header.classList.contains('open')) {toggleNav(false);navButton.focus();}
});
const flow = document.getElementById('flow');
if (flow) {
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const graphButton = document.getElementById('show-graph');
  const replay = document.getElementById('replay');
  const note = document.getElementById('run-copy');
  const still = document.getElementById('still');
  const nodes = [...flow.querySelectorAll('.node')];
  const names = {working:'Running',repair:'Retrying',waiting:'Waiting',done:'Verified'};
  const stages = [
    [0, ['working','working','working','waiting','waiting'], 'Three tasks start in separate Git worktrees.'],
    [2150, ['done','repair','done','waiting','waiting'], 'The JSON check failed. Studio tries one repair within the original file permissions.'],
    [5100, ['done','done','done','working','waiting'], 'All three exporters passed. The next task can connect them.'],
    [7550, ['done','done','done','done','working'], 'Studio runs the tests against the combined changes.'],
    [9900, ['done','done','done','done','done'], note.textContent]
  ];
  let timer, due, remaining = 0, next = 0;
  const control = text => {
    replay.querySelector('span').textContent=text;
    replay.setAttribute('aria-label',text+' task graph');
    replay.querySelector('svg').style.display = text === 'Replay' ? '' : 'none';
  };
  function stop() {
    if (timer !== undefined) remaining = Math.max(1, due - performance.now());
    flow.toggleAttribute('data-paused', true);
    clearTimeout(timer);
    timer = undefined;
    control(next ? 'Resume' : 'Replay');
  }
  function play(delay) {
    flow.removeAttribute('data-paused');
    control('Pause');
    due = performance.now()+delay;
    timer = setTimeout(() => display(next), delay);
  }
  function display(index) {
    remaining = 0;
    timer = undefined;
    const [, states, copy] = stages[index];
    nodes.forEach((node, i) => {
      node.dataset.phase = states[i];
      node.querySelector('small').textContent = names[states[i]];
    });
    flow.querySelectorAll('[data-link]').forEach(path => path.dataset.active = String(states[Number(path.dataset.link)-1]==='done'));
    note.textContent = copy;
    next = (index+1)%stages.length;
    if (!next) {stop();return;}
    if (reduced.matches) {control('Next step');return;}
    play(stages[next][0]-stages[index][0]);
  }
  function selectGraph(show) {
    flow.hidden = !show;
    still.hidden = show;
    graphButton.setAttribute('aria-pressed',String(show));
    if (show) {
      pending.delete(document.getElementById('studio-view'));
      document.querySelectorAll('[data-work]').forEach(b => b.setAttribute('aria-pressed','false'));
    } else {stop();}
  }
  const observer = new IntersectionObserver(entries => {
    if (entries[0].isIntersecting && !flow.hidden && !reduced.matches) {
      observer.disconnect();display(0);
    }
  },{threshold:0.45});
  observer.observe(flow);
  graphButton.addEventListener('click',() => {
    observer.disconnect();selectGraph(true);stop();
    if (!reduced.matches) display(0);
  });
  document.querySelectorAll('[data-work]').forEach(b=>b.addEventListener('click',()=>selectGraph(false)));
  replay.addEventListener('click',() => {
    observer.disconnect();
    if (timer !== undefined) stop();
    else if (remaining && !reduced.matches) play(remaining);
    else display(next);
  });
  document.addEventListener('visibilitychange',() => {
    if (document.hidden && timer !== undefined) stop();
  });
  reduced.addEventListener('change',()=>{stop();display(stages.length-1);});
  control(reduced.matches ? 'Step through' : 'Replay');
}
// A pair of fine silk curves continues the motion from the film.
const silk = document.querySelector('.strand-group');
if (silk) {
  const paths=[];
  for (let i=0;i<50;i++) {
    const f=i/49;
    paths.push('M-80 '+(87+293*f)+' C245 '+(769-730*f)+' 560 '+(110+422*f)+' 997 454 S1450 '+(765-687*f)+' 1680 '+(63+390*f));
    paths.push('M-80 '+(505-151*f)+' C339 '+(855-493*f)+' 567 605 1013 433 S1420 '+(398+450*f)+' 1670 '+(15+215*f));
  }
  for (const d of paths) {
    const line = document.createElementNS('http://www.w3.org/2000/svg','path');
    line.setAttribute('d',d);silk.append(line);
  }
}
