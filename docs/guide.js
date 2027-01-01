'use strict';

(() => {
  const byId = id => document.getElementById(id);
  const sidebar = document.querySelector('.contents');
  const topics = byId('topics');
  const menu = byId('chapters');
  const compact = matchMedia('(max-width:900px)');
  const chapters = [...document.querySelectorAll('.chapter')].map(section => {
    const link = topics.querySelector('a[href="#' + section.id + '"]');
    const title = section.querySelector('h2').textContent;
    const label = link.textContent;
    const content = section.cloneNode(true);
    for (const power of content.querySelectorAll('sup')) power.replaceWith(power.textContent === '−1' ? '⁻¹' : '^(' + power.textContent + ')');
    for (const control of content.querySelectorAll('.snippet, .formula')) control.remove();
    const body = content.textContent.trim().replace(/\s+/g, ' ');
    return { section, link, title, label, body,
      tags: (section.dataset.keywords + ' ' + label + ' ' + title).toLowerCase() };
  });

  function expand(open) {
    menu.setAttribute('aria-expanded', String(open));
    topics.hidden = compact.matches && !open;
    if (!open) sidebar.scrollTop = 0;
  }
  sidebar.classList.add('ready');
  menu.hidden = false;
  expand(false);
  compact.addEventListener('change', () => expand(false));
  menu.addEventListener('click', () => expand(topics.hidden));
  topics.addEventListener('click', event => {
    if (compact.matches && event.target.closest('a')) expand(false);
  });
  document.addEventListener('click', event => {
    if (compact.matches && !topics.hidden && !sidebar.contains(event.target)) expand(false);
  });

  let active;
  function updateChapter() {
    const line = compact.matches ? 110 : 70;
    const current = chapters.filter(item => item.section.getBoundingClientRect().top <= line).pop();
    if (active === current) return;
    active?.link.removeAttribute('aria-current');
    active = current;
    menu.querySelector('span').textContent = active?.label ?? 'Contents';
    if (!active) return;
    active.link.setAttribute('aria-current', 'location');
    if (!compact.matches) {
      const rect = active.link.getBoundingClientRect();
      const bounds = sidebar.getBoundingClientRect();
      if (rect.bottom > bounds.bottom || rect.top < bounds.top) {
        sidebar.scrollTop += rect.top - bounds.top - bounds.height / 2;
      }
    }
  }
  updateChapter();
  window.addEventListener('scroll', updateChapter, { passive: true });
  window.addEventListener('resize', updateChapter);

  const find = byId('find');
  const dialog = byId('lookup');
  const query = byId('query');
  const hits = byId('hits');
  function search() {
    const terms = query.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
    const scored = chapters.map(item => {
      const text = item.body.toLowerCase();
      const scores = terms.map(term => item.tags.includes(term) ? 3 : text.includes(term) ? 1 : 0);
      return { ...item, score: scores.includes(0) ? -1 : scores.reduce((a, b) => a + b, 0) };
    }).filter(item => item.score >= 0).sort((a, b) => b.score - a.score);

    const results = document.createDocumentFragment();
    for (const { title, section, body } of scored) {
      const link = document.createElement('a');
      link.href = '#' + section.id;
      const name = document.createElement('strong');
      name.textContent = title;
      const excerpt = document.createElement('span');
      const text = body.slice(title.length).trim();
      const index = terms.map(term => text.toLowerCase().indexOf(term)).find(i => i >= 0) || 0;
      const start = index > 58 ? text.lastIndexOf(' ', index - 30) + 1 : 0;
      const end = text.length > start + 144 ? text.lastIndexOf(' ', start + 145) : text.length;
      excerpt.textContent = (start ? '…' : '') + text.slice(start, end) + (end < text.length ? '…' : '');
      link.append(name, excerpt);
      results.append(link);
    }
    hits.replaceChildren(results);
    hits.scrollTop = 0;
    byId('result-count').textContent = scored.length ?
      scored.length + (scored.length === 1 ? ' chapter' : ' chapters') :
      'No matching chapters. Try “pair”, “sketch” or “LaTeX”.';
  }

  function showSearch() {
    expand(false);
    query.value = '';
    search();
    dialog.showModal();
    query.focus();
  }
  if (typeof dialog.showModal === 'function') {
    find.hidden = false;
    find.addEventListener('click', showSearch);
    query.addEventListener('input', search);
    dialog.querySelector('button').addEventListener('click', () => dialog.close());
    dialog.addEventListener('click', event => {
      if (event.target.closest('a')) dialog.close();
      if (event.target !== dialog) return;
      const rect = dialog.getBoundingClientRect();
      if (event.clientX < rect.left || event.clientX > rect.right ||
          event.clientY < rect.top || event.clientY > rect.bottom) dialog.close();
    });
    document.addEventListener('keydown', event => {
      if (event.isComposing) return;
      if (dialog.open) {
        if (event.key === 'Enter' && event.target === query) {
          event.preventDefault();
          hits.querySelector('a')?.click();
        } else if (['ArrowDown', 'ArrowUp'].includes(event.key)) {
          event.preventDefault();
          if (event.key === 'ArrowDown') {
            (event.target === query ? hits.firstElementChild : event.target.nextElementSibling)?.focus();
          } else if (event.target !== query) {
            (event.target.previousElementSibling || query).focus();
          }
        }
        return;
      }
      if (event.key === 'Escape' && compact.matches && !topics.hidden) {
        expand(false);
        menu.focus();
      } else if (event.key === '/' || ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k')) {
        event.preventDefault();
        showSearch();
      }
    });
  }

  for (const block of document.querySelectorAll('.snippet')) {
    const button = block.querySelector('button');
    const code = block.querySelector('code');
    button.hidden = false;
    let restore;
    button.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(code.textContent);
        button.textContent = 'Copied';
      } catch {
        window.getSelection().selectAllChildren(code);
        button.textContent = 'Copy selection';
      }
      clearTimeout(restore);
      restore = setTimeout(() => { button.textContent = 'Copy'; }, 2500);
    });
  }
})();
