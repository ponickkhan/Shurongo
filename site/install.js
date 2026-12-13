for (const button of document.querySelectorAll('.command button')) {
  button.addEventListener('click', async () => {
    const command = button.previousElementSibling;
    try {
      await navigator.clipboard.writeText(command.textContent);
      button.textContent = 'Copied';
    } catch {
      window.getSelection().selectAllChildren(command);
      button.textContent = '⌘C';
    }
    setTimeout(() => { button.textContent = 'Copy'; }, 2000);
  });
}
