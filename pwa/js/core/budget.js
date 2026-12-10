// Kontrola wydatków. Moduł nie zachęca do gry: brak sugestii „odrabiania strat”, komunikaty neutralne.
export const DEFAULT_COST_PER_LINE = 12.5; // PLN, cena zakładu Eurojackpot w Polsce

const startOf = (unit, now) => {
  const d = new Date(now);
  d.setHours(0, 0, 0, 0);
  if (unit === 'week') { const wd = (d.getDay() + 6) % 7; d.setDate(d.getDate() - wd); }
  if (unit === 'month') d.setDate(1);
  if (unit === 'year') { d.setMonth(0, 1); }
  return d;
};

/** bets: [{date, lines, costPerLine}], wins: [{date, amount}] (date: ISO) */
export function summarizeBudget(bets, wins, monthlyLimit = null, now = new Date()) {
  const cost = (b) => b.lines * b.costPerLine;
  const spent = bets.reduce((a, b) => a + cost(b), 0), won = wins.reduce((a, w) => a + w.amount, 0);
  const spentSince = (u) => { const s = startOf(u, now); return bets.filter((b) => new Date(b.date) >= s && new Date(b.date) <= now).reduce((a, b) => a + cost(b), 0); };
  const month = spentSince('month');
  const monthly = new Map();
  const key = (iso) => iso.slice(0, 7);
  bets.forEach((b) => { const k = key(b.date); const m = monthly.get(k) || { label: k, spent: 0, won: 0 }; m.spent += cost(b); monthly.set(k, m); });
  wins.forEach((w) => { const k = key(w.date); const m = monthly.get(k) || { label: k, spent: 0, won: 0 }; m.won += w.amount; monthly.set(k, m); });
  const used = monthlyLimit > 0 ? month / monthlyLimit : null;
  const exceeded = monthlyLimit > 0 && month > monthlyLimit;
  let message;
  if (exceeded) message = 'Przekroczono miesięczny limit wydatków. Rozważ przerwę w grze do końca miesiąca.';
  else if (used !== null && used >= 0.8) message = `Wykorzystano ${Math.floor(used * 100)}% miesięcznego limitu.`;
  else message = 'Gra losowa ma ujemną wartość oczekiwaną – traktuj wydatki jako koszt rozrywki, nie inwestycję.';
  return { spent, won, balance: won - spent, roi: spent > 0 ? (won - spent) / spent : null, week: spentSince('week'), month, year: spentSince('year'),
    monthlyLimit, used, exceeded, monthly: [...monthly.values()].sort((a, b) => (a.label < b.label ? -1 : 1)), message };
}
