// Web Worker: ciężkie obliczenia poza wątkiem interfejsu (backtest, Monte Carlo, samouczenie, testy losowości).
import { compare } from './core/backtest.js';
import { simulate, summarize, MC_NOTE } from './core/montecarlo.js';
import { runCycle, DEFAULT_LEARNING, DEEP_LEARNING } from './core/learning.js';
import { randomnessTests } from './core/stats.js';
import { makeModel } from './core/models.js';
import { CURRENT } from './core/rules.js';

let cancelled = false;
self.onmessage = (ev) => {
  const { id, type, payload } = ev.data;
  if (type === 'cancel') { cancelled = true; return; }
  cancelled = false;
  const progress = (p, label = '') => self.postMessage({ id, progress: p, label });
  try {
    let result;
    if (type === 'backtest') {
      result = compare(payload.configs, payload.draws, payload.config, 0.05, (p, fam) => progress(p, fam), () => cancelled);
    } else if (type === 'montecarlo') {
      const t0 = performance.now();
      const results = payload.strategies.map((s, i) => {
        const dist = makeModel(s.config).distribution(payload.draws, CURRENT);
        const acc = simulate(dist, s.config.family === 'uniform', payload.simulations, payload.tickets, (payload.seed + i * 1000003) >>> 0, CURRENT,
          (p) => progress((i + p) / payload.strategies.length, s.name));
        return summarize(s.name, acc);
      });
      result = { results, seconds: (performance.now() - t0) / 1000, note: MC_NOTE };
    } else if (type === 'learning') {
      const config = payload.deep ? DEEP_LEARNING : { ...DEFAULT_LEARNING, ...(payload.config || {}) };
      result = runCycle(payload.state, payload.draws, { newDraws: payload.newDraws || 0, trigger: payload.trigger, config, progress: (label, p) => progress(p, label), isCancelled: () => cancelled });
    } else if (type === 'randomness') {
      result = randomnessTests(payload.draws);
    } else throw new Error('Nieznane zadanie: ' + type);
    self.postMessage({ id, result, cancelled });
  } catch (e) {
    self.postMessage({ id, error: e.message || String(e) });
  }
};
