export const categories = {
  Housing: ['#4a6ea5', 'home'], Groceries: ['#367d82', 'basket'], Dining: ['#a45b2d', 'dining'],
  Shopping: ['#87599d', 'bag'], Transport: ['#477997', 'car'], Entertainment: ['#947023', 'spark'], Social: ['#8263a1', 'spark'],
  Utilities: ['#687a91', 'bolt'], Health: ['#9c668c', 'heart'], Travel: ['#6264a0', 'plane'],
  Subscriptions: ['#71866d', 'repeat'], Education: ['#947d66', 'book'], Fees: ['#8993a4', 'card'],
  Insurance: ['#7d8b57', 'shield'], 'Personal care': ['#b96d96','heart'], 'Gifts & donations': ['#ba8e57','gift'], Taxes: ['#757b9e','bank'], 'Loan payments': ['#867d96','card'],
  Other: ['#8b96a0', 'dots'], Uncategorized: ['#97a3b1', 'flag'],
  Transfer: ['#63778c', 'repeat'], 'Card payment': ['#63778c', 'card'],
  Rewards: ['#9b742b', 'gift']
};
export const spending = Object.keys(categories).filter(key => !['Transfer', 'Card payment', 'Rewards'].includes(key));
export const spendingGroups = {
  essential:['Housing','Groceries','Utilities','Health','Insurance','Loan payments','Taxes'],
  discretionary:['Dining','Shopping','Entertainment','Travel','Social','Subscriptions','Gifts & donations']
};
export const incomeCategories = ['Income', 'Paycheck', 'Freelance', 'Interest', 'Dividends', 'Benefits', 'Retirement', 'Gifts received', 'Other income'];
for (const key of incomeCategories) categories[key] = ['var(--green)', 'income'];
export const categoriesForKind = kind => ['expense','refund'].includes(kind) ? spending : kind === 'income' ? incomeCategories :
  [{payment:'Card payment',transfer:'Transfer',reward:'Rewards'}[kind]];
export const labels = { expense: 'Purchase', refund: 'Refund', income: 'Income', transfer: 'Transfer', payment: 'Card payment', reward: 'Cash back', unresolved: 'Unresolved movement' };
export const usd = (cents, compact = false) => cents == null ? '—' : new Intl.NumberFormat('en-US', {
  style: 'currency', currency: 'USD', maximumFractionDigits: compact ? 0 : 2
}).format(cents / 100);
export const monthName = (month, short = false) => new Intl.DateTimeFormat('en-US', {
  month: short ? 'short' : 'long', ...(short ? {} : { year: 'numeric' }), timeZone: 'UTC'
}).format(new Date(month + '-01T00:00:00Z'));
export const shift = (month, delta) => {
  const [year, value] = month.split('-').map(Number);
  return new Date(Date.UTC(year, value - 1 + delta, 1)).toISOString().slice(0, 7);
};
export function summarize(transactions) {
  const totals = { income: 0, spend: 0, net: 0, payments: 0, rewards: 0, transfers: 0, purchases: 0, refunds: 0, unresolved: 0, categories: {}, incomeCategories: {} };
  for (const t of transactions) {
    if (t.pending || t.currency !== 'USD') continue;
    if (['expense', 'refund'].includes(t.kind)) {
      const contribution = t.kind === 'expense' ? Math.abs(t.amount) : -Math.abs(t.amount);
      totals.spend += contribution;
      totals.categories[t.category] = (totals.categories[t.category] || 0) + contribution;
      if (t.kind === 'expense') totals.purchases++;
      else totals.refunds += -contribution;
    }
    if (t.kind === 'income') {
      const credited = Math.abs(t.amount);
      totals.income += credited;
      totals.incomeCategories[t.category] = (totals.incomeCategories[t.category] || 0) + credited;
    }
    if (t.kind === 'payment' && t.amount < 0) totals.payments += -t.amount;
    if (t.kind === 'transfer' && t.amount < 0) totals.transfers += -t.amount;
    if (t.kind === 'reward') totals.rewards += t.amount;
    if (t.kind === 'unresolved') totals.unresolved++;
  }
  totals.net = totals.income - totals.spend + totals.rewards;
  return totals;
}
export function budgetLimits(state, month) {
  const limits = { ...state.budgets['*'], ...state.budgets[month] };
  const rollover = {};
  const settings=Object.entries(state.rollover||{}).filter(([category,start])=>limits[category]>0&&start<month&&spending.includes(category));
  if (settings.length) {
    const months=new Map();
    const earliest=settings.map(([,start])=>start).sort()[0];
    for (const row of state.transactions) {
      const key=row.date.slice(0,7);
      if (key<earliest||key>=month) continue;
      if (!months.has(key)) months.set(key,[]);
      months.get(key).push(row);
    }
    const spent=new Map([...months].map(([key,rows])=>[key,summarize(rows).categories]));
    for (const [category,start] of settings) {
      let carry=0;
      for (let key=start;key<month;key=shift(key,1)) {
        const base=state.budgets[key]?.[category]??state.budgets['*']?.[category]??0;
        carry=base>0?Math.max(0,base+carry-(spent.get(key)?.[category]||0)):0;
      }
      if (carry) { limits[category]+=carry; rollover[category]=carry; }
    }
  }
  return {limits,rollover};
}
export function budgetRows(state, month) {
  const {limits,rollover}=budgetLimits(state,month);
  const totals = summarize(state.transactions.filter(t => t.date.startsWith(month)));
  return Object.entries(limits).filter(([key, limit]) => spending.includes(key) && limit > 0).map(([category, limit]) => {
    const spent = totals.categories[category] || 0;
    return { category, limit, spent, rollover:rollover[category]||0, left: limit - spent, pct: Math.round(spent / limit * 100) };
  });
}
export const outsideBudget = (stats, categoriesWithLimits) => stats.spend -
  categoriesWithLimits.reduce((total,category)=>total+(stats.categories[category]||0),0);
