'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { study, profiles, sections, plans, forecast, dollars } = require('./StudyCosts.cjs');

function read(name) {
  return fs.readFileSync(path.resolve(__dirname, '..', name), 'utf8');
}
const html = read('docs/usage.html');
const md = read('docs/usage.md');
const readme = read('README.md');
const cost = v => '$' + v.toFixed(2);
const pct = v => Number(v.toFixed(v < 1 ? 2 : 1)) + '%';

test('one chat per item with the same core questions on each profile', () => {
  assert.equal(study.format, 1);
  assert.deepEqual(study.fields, ['turns', 'rounds', 'input', 'cached', 'output', 'seconds']);
  assert.deepEqual(study.chats, { lecture:12, tutorial:12, midterm:14, final:10 });
  assert.equal(Object.values(study.prompts).reduce((a,b) => a+b), 485);
  assert.deepEqual(Object.values(sections).flat().sort(), Object.keys(study.prompts).sort());
  for (const name of profiles) {
    const row = study[name];
    assert.equal(row.match[0], 73);
    assert.equal(row.beginning[0], 12);
    assert.equal(row.late[0], 12);
    assert.ok(row.largestRequest <= 272000);
    for (const category of Object.keys(study.prompts)) {
      assert.equal(row.groups[category][0], study.Balanced.groups[category][0]);
    }
    for (const [kind, groups] of Object.entries(sections)) {
      assert.equal(row.followUps[kind][0], 3);
      for (let i = 0; i < 5; i++) {
        assert.equal(row.chains[kind][i], groups.reduce((v, g) => v + row.groups[g][i], 0));
      }
    }
    for (let i = 0; i < 5; i++) {
      assert.equal(row.match[i], Object.values(row.chains).reduce((v,r) => v+r[i], 0));
    }
    for (const sample of [...Object.values(row.groups), ...Object.values(row.followUps), row.beginning, row.late]) {
      assert.equal(sample.length, 6);
      assert.ok(sample.every(Number.isSafeInteger));
      assert.ok(sample[0] > 0 && sample[1] >= sample[0]);
      assert.ok(sample[2] >= sample[3] && sample[3] >= 0 && sample[4] > 0);
    }
  }
});

test('cache reads replace input, tool rounds count, and the extra Balanced sample stays separate', () => {
  assert.equal(dollars('Balanced', [1, 2, 1000, 800, 30]), .00078);
  assert.equal(dollars('Balanced', [1, 2, 1000, 800, 30], true), .0023);
  assert.deepEqual(profiles.map(p => dollars(p, study[p].match).toFixed(8)), ['0.34271605', '3.46695990', '24.47457880']);
  assert.deepEqual(profiles.map(p => forecast(p).core.toFixed(2)), ['2.08', '20.91', '149.07']);
  assert.equal(study.Balanced.other[0], 49);
  assert.equal(study.Balanced.match[1] + study.Balanced.other[1], 200);
});

function values(id) {
  const raw = html.split('<table id="' + id + '">')[1].split('</tbody>')[0];
  return [...raw.matchAll(/<td>([^<]+)<\/td>/g)].map(m => m[1]);
}

test('the public comparisons stay in sync with the sample, including every plan and workload', () => {
  const rows = profiles.map(forecast);
  assert.doesNotMatch(html, /<(?:form|input|select)\b/);
  for (const key of ['exams', 'detailed', 'cold']) {
    assert.deepEqual(values(key), [
      ...rows.map(r => cost(r[key].usd)),
      ...Object.keys(plans).flatMap((_, i) => rows.map(r => pct(r[key].shares[i])))
    ]);
  }
  assert.deepEqual(values('all-term'), [
    ...rows.map(r => cost(r.perModule)), ...rows.map(r => cost(r.term)), ...rows.map(r => cost(r.typical.usd))
  ]);
  assert.deepEqual(values('burst'), [...rows.map(r => cost(r.burst.usd)), ...rows.map(r => pct(r.burst.plus))]);
  assert.deepEqual(values('measured'), [
    ...Object.keys(sections).flatMap(k => profiles.map(p => cost(dollars(p, study[p].chains[k])))),
    ...profiles.map(p => cost(dollars(p, study[p].match))), ...profiles.map(p => String(study[p].match[1])),
    ...profiles.map(p => (study[p].match[5] / study[p].match[0]).toFixed(1) + ' s')
  ]);
  for (const p of profiles) {
    const row = forecast(p);
    assert.ok(md.includes('| ' + study[p].match[1] + ' | ' + (study[p].match[5] / study[p].match[0]).toFixed(1) + ' s |'));
    const card = html.split('id="tier-' + p.toLowerCase() + '"')[1].split('</article>')[0];
    assert.ok(card.includes('>' + cost(row.typical.usd) + '</strong>'));
    for (const [i, plan] of Object.keys(plans).entries()) {
      const percent = pct(row.typical.shares[i]);
      assert.ok(card.includes('<dt>' + plan + '</dt><dd>' + percent + '</dd>'));
      if (p === 'Balanced') assert.ok(readme.includes(plan + ' ' + percent));
    }
    for (const key of ['typical', 'exams', 'detailed', 'cold']) {
      const { usd, shares } = row[key];
      assert.ok(md.includes([p, cost(usd), ...shares.map(pct)].join(' | ')));
    }
    assert.ok(readme.includes(cost(row.typical.usd) + ' ' + p));
    assert.ok(row.cold.usd > row.detailed.usd && row.detailed.usd > row.typical.usd);
    assert.equal(row.term, 5 * row.perModule);
    assert.equal(row.typical.usd, row.term / 15);
  }
  assert.ok(readme.includes(pct(forecast('Balanced').burst.plus)));
  assert.ok(readme.includes(cost(forecast('Balanced').perModule)));
});
