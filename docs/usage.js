const el = id => document.getElementById(id);
const panel = document.querySelector('.estimator');
const sample = {
  Light: { model: 'Luna', cost: 0.0109007, range: '350–3,000' },
  Balanced: { model: 'Sol', cost: 0.072914, range: '17–180' },
  Deep: { model: 'Astra', cost: 0.299312, range: '18–150' }
};

function estimate(period, count) {
  const start = el(period + '-start');
  const end = el(period + '-end');
  if (!start.validity.valid || !end.validity.valid) return 'Use percentages from 0 to 100.';
  if (!start.value || !end.value || !count) return '';
  const remaining = end.valueAsNumber;
  const delta = start.valueAsNumber - remaining;
  if (delta < 0) return 'Use one period without a reset.';
  if (delta < 2) return 'Try a larger batch. The meter moved less than two points.';
  const left = Math.floor(remaining * count / delta);
  const total = Math.floor(100 * count / delta);
  return 'About ' + left.toLocaleString() + ' more at this pace · ' + total.toLocaleString() + ' per full window.';
}

function recalculate(event) {
  const plus = el('plan').value === 'Plus';
  const selected = sample[el('profile').value];
  const questions = el('questions');
  const count = questions.validity.valid ? questions.valueAsNumber : NaN;
  for (const row of panel.querySelectorAll('[data-plus]')) row.hidden = !plus;
  if (event && (event.target === el('plan') || event.target === el('profile'))) {
    for (const input of panel.querySelectorAll('.meters input')) input.value = '';
  }
  el('equivalent').textContent = count
    ? 'At the sample rate, ' + count.toLocaleString() + (count === 1 ? ' question' : ' questions') +
      ' on ' + el('profile').value + ' ≈ US$' + (selected.cost * count / 6).toFixed(4) + ' API equivalent.'
    : 'Use a whole number of questions from 1 to 1,000,000.';
  el('guide').textContent = plus
    ? 'OpenAI estimates ' + selected.range + ' local Codex messages with ' + selected.model +
      ' per five hours on Plus. A lesson can use several messages.'
    : el('plan').value + ' has a weekly allowance shared between ChatGPT and Codex. There is no general five-hour cap.';
  el('week').textContent = estimate('week', count);
  el('hours').textContent = plus ? estimate('hours', count) : '';
}
panel.addEventListener('input', recalculate);
panel.hidden = false;
recalculate();
