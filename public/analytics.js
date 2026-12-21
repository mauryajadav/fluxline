import { summarize, shift, monthName, budgetLimits, spending, outsideBudget } from './model.js';

const DAY = 86_400_000;
const dateAt = iso => new Date(iso + 'T00:00:00Z');
export const addDays = (iso, days) => new Date(+dateAt(iso) + days * DAY).toISOString().slice(0, 10);
export const dayCount = (start, end) => Math.round((dateAt(end) - dateAt(start)) / DAY) + 1;
export const shortDate = iso => dateAt(iso).toLocaleDateString('en-US', { month:'short', day:'numeric', timeZone:'UTC' });
export const endOfMonth = month => addDays(shift(month, 1) + '-01', -1);
export const rangeName = (start, end) => start === end ? `${shortDate(start)}, ${start.slice(0,4)}` :
  `${shortDate(start)}${start.slice(0,4) !== end.slice(0,4) ? ', ' + start.slice(0,4) : ''} – ${shortDate(end)}, ${end.slice(0,4)}`;
export const inRange = (rows, start, end) => rows.filter(t => t.date >= start && t.date <= end);
const spendingAverageMonths = 3;

export function averagePriorSpending(month, firstRecord, days, spentThrough) {
  const amounts = [];
  for (let offset=1; offset<=spendingAverageMonths; offset++) {
    const priorMonth=shift(month,-offset), start=priorMonth+'-01', end=endOfMonth(priorMonth);
    if (!firstRecord || firstRecord>start) break;
    const through=days===null ? end : [end,addDays(start,days-1)].sort()[0];
    amounts.push(spentThrough(priorMonth,through));
  }
  return amounts.length>=2 ? Math.round(amounts.reduce((sum,amount)=>sum+amount,0)/amounts.length) : null;
}

export function periodBounds(mode, anchor) {
  const month = anchor.slice(0, 7), year = anchor.slice(0, 4);
  if (mode === 'year') return [year + '-01-01', year + '-12-31'];
  if (mode === 'month') return [month + '-01', endOfMonth(month)];
  if (mode === 'week') {
    const monday = addDays(anchor, -((dateAt(anchor).getUTCDay() + 6) % 7));
    return [monday, addDays(monday, 6)];
  }
  return [anchor, anchor];
}

export function stepPeriod(mode, anchor, step) {
  if (mode === 'year' || mode === 'month') return shift(anchor.slice(0, 7), (mode === 'year' ? 12 : 1) * step) + '-01';
  return addDays(anchor, (mode === 'week' ? 7 : 1) * step);
}

export function report(rows, mode, anchor, today, custom) {
  const [start, end] = mode === 'custom' ? custom : periodBounds(mode, anchor);
  const through = end < today ? end : today;
  const priorAnchor = mode === 'custom' ? addDays(start, -dayCount(start,end)) : stepPeriod(mode, start, -1);
  const [priorStart, priorEnd] = mode === 'custom' ? [priorAnchor, addDays(start, -1)] : periodBounds(mode, priorAnchor);
  const elapsed = dayCount(start, through);
  const priorThrough = through !== end ? [priorEnd, addDays(priorStart, elapsed - 1)].sort()[0] : priorEnd;
  const selected = inRange(rows, start, through), previous = inRange(rows, priorStart, priorThrough);
  const stats = summarize(selected), prior = summarize(previous);
  const purchases = selected.filter(t => !t.pending && t.currency === 'USD' && t.kind === 'expense')
    .map(t => -t.amount).sort((a,b) => a-b);
  const median = purchases.length ? Math.round((purchases[Math.floor((purchases.length - 1)/2)] +
    purchases[Math.floor(purchases.length/2)]) / 2) : null;
  const p90 = purchases.length ? purchases[Math.ceil(purchases.length*0.9)-1] : null;
  const count = {day:14,week:12,month:12,year:5}[mode];
  let periods;
  if (mode === 'custom') {
    const width = dayCount(start, end);
    const step = width <= 31 ? 1 : width <= 126 ? 7 : Math.ceil(width / 18);
    periods = Array.from({length:Math.ceil(width/step)}, (_, index) => {
      const first = addDays(start, index * step);
      return [first, [end, addDays(first, step-1)].sort()[0]];
    });
  } else {
    periods = Array.from({length:count}, (_, index) => periodBounds(mode, stepPeriod(mode, anchor, index-count+1)));
  }
  const firstRecord = rows.reduce((min,t) => !t.pending && t.currency === 'USD' && (!min || t.date < min) ? t.date : min, '');
  const series = periods.map(([first,last]) => {
    const final = last < today ? last : today;
    return { ...summarize(inRange(rows,first,final)), key:first, start:first, end:final,
      label:mode === 'year' ? first.slice(0,4) : mode === 'month' ? monthName(first.slice(0,7),true) : shortDate(first),
      name:rangeName(first, final), missing:!firstRecord || final < firstRecord };
  });
  return { start,end,through, priorStart,priorThrough, selected,stats,prior,median,p90,firstRecord,
    hasPrior:Boolean(firstRecord && priorThrough >= firstRecord), days:elapsed, series };
}

