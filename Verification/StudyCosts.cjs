'use strict';

// One row per group of successful user turns. All model rounds count, including tool calls.
const study = require('./StudyWorkload.json');
const assumptions = {
  Light:    { rates: [0.10, 0.01, 0.50], fiveHours: 6.50 },
  Balanced: { rates: [2, 0.10, 10],      fiveHours: 7.80 },
  Deep:     { rates: [8, 0.40, 40],      fiveHours: 17.80 }
};
const profiles = Object.keys(assumptions);
const plans = { Plus: 1, 'Pro 100': 10, 'Pro 200': 20, 'Pro 500': 50 };
const sections = {
  lecture: ['lecture', 'supplement', 'reading'],
  tutorial: ['tutorial', 'solution'],
  midterm: ['midterm', 'review'],
  final: ['final']
};
const modules = 5;
const weeks = 15;

function dollars(profile, [, , input, cached, output], cold = false) {
  const [fresh, read, generated] = assumptions[profile].rates;
  const reused = cold ? 0 : cached;
  return ((input - reused) * fresh + reused * read + output * generated) / 1e6;
}

function forecast(profile) {
  const data = study[profile];
  const cost = (row, cold) => dollars(profile, row, cold);
  const followUp = (kind, cold) => cost(data.followUps[kind], cold) / data.followUps[kind][0];
  function moduleCost(fraction, cold = false) {
    let total = 0;
    for (const [kind, groups] of Object.entries(sections)) {
      for (const group of groups) {
        const sample = data.groups[group];
        const start = cost(sample, cold) / sample[0];
        total += study.prompts[group] * (start + fraction * followUp(kind, cold));
      }
    }
    return total;
  }
  function session(kind, extra) {
    return cost(data.chains[kind]) + extra * followUp(kind);
  }
  const { fiveHours } = assumptions[profile];
  function week(usd) {
    // Community assumptions only. Pro has no general five-hour limit.
    const shares = Object.values(plans).map(factor => 100 * usd / (6 * fiveHours * factor));
    return { usd, shares };
  }
  const perModule = moduleCost(0.5);
  const burst = session('lecture', 15) + session('tutorial', 7);
  const examPair = session('midterm', data.chains.midterm[0]) + session('final', data.chains.final[0]);
  return {
    core: moduleCost(0), perModule, term: perModule * modules,
    typical: week(perModule * modules / weeks),
    detailed: week(moduleCost(1) * modules / weeks),
    cold: week(moduleCost(1, true) * modules / weeks),
    exams: week(examPair * modules),
    burst: { usd: burst, plus: burst * 100 / fiveHours }
  };
}

module.exports = { study, profiles, plans, sections, dollars, forecast };
