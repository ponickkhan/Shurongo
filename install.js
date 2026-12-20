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
const hero = document.querySelector('.hero-art img');
const overview = { dark: hero.getAttribute('src'), light: hero.dataset.lightSrc };
const system = matchMedia('(prefers-color-scheme: dark)');
const controls = document.querySelectorAll('[data-mode]');
const features = document.querySelectorAll('[data-feature]');
const preview = document.querySelector('#preview');
const modal = document.querySelector('dialog');
const video = modal.querySelector('video');
const enlarged = modal.querySelector('img');
const description = modal.querySelector('p');
let preference = ['light','dark'].includes(savedTheme) ? savedTheme : 'auto';
function asset(name,extension) {
  return name + (root.dataset.theme === 'light' ? '-light' : '') + '.' + extension;
}
const pending = new WeakMap();
function paint(image) {
  const name = image.dataset.shot;
  const url = name === 'overview' ? overview[root.dataset.theme] : asset(name,'png');
  pending.delete(image);
  if (image.getAttribute('src') === url) {
    image.parentElement.href = image.src.startsWith('data:') ? 'overview.png' : image.src;
    return;
  }
  // Keep the current screenshot visible until the replacement is ready.
  const next = new Image();
  pending.set(image, next);
  next.onload = async () => {
    // Keep the previous frame in place while WebKit decodes the replacement.
    if (next.decode) {
      try { await next.decode(); } catch { return; }
    }
    if (pending.get(image) !== next) return;
    pending.delete(image);
    if (image.dataset.nextAlt) image.alt = image.dataset.nextAlt;
    image.src = url;
    image.parentElement.href = image.src.startsWith('data:') ? 'overview.png' : image.src;
  };
  next.onerror = () => {
    if (pending.get(image) !== next) return;
    pending.delete(image);
    // Leave the decoded image in place. The embedded overview works offline.
    if (image.id === 'example') {
      document.querySelector('#step-caption').textContent = 'Preview unavailable. Showing the previous step.';
    }
    if (image === preview) {
      document.querySelector('#caption').textContent = 'Preview unavailable. Try another view.';
    }
  };
  next.src = url;
}
function appearance() {
  root.dataset.theme = preference === 'auto' ? (system.matches ? 'dark' : 'light') : preference;
  controls.forEach(b => b.setAttribute('aria-pressed',String(b.dataset.mode === preference)));
  document.querySelectorAll('[data-shot]').forEach(paint);
  document.querySelectorAll('#watch,.replay').forEach(link => link.href = asset('tour','mp4'));
}
controls.forEach(b => b.addEventListener('click',() => {
  preference = b.dataset.mode;
  try { localStorage.setItem('appearance',preference); } catch {}
  appearance();
}));
system.addEventListener('change',appearance);
appearance();
features.forEach(b => b.addEventListener('click',() => {
  features.forEach(other => other.setAttribute('aria-expanded',String(other === b)));
  const title = b.querySelector('b').firstChild.textContent.trim();
  document.querySelector('#caption').textContent = title;
  preview.alt = title + ' in Shurongo. ' + b.querySelector('span').textContent;
  preview.dataset.shot = b.dataset.feature;
  paint(preview);
}));
document.querySelectorAll('[data-zoom]').forEach(link => link.addEventListener('click',event => {
  if (event.metaKey || event.ctrlKey || !modal.showModal) return;
  event.preventDefault();
  const shot = link.querySelector('img');
  enlarged.src = shot.currentSrc || shot.src;
  enlarged.alt = shot.alt;
  enlarged.hidden = false;
  video.hidden = true;
  description.textContent = enlarged.alt;
  modal.showModal();
}));
document.querySelectorAll('#watch,.replay').forEach(link => link.addEventListener('click',event => {
  if (event.metaKey || event.ctrlKey || !modal.showModal) return;
  event.preventDefault();
  video.poster = asset('projects','png');
  video.src = link.href;
  video.hidden = false;
  enlarged.hidden = true;
  description.textContent = 'Invoice service · Captioned walkthrough using sample data';
  modal.showModal();
  video.play().catch(() => {});
}));
video.addEventListener('error',() => {
  if (!video.hidden) description.textContent = 'Video unavailable. Close this window and read the walkthrough below.';
});
modal.querySelector('.close').addEventListener('click',() => modal.close());
modal.addEventListener('click',e => { if (e.target === modal) modal.close(); });
modal.addEventListener('close',() => { video.pause(); });

const example = document.querySelector('#example');
const steps = Array.from(document.querySelectorAll('[data-step]'));
const stepCaption = document.querySelector('#step-caption');
steps.forEach((button,index) => button.addEventListener('click',() => {
  steps.forEach(item => item.setAttribute('aria-pressed',String(item === button)));
  const label = button.querySelector('b').textContent;
  stepCaption.textContent = '0' + (index+1) + ' / ' + String(steps.length).padStart(2,'0') + ' · ' + label;
  example.dataset.nextAlt = label + '. ' + button.querySelector('span').textContent;
  example.dataset.shot = button.dataset.step;
  paint(example);
}));
