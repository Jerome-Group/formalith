'use strict';

// The two rows for each profile are [input including cached reads, cached reads, output].
// See docs/usage.md for measurement details and the separate allowance assumptions.
const studyModel = (() => {
  const profiles = {
    Light: {
      model: 'GPT-6 Luna · Max', rates: [0.10, 0.01, 0.50], samples: [[24838, 3411, 7278], [21751, 3241, 5339]],
      fiveHours: 6.50, week: 39,
      advice: 'Practice familiar exercises with a solution nearby. Check justifications that the tutor skips.'
    },
    Balanced: {
      model: 'GPT-6.2 Sol · Medium', rates: [2, 0.10, 10], samples: [[23447, 3377, 1502], [22006, 3220, 2019]],
      fiveHours: 7.80, week: 46.80,
      advice: 'Start here for new lectures, worked examples and feedback on a first attempt.'
    },
    Deep: {
      model: 'GPT-6.3 Astra · Medium', rates: [8, 0.40, 40], samples: [[26146, 3790, 2137], [27774, 3867, 3705]],
      fiveHours: 17.80, week: 106.80,
      advice: 'Use for delicate proofs and unfamiliar arguments. Check the conclusion against the source.'
    }
  };
  const plans = { Plus: 1, 'Pro 100': 10, 'Pro 200': 20, 'Pro 500': 50 };
  const scenarios = {
    term:     { modules: 5, sessions: 2, weeks: 13, peak: 2, reading: 0, profile: 'Balanced' },
    module:   { modules: 1, sessions: 2, weeks: 13, peak: 1, reading: 0, profile: 'Balanced' },
    revision: { modules: 5, sessions: 4, weeks: 2,  peak: 4, reading: 0, profile: 'Light' },
    seminar:  { modules: 2, sessions: 3, weeks: 10, peak: 2, reading: 12000, profile: 'Deep' }
  };
  const turns = 6;

  function estimate({ modules, sessions, weeks, peak, reading, profile }) {
    const workload = modules * sessions;
    if (![modules, sessions, weeks, peak].every(x => Number.isSafeInteger(x) && x > 0)
        || peak > workload || !Number.isSafeInteger(reading) || reading < 0
        || !Object.hasOwn(profiles, profile)) {
      throw new RangeError('Check the workload and busiest five hours.');
    }
    const { rates, samples, fiveHours, week } = profiles[profile];
    const [inputRate, readRate, outputRate] = rates;
    const costs = samples.map(([input, cached, output]) =>
      ((input - cached + reading * turns) * inputRate + cached * readRate + output * outputRate) / 1e6);
    const session = (costs[0] + costs[1]) / 2;
    const weekly = session * workload;
    const usage = Object.entries(plans).map(([name, factor]) => ({
      name, weekly: 100 * weekly / (week * factor),
      peak: name === 'Plus' ? 100 * peak * session / fiveHours : null
    }));
    return { session, weekly, perModule: session * sessions * weeks, term: weekly * weeks,
      usage, workload, prompts: workload * turns };
  }

  function personalShare(count, before, after, workload) {
    if (!Number.isSafeInteger(count) || count <= 0 || before > 100 || after < 0 ||
        !Number.isFinite(before) || !Number.isFinite(after) || before <= after) return null;
    // Work in hundredths of a point, so 99.9 → 99.8 leaves 998 whole sessions.
    const remaining = Math.round(after * 100);
    const spent = Math.round(before * 100) - remaining;
    if (!spent || !Number.isSafeInteger(workload) || workload <= 0) return null;
    return { weekly: spent * workload / (count * 100), left: Math.floor(remaining * count / spent) };
  }

  return { estimate, personalShare, profiles, scenarios, plans, turns };
})();

if (typeof module !== 'undefined') module.exports = studyModel;