export function merchantBreakdown(rows, kind) {
  const groups = new Map();
  for (const t of rows) {
    if (t.pending || t.currency !== 'USD' || t.kind !== kind) continue;
    const key = t.rule_key || t.merchant;
    const group = groups.get(key) || { key, label:t.merchant, category:t.category, total:0, count:0, rows:[] };
    group.total += Math.abs(t.amount);
    group.count += 1;
    group.rows.push(t);
    groups.set(key,group);
  }
  return [...groups.values()].sort((a,b) => b.total-a.total);
}

const billCategories = ['Housing','Utilities','Insurance','Loan payments'];
const recurringProviders = [
  ['Apple billing', /\b(?:apple\.com\/bill|itunes\.com\/bill|apple services|icloud)\b/i, 'billing'],
  ['Verizon', /\b(?:verizon|vzw)\b/i, 'bill'],
  ['Comcast / Xfinity', /\b(?:comcast|xfinity)\b/i, 'bill'],
  ['AT&T', /\bat[ &]t\b/i, 'bill'],
  ['T-Mobile', /\bt[ -]mobile\b/i, 'bill'],
  ['Netflix', /\bnetflix\b/i, 'service'],
  ['Spotify', /\bspotify\b/i, 'service'],
  ['Hulu', /\bhulu\b/i, 'service'],
  ['Disney+', /\bdisney(?:plus|\s*\+)/i, 'service'],
  ['YouTube', /\byoutube(?: premium| music| tv)\b/i, 'service'],
  ['Audible', /\baudible\b/i, 'service'],
  ['Adobe', /\badobe\b/i, 'service'],
  ['Patreon', /\bpatreon\b/i, 'service'],
  ['Dropbox', /\bdropbox\b/i, 'service'],
  ['Microsoft 365', /\bmicrosoft\s*365\b/i, 'service'],
  ['ChatGPT / OpenAI', /\b(?:chatgpt|openai)\b/i, 'billing']
];
const distance = (a,b) => Math.abs(dayCount(a,b)-1);
function billingDate(date, offset) {
  const original = date.slice(0,7), month = shift(original,offset);
  const last = endOfMonth(month);
  const day = date === endOfMonth(original) ? last.slice(-2) : date.slice(-2);
  return month+'-'+(day <= last.slice(-2) ? day : last.slice(-2));
}
const similarCharge = (a,b) => Math.abs(a-b) <= Math.max(100,Math.min(a,b)*.08);

