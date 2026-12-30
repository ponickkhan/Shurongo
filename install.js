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
const hero = document.querySelector('.hero-art [data-shot=overview]');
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
    image === preview ? document.querySelector('#caption') : null;
  const commit = () => {
    image.dataset.shot = name;
    if (image.getAttribute('src') !== url) image.src = url;
    if (link && image.id !== 'studio-detail') link.href = url;
    if (!button) return;
    image.alt = button.dataset.alt;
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
document.querySelectorAll('[data-film],[data-studio-film]').forEach(link => link.addEventListener('click',event => {
  if (event.metaKey || event.ctrlKey || !modal?.showModal) return;
  event.preventDefault();
  const studio = link.hasAttribute('data-studio-film');
  video.poster = asset(studio ? 'studio-demo' : 'poster','png');
  video.querySelector('track').setAttribute('src',studio ? 'studio-demo.en.vtt' : 'tour.en.vtt');
  video.setAttribute('aria-label',studio ? 'Studio path completion and fuzzy history' : 'Captioned project workflow with sample data');
  video.src = link.href;
  video.hidden = false;
  enlarged.hidden = true;
  description.textContent = studio ? 'Studio · 0:13 · Silent walkthrough with keyboard shortcuts' : 'Shurongo for Mac · 4:12 · Sample project · English captions';
  modal.showModal();
  video.play().catch(() => {});
}));
video?.addEventListener('error',() => {
  if (!video.hidden) description.textContent = 'Video unavailable. Close this window and try again.';
});
modal?.querySelector('.close').addEventListener('click',() => modal.close());
modal?.addEventListener('click',event => { if (event.target === modal) modal.close(); });
modal?.addEventListener('close',() => video.pause());
