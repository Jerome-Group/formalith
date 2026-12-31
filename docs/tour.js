const picker = document.querySelector('.switch');
const screenImage = document.getElementById('screen');
const caption = document.querySelector('figcaption');
const frames = {
  mac: [screenImage.alt, caption.textContent],
  preview: ['A page excerpt floats below the reference in the conversation.',
            'Hover to read the source’s exact wording.'],
  home: ['A dashboard with a goal, a reading path and three connected items.',
         'Resume your current step from the dashboard.'],
  ipad: ['An iPad showing a lesson on left cosets and the cited paper side by side.',
         'Check a step against the original paper on iPad.'],
  iphone: ['An iPhone with the typeset orbit map above the question editor.',
           'Bring a passage into a question on iPhone.']
};
picker.hidden = false;
picker.addEventListener('click', event => {
  const button = event.target.closest('button');
  if (!button) return;
  const view = button.dataset.view;
  const [description, summary] = frames[view];
  for (const item of picker.querySelectorAll('button')) {
    item.setAttribute('aria-pressed', String(item === button));
  }
  screenImage.alt = description;
  screenImage.src = 'assets/' + view + '.webp';
  screenImage.parentElement.href = screenImage.src;
  caption.textContent = summary;
});
