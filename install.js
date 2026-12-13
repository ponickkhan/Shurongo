for (const button of document.querySelectorAll('.command button')) {
  const label = button.getAttribute('aria-label');
  const original = button.textContent;
  let reset;
  button.addEventListener('click', async () => {
    const command = button.closest('.command').querySelector(button.hasAttribute('data-install-only') ? 'code span' : 'code');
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
document.querySelector('.brand img').decode().catch(() => {});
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
function paint(image) {
  const url = asset(image.dataset.shot,'png');
  if (image.getAttribute('src') !== url) image.src = url;
  image.decode().catch(() => {});
  image.parentElement.href = image.src;
}
function appearance() {
  root.dataset.theme = preference === 'auto' ? (system.matches ? 'dark' : 'light') : preference;
  controls.forEach(b => b.setAttribute('aria-pressed',String(b.dataset.mode === preference)));
  document.querySelectorAll('[data-shot]').forEach(paint);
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
  enlarged.src = link.href;
  enlarged.alt = link.querySelector('img').alt;
  enlarged.hidden = false;
  video.hidden = true;
  description.textContent = enlarged.alt;
  modal.showModal();
}));
document.querySelector('#watch').addEventListener('click',() => {
  video.src = asset('tour','mp4');
  video.hidden = false;
  enlarged.hidden = true;
  description.textContent = 'Search and select connections, use ⌘K to find Port forwarding, see a MySQL greeting check, then explore Files, Share and Account. Sample data.';
  modal.showModal();
  video.play().catch(() => {});
});
modal.querySelector('.close').addEventListener('click',() => modal.close());
modal.addEventListener('click',e => { if (e.target === modal) modal.close(); });
modal.addEventListener('close',() => { video.pause(); });
