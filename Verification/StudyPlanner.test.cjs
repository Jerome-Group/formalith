const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { scenarios, profiles, personalShare, estimate, turns } = require('../docs/study-model.js');

function close(actual, expected) {
  assert.ok(Math.abs(actual - expected) < 1e-9, actual + ' vs ' + expected);
}

test('both six-turn workloads reproduce the reported unrounded API costs', () => {
  const fixtures = require('./StudySessions.json');
  const amounts = { Light: 0.01036872, Balanced: 0.1135817, Deep: 0.6068468 };
  assert.deepEqual(fixtures.map(item => item.steps.length), [turns, turns]);
  for (const [profile, total] of Object.entries(amounts)) {
    const example = estimate({ ...scenarios.term, profile });
    close(example.session * fixtures.length, total);
    close(example.weekly, total * 5);
    close(example.term, total * 65);
    assert.equal(example.prompts, 60);
  }
});

test('README costs and allowance percentages match the default scenario', () => {
  const readme = readFileSync(join(__dirname, '..', 'README.md'), 'utf8');
  const result = estimate(scenarios.term);
  for (const profile of Object.keys(profiles)) {
    const { weekly } = estimate({ ...scenarios.term, profile });
    assert.ok(readme.includes('$' + weekly.toFixed(2) + ' ' + profile));
  }
  assert.ok(readme.includes('$' + result.perModule.toFixed(2)));
  for (const row of result.usage) {
    assert.ok(readme.includes(row.name + ' ' + row.weekly.toPrecision(2) + '%'));
    if (row.peak !== null) assert.ok(readme.includes(row.peak.toPrecision(2) + '%'));
  }
});

test('changing the length of a term never consumes extra weekly allowance', () => {
  for (const preset of Object.values(scenarios)) {
    for (const profile of Object.keys(profiles)) {
      const options = { ...preset, profile };
      const result = estimate(options);
      const longer = estimate({ ...options, weeks: options.weeks * 2 });
      close(longer.term, result.term * 2);
      close(result.term, result.perModule * options.modules);
      assert.deepEqual(result.usage, longer.usage);
      assert.deepEqual(result.usage.map(item => item.name), ['Plus', 'Pro 100', 'Pro 200', 'Pro 500']);
      for (const [i, factor] of [1, 10, 20, 50].entries()) {
        close(result.usage[i].weekly * factor, result.usage[0].weekly);
        if (i > 0) assert.equal(result.usage[i].peak, null);
      }
    }
  }
});

test('peak usage depends on concurrent workload, extra context only adds new input', () => {
  const base = estimate(scenarios.term);
  const changed = estimate({ ...scenarios.term, peak: 1 });
  close(changed.usage[0].peak * 2, base.usage[0].peak);
  close(changed.usage[0].weekly, base.usage[0].weekly);
  const reading = estimate({ ...scenarios.term, reading: 4000 });
  close(reading.weekly - base.weekly, 4000 * 60 * 2 / 1e6);
  assert.equal(estimate(scenarios.module).term, base.perModule);
  const heavy = estimate({ ...scenarios.seminar, modules: 20, sessions: 50 });
  assert.ok(heavy.usage[0].weekly > 100);
});

test('reject invalid weeks, impossible time windows and meter resets', () => {
  for (const bad of [{ modules: 2.4 }, { weeks: 0 }, { sessions: -1 }, { peak: 11 },
    { reading: NaN }, { reading: -1 }, { profile: 'unknown' }]) {
    assert.throws(() => estimate({ ...scenarios.term, ...bad }), RangeError);
  }
  for (const args of [[0, 100, 80], [2, 10, 30], [3, 30, 30], [1, 100, -1], [2, 101, 100]]) {
    assert.equal(personalShare(...args, 10), null);
  }
  assert.deepEqual(personalShare(1, 99.9, 99.8, 10), { weekly: 1, left: 998 });
  assert.equal(personalShare(1, 99.904, 99.901, 10), null);
  assert.equal(personalShare(1, 60, 10, NaN), null);
  assert.deepEqual(personalShare(12, 64, 60, 60), { weekly: 20, left: 180 });
});