export function recurringPayments(rows, through) {
  const groups = new Map();
  for (const t of inRange(rows,addDays(through,-179),through)) {
    if (t.pending || t.currency !== 'USD' || t.kind !== 'expense' || t.amount >= 0) continue;
    const description = [t.merchant,t.original,t.raw?.merchant_name].filter(Boolean).join(' ');
    const provider = recurringProviders.find(([,pattern])=>pattern.test(description));
    const [label,,type] = provider || [t.merchant,null,billCategories.includes(t.category)?'bill':'generic'];
    // Known billing platforms can switch cards. Keep generic merchants and utility accounts separate.
    const key = JSON.stringify([type,provider?label:t.rule_key || t.merchant,
      type==='billing' || type==='service' ? '' : t.account]);
    if (!groups.has(key)) groups.set(key,{label,type,provider:Boolean(provider),entries:[]});
    groups.get(key).entries.push(t);
  }
  return [...groups.entries()].flatMap(([groupKey,{label,type,provider,entries}]) => {
    const cycles = new Map();
    for (const t of entries) {
      const key = type==='bill' ? t.date : t.id;
      if (!cycles.has(key)) cycles.set(key,{date:t.date,amount:0,rows:[]});
      const cycle=cycles.get(key);
      cycle.amount -= t.amount;
      cycle.rows.push(t);
    }
    const remaining = [...cycles.values()].sort((a,b)=>b.date.localeCompare(a.date));
    const result = [];
    while (remaining.length>=2) {
      const candidates = remaining.map(anchor => {
        const matches = [anchor];
        for (let offset=1; offset<=5; offset++) {
          const expected = billingDate(anchor.date,-offset);
          const nearby = remaining.filter(p=>distance(p.date,expected)<=5 &&
            (type!=='generic' || similarCharge(anchor.amount,p.amount)));
          nearby.sort((a,b)=>distance(a.date,expected)-distance(b.date,expected) ||
            Math.abs(a.amount-anchor.amount)-Math.abs(b.amount-anchor.amount));
          if (nearby.length) matches.push(nearby[0]);
          if (matches.length===4) break;
        }
        return matches;
      }).filter(matches => {
        if (matches.length===2) return provider &&
          distance(matches[1].date,billingDate(matches[0].date,-1))<=5;
        if (matches.length<3) return false;
        if (type!=='generic') return true;
        const first = matches.at(-1).date, last = matches[0].date;
        const extraCharge = remaining.some(p=>p.date>=first&&p.date<=last&&
          similarCharge(p.amount,matches[0].amount)&&!matches.includes(p));
        return !extraCharge &&
          matches.slice(1).every((p,i)=>distance(p.date,matches[i].date)>=24&&distance(p.date,matches[i].date)<=38);
      });
      candidates.sort((a,b)=>b.length-a.length || b[0].date.localeCompare(a[0].date));
      const matches = candidates[0];
      if (!matches) break;
      const {date:latest} = matches[0], tentative = matches.length===2;
      const matchedRows = matches.flatMap(p=>p.rows);
      const mostRecentExpected = billingDate(latest,1);
      const stale = dayCount(mostRecentExpected,through)>14;
      const isBill = type==='bill';
      const categorized = matchedRows.every(t=>t.category==='Subscriptions');
      const needsCategory = matchedRows.filter(t=>t.category!=='Subscriptions');
      const suggestSubscription = !isBill && needsCategory.length>0 &&
        needsCategory.every(t=>!t.correction && t.decision!=='Merchant rule');
      const amount = Math.round(matches.reduce((sum,p)=>sum+p.amount,0)/matches.length);
      const previousCycle=matches[1];
      const priceChange=matches[0].rows.length===previousCycle.rows.length &&
        distance(previousCycle.date,billingDate(latest,-1))<=5 ? matches[0].amount-previousCycle.amount : null;
      const key = JSON.stringify([groupKey,matchedRows.map(t=>t.id).sort()]);
      result.push({key,label,accounts:[...new Set(matchedRows.map(t=>t.account))],rows:matchedRows,
        latest,amount,priceChange,next:stale?null:mostRecentExpected,cycles:matches.length,tentative,stale,
        isBill,isSubscription:!isBill && (categorized || type==='service'),suggestSubscription,
        cadence:stale?'Past monthly pattern':tentative?'Possible monthly pattern':'Monthly pattern'});
      for (const cycle of matches) remaining.splice(remaining.indexOf(cycle),1);
    }
    const unmatched = remaining.flatMap(c=>c.rows).filter(t=>t.category==='Subscriptions').slice(0,4);
    if (!result.length && unmatched.length) result.push({
      key:groupKey,label,accounts:[...new Set(unmatched.map(t=>t.account))],rows:unmatched,
      latest:unmatched[0].date,amount:-unmatched[0].amount,next:null,cycles:0,isSubscription:true,
      suggestSubscription:false,cadence:'Billing cadence unverified'
    });
    return result;
  }).sort((a,b) => (a.next || '9999').localeCompare(b.next || '9999') || b.latest.localeCompare(a.latest));
}

