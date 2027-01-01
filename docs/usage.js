'use strict';

(() => {
  const byId = id => document.getElementById(id);
  const form = byId('workload');
  const { estimate, scenarios, profiles, personalShare } = studyModel;
  const money = value => '$' + value.toLocaleString('en-US', {
    minimumFractionDigits: 2, maximumFractionDigits: value < 0.01 ? 4 : value < 0.1 ? 3 : 2
  });
  const percent = value => value.toLocaleString('en-US', { maximumSignificantDigits: 2 }) + '%';
  const count = (value, noun) => value + ' ' + noun + (value === 1 ? '' : 's');
  let selected = 'term';

  function shares(rows) {
    const largest = rows[0].weekly;
    const base = 10 ** Math.floor(Math.log10(largest));
    const scale = [1, 2, 5, 10].find(step => step * base >= largest) * base;
    byId('shares').innerHTML = rows.map(({ name, weekly, peak }) =>
      '<tr><th scope="row">' + name + '</th><td><span class="ratio">' +
      '<i aria-hidden="true" style="--pct:' + (weekly / scale * 100) + '%"></i>' + percent(weekly) +
      '</span></td><td>' + (peak === null ? '—' : percent(peak)) + '</td></tr>'
    ).join('');
    byId('scale').textContent = '0–' + percent(scale) + ' scale';
    const over = rows.filter(row => row.weekly >= 100 || row.peak >= 100);
    byId('capacity').hidden = !over.length;
    byId('capacity').textContent = 'This schedule may reach a limit on ' + over.map(row => row.name).join(', ') + '.';
  }

  function compare(settings) {
    const target = scenarios[selected].profile;
    const chosen = profiles[settings.profile];
    byId('model').textContent = chosen.model;
    byId('advice').textContent = chosen.advice;
    byId('recommended').textContent = 'Suggested for ' + document.querySelector('[data-scenario="' + selected + '"]').textContent.toLowerCase() + ' · ' + target;
    byId('why-profile').textContent = target + ' is our pick for ' + {
      term: 'a mix of lectures and problem sets. Use Light for routine drills and Deep when a proof needs more scrutiny.',
      module: 'working through one subject in depth. Switch to Deep for a hard step after you have tried it yourself.',
      revision: 'repeating exercises with known answers. Switch to Balanced for a new idea or a correction you cannot check.',
      seminar: 'working through proofs with delicate hypotheses. Return to Balanced for short follow-ups.'
    }[selected];
    for (const button of byId('alternatives').querySelectorAll('button')) {
      const profile = button.dataset.profile;
      const row = button.closest('tr');
      const result = estimate({ ...settings, profile });
      button.setAttribute('aria-pressed', String(profile === settings.profile));
      row.cells[1].textContent = money(result.session);
      row.cells[2].textContent = money(result.weekly);
      row.cells[3].textContent = money(result.term);
    }
  }

  function calibrate() {
    const fields = ['count', 'before', 'after'].map(byId);
    const output = byId('personal');
    if (fields.some(field => !field.value)) {
      output.textContent = 'Enter both readings to compare your plan with this schedule.';
      return;
    }
    const scope = byId('modules').valueAsNumber * byId('sessions').valueAsNumber;
    const share = personalShare(...fields.map(field => field.valueAsNumber), scope);
    if (!share || fields.some(field => !field.validity.valid)) {
      output.textContent = 'Use a positive session count and a lower ending percentage with up to two decimal places. Try a longer sample if the meter stayed flat.';
    } else if (!form.checkValidity()) {
      output.textContent = 'Check your schedule above.';
    } else {
      output.textContent = 'At that pace, ' + count(scope, 'session') + ' would use about ' +
        percent(share.weekly) + ' of your week. Your last reading leaves roughly ' +
        count(share.left, 'session') + ' before the weekly reset.';
    }
  }

  function render() {
    const settings = Object.fromEntries(['modules', 'sessions', 'weeks', 'peak', 'reading']
      .map(key => [key, Number(form.elements[key].value)]));
    settings.profile = form.elements.profile.value;
    const maxPeak = settings.modules * settings.sessions;
    const peak = byId('peak');
    peak.max = String(Math.max(1, maxPeak));
    if (maxPeak > 0 && settings.peak > maxPeak && document.activeElement !== peak) {
      peak.value = String(maxPeak);
      settings.peak = maxPeak;
    }
    const valid = form.checkValidity();
    const forecast = byId('forecast');
    const pending = byId('pending');
    if (!valid && !forecast.hidden) pending.style.minHeight = forecast.offsetHeight + 'px';
    forecast.hidden = !valid;
    pending.hidden = valid;
    const preset = scenarios[selected];
    const matches = Object.keys(preset).every(key => settings[key] === preset[key]);
    document.querySelector('[data-scenario="' + selected + '"]').setAttribute('aria-pressed', String(matches));
    byId('comparison').hidden = !valid;
    byId('invalid').hidden = valid;
    calibrate();
    if (!valid) {
      const field = form.querySelector(':invalid');
      byId('invalid').textContent = field.labels[0].textContent.trim() +
        ' must be a whole number from ' + field.min + ' to ' + field.max + '.';
      return;
    }
    const result = estimate(settings);
    const profile = profiles[settings.profile];
    byId('active-profile').textContent = settings.profile;
    byId('weekly').textContent = money(result.weekly);
    const single = settings.modules === 1;
    byId('module-label').textContent = single ? 'Per session' : 'One module';
    byId('per-module').textContent = money(single ? result.session : result.perModule);
    byId('term-cost').textContent = money(result.term);
    byId('term-label').textContent = single ? 'Full module' : 'All ' + count(settings.modules, 'module');
    byId('calculation').textContent = settings.profile + ' costs about ' + money(result.weekly) +
      ' per week. Estimated weekly usage ' + result.usage.map(row => row.name + ' ' + percent(row.weekly)).join(', ');
    byId('volume').textContent = count(result.workload, 'session') + ' · ' + result.prompts +
      ' questions weekly · ' + count(settings.weeks, 'week') + ' total';
    byId('peak-label').textContent = 'Peak use assumes ' + count(settings.peak, 'session') +
      ' in one five-hour window.';
    byId('assumption').textContent = 'For ' + settings.profile + ', the estimate uses ' + money(profile.week) +
      ' of comparable work for a full Plus week and ' + money(profile.fiveHours) +
      ' for five hours, at standard speed. The estimates describe the size of a workload.';
    shares(result.usage);
    compare(settings);
  }

  function choose(scenario) {
    selected = scenario;
    const values = scenarios[selected];
    for (const [name, value] of Object.entries(values)) form.elements[name].value = value;
    for (const button of document.querySelectorAll('[data-scenario]')) {
      button.setAttribute('aria-pressed', String(button.dataset.scenario === selected));
    }
    render();
  }

  byId('alternatives').innerHTML = Object.keys(profiles).map(profile =>
    '<tr><th scope="row"><button data-profile="' + profile + '">' + profile + '</button></th><td></td><td></td><td></td></tr>'
  ).join('');
  byId('alternatives').addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button) return;
    form.elements.profile.value = button.dataset.profile;
    render();
  });
  document.querySelectorAll('[data-scenario]').forEach(button =>
    button.addEventListener('click', () => choose(button.dataset.scenario)));
  form.addEventListener('input', render);
  form.addEventListener('reset', event => { event.preventDefault(); choose(selected); });
  byId('meter').addEventListener('input', calibrate);
  for (const f of [form, byId('meter')]) f.addEventListener('submit', event => event.preventDefault());
  const preset = location.hash.slice(1);
  choose(Object.hasOwn(scenarios, preset) ? preset : selected);
  byId('calculator').hidden = false;
})();