export function budgetHistory(state, month, today, category, count) {
  const totalsByMonth = new Map();
  const firstMonth = shift(month,1-count);
  const firstRecord = state.transactions.reduce((first,t)=>
    !t.pending && t.currency==='USD' && (!first || t.date<first) ? t.date : first,'');
  const lookupStart = shift(firstMonth,-spendingAverageMonths)+'-01';
  for (const row of inRange(state.transactions,lookupStart,[today,endOfMonth(month)].sort()[0])) {
    const key = row.date.slice(0,7);
    if (!totalsByMonth.has(key)) totalsByMonth.set(key,[]);
    totalsByMonth.get(key).push(row);
  }
  const monthlyLimits = new Map();
  const limitsFor = key => {
    if (!monthlyLimits.has(key)) monthlyLimits.set(key,budgetLimits(state,key).limits);
    return monthlyLimits.get(key);
  };
  const spentThrough = (key,through) => {
    const rows = totalsByMonth.get(key) || [];
    const stats = summarize(rows.filter(t=>t.date<=through));
    if (category==='__other') {
      const limits=limitsFor(key);
      return outsideBudget(stats,spending.filter(name=>limits[name]>0));
    }
    return category ? stats.categories[category] || 0 : stats.spend;
  };
  return Array.from({length:count},(_,i) => {
    const key=shift(firstMonth,i), start=key+'-01', monthEnd=endOfMonth(key), end=[monthEnd,today].sort()[0];
    const limit=limitsFor(key)[category || '__overall'] || null;
    const spent=spentThrough(key,end);
    const average=averagePriorSpending(key,firstRecord,end===monthEnd?null:dayCount(start,end),spentThrough);
    return { key,start,end,spent,limit,average,left:limit===null ? null : limit-spent,missing:!firstRecord||end<firstRecord };
  });
}

export function upcomingPayments(state, today, days = 30) {
  const through = addDays(today, days-1);
  const cards = state.accounts.flatMap(account => {
    const liability = account.liability;
    const due = liability?.next_payment_due_date;
    if (account.type !== 'credit' || typeof due !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(due) ||
      due < today || due > through) return [];
    const minimum = liability.minimum_payment_amount;
    return [{key:account.id, label:account.name, due, type:'card', currency:account.currency,
      amount:Number.isFinite(minimum) ? Math.round(minimum*100) : null}];
  });
  const recurring = recurringPayments(state.transactions,today)
    .filter(payment=>payment.next>=today && payment.next<=through)
    .map(payment=>({key:payment.key,label:payment.label,due:payment.next,type:'estimate',currency:'USD',
      amount:payment.amount,tentative:payment.tentative||(!payment.isBill&&!payment.isSubscription)}));
  return [...cards,...recurring].sort((a,b)=>a.due.localeCompare(b.due)||a.label.localeCompare(b.label));
}

export function balanceTotals(entries) {
  const totals={assets:0,liabilities:0,liquid:0,net:0};
  for (const entry of entries) {
    const debt=['credit','loan'].includes(entry.kind);
    const equity=debt?-entry.cents:entry.cents;
    totals.assets+=Math.max(0,equity);
    totals.liabilities+=Math.max(0,-equity);
    if (['checking','savings'].includes(entry.kind)) totals.liquid+=Math.max(0,equity);
    totals.net+=equity;
  }
  return totals;
}

export function currentBalances(accounts) {
  return accounts.filter(a=>a.currency==='USD'&&Number.isFinite(a.balance))
    .map(a=>({id:a.id,name:a.name,kind:a.type,cents:a.balance,observed_at:a.balance_at}));
}

export function monthlyResults(rows, through, count = 12) {
  const first = rows.reduce((min,t)=>!t.pending&&t.currency==='USD'&&t.date<=through&&(!min||t.date<min)?t.date:min,'');
  return Array.from({length:count},(_,i)=>{
    const month=shift(through.slice(0,7),i-count+1), start=month+'-01', end=[endOfMonth(month),through].sort()[0];
    return {...summarize(inRange(rows,start,end)),month,start,end,missing:!first||end<first,complete:Boolean(first&&first<=start&&end===endOfMonth(month))};
  });
}

export function projection(start, monthly, years, annualPercent) {
  const periods=years*12;
  const rate=Math.expm1(Math.log1p(annualPercent/100)/12);
  const growth=Math.expm1(periods*Math.log1p(rate));
  const deposits=monthly*(rate===0?periods:growth/rate);
  return {value:Math.round(start*(1+growth)+deposits),contributions:start+monthly*periods};
}

export function committedExpenses(payments, today) {
  const current=payments.filter(p=>p.next && p.next>=today && !p.tentative &&
    (p.isSubscription || p.isBill));
  const total=current.reduce((sum,p)=>sum+p.amount,0);
  const subscriptions=current.filter(p=>p.isSubscription).reduce((sum,p)=>sum+p.amount,0);
  return {total,subscriptions,annualSubscriptions:subscriptions*12};
}

export function spendingBaseline(rows, month) {
  const periods=monthlyResults(rows,addDays(month+'-01',-1),3).filter(m=>m.complete);
  return {count:periods.length, amounts:Object.fromEntries([...new Set(periods.flatMap(m=>Object.keys(m.categories)))].map(key=>
    [key,Math.round(periods.reduce((sum,m)=>sum+(m.categories[key]||0),0)/periods.length)]))};
}
