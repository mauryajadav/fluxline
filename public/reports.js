import { spending, spendingGroups, incomeCategories, summarize, monthName } from './model.js';
import { report, periodBounds, addDays, dayCount, endOfMonth, shortDate, rangeName, inRange, merchantBreakdown, recurringPayments, budgetHistory, committedExpenses, monthlyResults, averagePriorSpending } from './analytics.js';
import { esc, icon, dot, badge, fmt, chart, panel, empty, option, amountTone, metricCard, rankedBars, cat, cashFlowLegend } from './ui.js';

export const dateDrill = (kind, values, value = '', account = '') =>
  `data-drill="${esc(kind)}" data-value="${esc(value)}" data-start="${values[0]}" data-end="${values[1]}" data-account="${esc(account)}"`;
const modes = [['day','Daily'],['week','Weekly'],['month','Monthly'],['year','Yearly'],['custom','Custom']];
const incomeLabel = key => key === 'Income' ? 'General income' : key;
export function incomeFlow(stats,range,account,money,hidden) {
  const categories=Object.entries(stats.categories).filter(([,amount])=>amount!==0)
    .sort((a,b)=>Math.abs(b[1])-Math.abs(a[1])||a[0].localeCompare(b[0]))
    .map(([category,value])=>({label:category,value,kind:'category',category,color:cat(category)[0]}));
  const sources=[
    {label:'Income',value:stats.income,kind:'income',color:'var(--green-chart)'},
    {label:'Cash rewards',value:stats.rewards,kind:'reward',color:'#6aa287'},
    ...categories.filter(n=>n.value<0).map(n=>({...n,label:n.label+' credits',value:-n.value})),
    {label:'Cash shortfall',value:-stats.net,kind:'cash',color:'#8a98ad'}
  ].filter(n=>n.value>0);
  const uses=[
    ...categories.filter(n=>n.value>0),
    {label:'Reward reversals',value:-stats.rewards,kind:'reward',color:'#759c89'},
    {label:'Net cash flow',value:stats.net,kind:'cash',color:'var(--primary)'}
  ].filter(n=>n.value>0);
  const total=sources.reduce((sum,n)=>sum+n.value,0);
  if (!total) return panel('Income distribution',rangeName(...range),'',empty('No posted cash-flow activity'));
  const rowHeight=44, height=uses.length*rowHeight;
  const scale=(rowHeight-6)/Math.max(...uses.map(n=>n.value),...sources.map(n=>n.value));
  const poolHeight=total*scale, poolTop=(height-poolHeight)/2;
  const ribbons=(items,outgoing)=>{
    let offset=poolTop;
    return items.map(({value,color},i)=>{
      const thickness=value*scale;
      const lane=outgoing?(i+.5)*rowHeight-thickness/2:offset;
      const x=outgoing?129:4, end=outgoing?256:121;
      const y=offset, mid=(x+end)/2;
      offset+=thickness;
      return `<path fill="${color}" fill-opacity=".7" d="M${x} ${y} C${mid} ${y} ${mid} ${lane} ${end} ${lane}
        v${thickness} C${mid} ${lane+thickness} ${mid} ${y+thickness} ${x} ${y+thickness}Z"/>`;
    }).join('');
  };
  const list=(items,cls)=>`<ul class="flow-values ${cls}">${items.map(n=>`<li><button type="button" ${dateDrill(n.kind,range,n.category||'',account)}>
    ${dot('',n.color)}<span title="${esc(n.label)}">${esc(n.label)}</span><strong>${hidden?'••••':money(n.value)}</strong></button></li>`).join('')}</ul>`;
  const svg=`<svg class="income-flow" viewBox="0 0 256 ${height}" preserveAspectRatio="none" width="256" height="${height}" aria-hidden="true">
    ${ribbons(sources,false)}${ribbons(uses,true)}
    <rect x="121" y="${poolTop}" width="8" height="${poolHeight}" rx="2" fill="var(--neutral-amount)"/></svg>`;
  return panel('Income distribution',rangeName(...range),'',`<div class="panel-body">
    <h3 class="flow-heading">Cash sources</h3>${list(sources,'flow-sources')}
    <h3 class="flow-heading">Where it went</h3><div class="category-flow ${hidden?'amounts-hidden':''}">${hidden?'':svg}
    ${list(uses,'flow-uses')}</div>
    <p class="chart-note">Category amounts are net of refunds. Card payments and transfers are excluded.</p></div>`,'flow-panel');
}
const number = (value, hidden) => hidden ? '••••' : fmt.format(value);
const percent = (numerator, denominator, hidden) => hidden ? '••••' : denominator > 0 ? `${(numerator / denominator * 100).toFixed(1)}%` : '—';
function compareChange(value, previous, exists, money, inverse = false) {
  if (!exists) return 'Prior period outside imported history';
  const change = value - previous;
  return `${badge((change > 0 ? '+' : '') + money(change), change === 0 ? '' : (inverse ? change < 0 : change > 0) ? 'good' : 'bad')} vs. prior period`;
}
function breakdown(rows, attrs, money, title, tone) {
  if (!rows.length) return empty('No ' + title.toLowerCase() + ' in this period');
  return `<div class="table-wrap"><table><thead><tr><th>${title}</th><th class="amount">Count</th><th class="amount">Total</th></tr></thead><tbody>${
    rows.slice(0,10).map(g => `<tr><td><button class="text-button report-name" ${attrs(g)}>${esc(g.label)}</button></td><td class="amount">${g.count}</td>
    <td class="amount"><button class="text-button ${tone}" ${attrs(g)}>${money(g.total)}</button></td></tr>`).join('')}</tbody></table></div>`;
}

export function cashSeries(points,money) {
  return points.map(p=>({...p,plot:{title:'Income and net spending',kind:'income-spending',
    values:p.missing?[null,null]:[p.income,p.spend],tones:['inflow','outflow'],
    label:p.name+' · '+(p.missing?'No imported records':`Income ${money(p.income)} · Net spending ${money(p.spend)}`)}}));
}

export function trendsView(state, filters, today, money, hidden) {
  const {mode,anchor,from,to,account,category} = filters;
  const rows = account ? state.transactions.filter(t => t.account === account) : state.transactions;
  const result = report(rows,mode,anchor,today,[from,to]);
  const { stats,prior,hasPrior,series,selected,median,p90,firstRecord,days } = result;
  const current = [result.start,result.through], priorRange = [result.priorStart,result.priorThrough];
  const dates = rangeName(...current), priorDates = rangeName(...priorRange);
  const picker = mode === 'custom' ? `<label>From <input type="date" value="${from}" max="${to}" data-change="report-from"></label>
      <label>Through <input type="date" value="${to}" min="${from}" max="${today}" data-change="report-to"></label>` :
    `<div class="month-picker"><button data-action="report-prev" aria-label="Previous period">${icon('left',14)}</button>
      <input type="${mode==='month'?'month':'date'}" aria-label="Report date" data-change="report-anchor"
        value="${mode==='month'?anchor.slice(0,7):anchor}" max="${mode==='month'?today.slice(0,7):today}" min="${mode==='month'?'1900-01':'1900-01-01'}">
      <button data-action="report-next" aria-label="Next period" ${periodBounds(mode,today)[0]===result.start?'disabled':''}>${icon('right',14)}</button></div>`;
  const filtersHtml = `<div class="report-toolbar">
    <div class="segment report-tabs" aria-label="Report period">${modes.map(([key,label]) => `<button data-action="report-mode" data-value="${key}" class="${key===mode?'active':''}" aria-pressed="${key===mode}">${label}</button>`).join('')}</div>
    <div class="report-controls">${picker}<button class="button now-button" data-action="report-today">${icon('clock',14)} Today</button>
    <select aria-label="Report account" data-change="report-account">${option('','All accounts',account)}${state.accounts.map(a=>option(a.id,a.name,account)).join('')}</select></div></div>`;
  const statsCards = `<div class="cards">
    ${metricCard('Income', money(stats.income), 'income', amountTone(stats.income), compareChange(stats.income,prior.income,hasPrior,money),dateDrill('income',current,'',account))}
    ${metricCard('Net spending', money(stats.spend), 'out', amountTone(-stats.spend), compareChange(stats.spend,prior.spend,hasPrior,money,true),dateDrill('spend',current,'',account))}
    ${metricCard('Net cash flow', money(stats.net), 'chart', amountTone(stats.net), compareChange(stats.net,prior.net,hasPrior,money),dateDrill('cash',current,'',account),true)}
    ${metricCard('Savings rate', percent(stats.net,stats.income,hidden), 'wallet', stats.income>0?amountTone(stats.net):'', 'Net cash flow ÷ income',dateDrill('cash',current,'',account))}
    </div>`;
  const seriesWithAccount = series.map(point=>({...point,account}));
  function flowReport() {
    const flow = panel('Cash flow', '', '', `<div class="panel-body">
      ${cashFlowLegend()}
      ${chart(cashSeries(seriesWithAccount,money),result.start,money,{hidden})}
      <div class="chart-note"><span>${firstRecord?'First imported record '+esc(shortDate(firstRecord)+', '+firstRecord.slice(0,4)):'No imported records'}</span>${hidden?'':'<span>Select a period to inspect it</span>'}</div></div>`, 'chart-panel');
    const longView=historyPanel(rows,result.through,account,money,hidden,filters.historyMetric||'rate');
    return flow+longView;
  }
  function spendingReport() {
    const incomeTrend = incomeCategories.includes(category);
    const categoryChart = panel('Category trend',incomeTrend?'Posted income':'Net spending after refunds',
      `<select aria-label="Trend category" data-change="compare"><optgroup label="Spending">${spending.map(k=>option(k,k,category)).join('')}</optgroup>
      <optgroup label="Income">${incomeCategories.map(k=>option(k,incomeLabel(k),category)).join('')}</optgroup></select>`,
      `<div class="panel-body"><div class="legend"><span>${dot('',incomeTrend?'var(--green)':'var(--red)')}${esc(incomeLabel(category))}</span></div>
      ${chart(seriesWithAccount,result.start,money,{category,lines:[incomeTrend?'positive':'negative'],hidden})}</div>`, 'chart-panel');
    const change = key => (stats.categories[key] || 0)-(prior.categories[key] || 0);
    const keys = spending.filter(k => stats.categories[k] || prior.categories[k]).sort((a,b)=>
      hasPrior ? Math.abs(change(b))-Math.abs(change(a)) || a.localeCompare(b) : (stats.categories[b]||0)-(stats.categories[a]||0));
    const variance=hasPrior?rankedBars(keys.filter(k=>change(k)).slice(0,6).map(k=>({label:k,value:change(k),color:change(k)>0?'var(--red-chart)':'var(--green-chart)',
      attrs:`data-action="compare-spending" data-value="${esc(k)}"`})),money,{hidden,diverging:true}):'';
    const categoryTable = panel('Spending drivers',hasPrior?priorDates+' compared with '+dates:dates,'',
      (variance?`<div class="panel-body">${variance}</div>`:'') +
      (keys.length ? `<details class="income-sources" ${variance?'':'open'}><summary>Category totals by period</summary><div class="table-wrap"><table><thead><tr><th>Category</th><th class="amount">Prior</th><th class="amount">Selected</th>
      ${hasPrior?'<th class="amount">Change</th>':''}</tr></thead><tbody>${keys.map(k=>{
        const amount = stats.categories[k]||0, previous = prior.categories[k]||0;
        return `<tr><td>${dot(k)} ${esc(k)}</td><td class="amount">${hasPrior?`<button class="text-button ${amountTone(-previous)}" ${dateDrill('category',priorRange,k,account)}>${money(previous)}</button>`:'—'}</td>
        <td class="amount"><button class="text-button ${amountTone(-amount)}" ${dateDrill('category',current,k,account)}>${money(amount)}</button></td>
        ${hasPrior?`<td class="amount"><button class="text-button variance-number ${amountTone(previous-amount)}"
          data-action="compare-spending" data-value="${esc(k)}" aria-label="Compare ${esc(k)} spending">${amount>previous?'+':''}${money(amount-previous)}</button></td>`:''}</tr>`;
      }).join('')}${hasPrior?`<tr class="variance-total"><th scope="row">Net spending</th><td class="amount">${money(prior.spend)}</td><td class="amount">${money(stats.spend)}</td>
        <td class="amount ${amountTone(prior.spend-stats.spend)}">${stats.spend>prior.spend?'+':''}${money(stats.spend-prior.spend)}</td></tr>`:''}</tbody></table></div></details>` : empty('No category activity')));
    const purchaseDetails = panel('Purchase statistics','','',`<div class="panel-body stats-details">
      <div><span>Posted purchases</span><strong>${fmt.format(stats.purchases)}</strong></div>
      <div><span>Gross purchases</span><button class="text-button negative" ${dateDrill('purchases',current,'',account)}>${money(stats.spend+stats.refunds)}</button></div>
      <div><span>Refunds</span><button class="text-button ${amountTone(stats.refunds)}" ${dateDrill('refunds',current,'',account)}>${money(stats.refunds)}</button></div>
      <div><span>Average purchase</span><button class="text-button negative" ${dateDrill('purchases',current,'',account)}>${stats.purchases?money(Math.round((stats.spend+stats.refunds)/stats.purchases)):'—'}</button></div>
      <div><span>Median purchase</span><button class="text-button negative" ${dateDrill('purchases',current,'',account)}>${median===null?'—':money(median)}</button></div>
      <div><span>90th-percentile purchase</span><button class="text-button negative" ${dateDrill('purchases',current,'',account)}>${p90===null?'—':money(p90)}</button></div>
      <div><span>Net spend per calendar day</span><strong class="${amountTone(-stats.spend)}">${money(Math.round(stats.spend/days))}</strong></div>
      <div><span>Cash rewards</span><button class="text-button ${amountTone(stats.rewards)}" ${dateDrill('reward',current,'',account)}>${money(stats.rewards)}</button></div>
      <div><span>Unresolved activity</span><button class="text-button" ${dateDrill('unresolved',current,'',account)}>${number(stats.unresolved,hidden)}</button></div></div>`);
    const merchants = panel('Top merchants', 'Gross posted purchases for '+dates,'',
      breakdown(merchantBreakdown(selected,'expense'),g=>dateDrill('merchant-group',current,g.key,account),money,'Merchant','negative'));
    const paceDays = days;
    const priorDays = dayCount(...priorRange);
    const points = Math.min(paceDays,32);
    const monthlyPace = mode==='month';
    const priorLabel = monthlyPace ? 'Prior months average' : 'Prior period';
    const monthlySpend = (month,through) => summarize(inRange(rows,month+'-01',through)).spend;
    const pace = points>=2 && firstRecord && result.through>=firstRecord ? Array.from({length:points},(_,i)=>{
      const elapsed = 1+Math.round(i*(paceDays-1)/(points-1));
      const end = addDays(result.start,elapsed-1), priorEnd = addDays(result.priorStart,elapsed-1);
      const spent = summarize(inRange(selected,result.start,end)).spend;
      const currentKnown = Boolean(firstRecord && end>=firstRecord);
      const priorKnown = hasPrior && elapsed<=priorDays && priorEnd>=firstRecord;
      const baseline = monthlyPace ? averagePriorSpending(result.start.slice(0,7),firstRecord,elapsed,monthlySpend) :
        priorKnown ? summarize(inRange(rows,result.priorStart,priorEnd)).spend : null;
      return {key:end,start:result.start,end,account,label:String(elapsed),plot:{
        title:'Cumulative net spending',kind:'spend',values:[currentKnown?spent:null,baseline],
        label:`Day ${elapsed} · ${currentKnown?money(spent)+' selected':'no selected history'}${baseline===null?'':` · ${priorLabel} ${money(baseline)}`}`
      }};
    }) : [];
    const hasPaceBaseline = pace.some(p=>p.plot.values[1]!==null);
    const pacePanel = pace.length ? panel('Spending pace',`Cumulative net spending through day ${paceDays}`,'',
      `<div class="panel-body"><div class="legend"><span>${dot('','var(--red-chart)')} Selected period</span>${hasPaceBaseline?`<span>${dot('','var(--neutral-amount)')} ${priorLabel}</span>`:''}</div>
      ${chart(pace,pace.at(-1).key,money,{lines:hasPaceBaseline?['negative','baseline']:['negative'],hidden})}
      ${monthlyPace?`<p class="chart-note">${hasPaceBaseline?'Average through the same day in up to 3 prior months.':'At least 2 prior months of history are needed for an average.'}</p>`:''}</div>`,'chart-panel') : '';
    const profile=spendingProfile(state,selected,current,account,money,hidden);
    const leaders=Object.entries(stats.categories).sort((a,b)=>Math.abs(b[1])-Math.abs(a[1])).slice(0,3).map(([k])=>k);
    const palette=['wealth','negative','positive'];
    const categorySeries=seriesWithAccount.map(p=>({...p,plot:{title:'Top category trends',kind:'spend',
      values:leaders.map(k=>p.missing?null:p.categories[k]||0),
      label:p.name+' · '+(p.missing?'No imported records':leaders.map(k=>k+' '+money(p.categories[k]||0)).join(' · '))}}));
    const comparisonChart=leaders.length?panel('Top category trends','Largest categories in the selected period','',
      `<div class="panel-body"><div class="legend">${leaders.map((k,i)=>`<span>${dot('', ['var(--primary)','var(--red-chart)','var(--green-chart)'][i])}${esc(k)}</span>`).join('')}</div>
      ${chart(categorySeries,result.start,money,{lines:palette.slice(0,leaders.length),hidden})}</div>`,'chart-panel'):'';
    return `<div class="grid-main">${categoryChart}${categoryTable}</div>
      <div class="grid-main">${pacePanel||comparisonChart}${purchaseDetails}</div>
      ${pacePanel?comparisonChart:''}${profile}${merchants}`;
  }
  function incomeReport() {
    const incomeGroups = incomeCategories.flatMap(key => stats.incomeCategories[key] ? [{
      key,label:incomeLabel(key),total:stats.incomeCategories[key],
      count:selected.filter(t=>!t.pending&&t.currency==='USD'&&t.kind==='income'&&t.category===key).length
    }] : []).sort((a,b)=>b.total-a.total);
    const incomes = panel('Income breakdown', 'Posted income for '+dates,'',
      breakdown(incomeGroups,g=>dateDrill('income-category',current,g.key,account),money,'Category','positive') +
      (incomeGroups.length ? `<details class="income-sources"><summary>By source</summary>
        ${breakdown(merchantBreakdown(selected,'income'),g=>dateDrill('income-source',current,g.key,account),money,'Source','positive')}</details>` : ''));
    return `<div class="grid-main">${incomeFlow(stats,current,account,money,hidden)}${incomes}</div>`;
  }
  function ledgerReport() {
    return panel('Period ledger','Select an amount to see its contributing transactions','',
      `<div class="table-wrap"><table><thead><tr><th>Period</th><th class="amount">Income</th><th class="amount">Net spending</th>
      <th class="amount">Cash flow</th><th class="amount">Card payments</th><th class="amount">Transfers out</th></tr></thead><tbody>
      ${[...series].reverse().map(p=>`<tr><td>${p.name}</td>${p.missing?'<td colspan="5" class="muted">No imported records</td>':
        [['income',p.income],['spend',p.spend],['cash',p.net],['payment',p.payments],['transfer',p.transfers]].map(([kind,total])=>
          `<td class="amount"><button class="text-button ${kind==='spend'?amountTone(-total):['income','cash'].includes(kind)?amountTone(total):'neutral-amount'}" ${dateDrill(kind,[p.start,p.end],'',account)}>${money(total)}</button></td>`).join('')}</tr>`).join('')}</tbody></table></div>`);
  }
  const yearBack=date=>{
    const month=String(Number(date.slice(0,4))-1)+date.slice(4,7);
    return [month+date.slice(7),endOfMonth(month)].sort()[0];
  };
  const yearRange=current.map(yearBack);
  const priorYear=firstRecord&&yearRange[0]>=firstRecord ? summarize(inRange(rows,...yearRange)) : null;
  const annualComparison=priorYear?`<div class="wealth-totals report-yoy">
    <span>Year over year <strong>${rangeName(...yearRange)}</strong></span>
    ${[['income','Income',stats.income-priorYear.income],['spend','Net spending',stats.spend-priorYear.spend],['cash','Net cash flow',stats.net-priorYear.net]].map(([kind,label,delta])=>
      `<span>${label} change <button class="text-button ${amountTone(kind==='spend'?-delta:delta)}" ${dateDrill(kind,yearRange,'',account)}
      title="Open prior-year transactions">${delta>0?'+':''}${money(delta)}</button></span>`).join('')}</div>`:'';
  const sections={
    flow:['Cash flow',flowReport],spend:['Spending',spendingReport],
    income:['Income',incomeReport],ledger:['Ledger',ledgerReport]
  };
  const tab=filters.reportTab||'flow';
  const navigation=`<div class="analysis-tabs" role="group" aria-label="Report detail">
    ${Object.entries(sections).map(([key,[name]])=>`<button data-action="report-tab" data-value="${key}" aria-pressed="${key===tab}">${name}</button>`).join('')}</div>`;
  return filtersHtml + `<div class="report-period"><strong>${dates}</strong><span>${days} calendar day${days===1?'':'s'} · Posted USD activity</span></div>` +
    statsCards + annualComparison + navigation + `<div class="report-stack">
    ${sections[tab][1]()}
    <details class="panel calculation"><summary>Report methodology</summary>
      <p>Income is the sum of posted income credits. Net spending = gross purchases − refunds. Net cash flow = income − net spending + cash rewards. Savings rate = net cash flow ÷ income. Card payments, transfers, pending entries and unresolved movement are excluded from cash flow.</p>
      <p>Current period uses ${esc(dates)}. The previous period uses ${esc(priorDates)}. An unfinished period is compared over the same number of elapsed calendar days, capped at the previous period’s end.</p>
      <p>Average and median purchase use individual posted purchase amounts. The 90th percentile uses the nearest-rank method. Spend per day divides net spending by all ${days} calendar days.</p>
      <p>Subscription and bill estimates average the matching billing cycles. A known provider can appear after two cycles. Same-day charges for a bill on one account count toward one cycle. The previous six months are scanned for patterns and overdue estimates appear under past patterns.</p>
    </details></div>`;
}

export function recurringView(state,today,money,hidden=false) {
  const recurring = recurringPayments(state.transactions,today);
  const committed=committedExpenses(recurring,today);
  const subscriptions = recurring.filter(g=>g.next&&g.isSubscription&&!g.tentative);
  const candidates = recurring.filter(g=>g.next&&(g.tentative&&g.isSubscription || !g.isSubscription&&g.suggestSubscription));
  const activeBills = recurring.filter(g=>g.next&&!subscriptions.includes(g)&&!candidates.includes(g));
  const past = recurring.filter(g=>g.stale);
  const unverified = recurring.filter(g=>!g.cycles);
  const costs=panel('Recurring cost by bill','Largest estimated monthly charges','',
    rankedBars([...subscriptions,...activeBills].sort((a,b)=>b.amount-a.amount).slice(0,8).map(g=>({
      label:g.label,value:g.amount,attrs:`data-action="recurring-review" data-value="${esc(g.key)}" data-through="${today}"`
    })),money,{hidden}));
  const monthlyRows = groups => `<ul class="monthly-list">${groups.map(g=>`<li><button data-action="recurring-review" data-value="${esc(g.key)}" data-through="${today}">
    <span class="monthly-name"><strong>${esc(g.label)}</strong><small>${g.accounts.length>1?'Multiple accounts':esc(state.accounts.find(a=>a.id===g.accounts[0])?.name || 'Account')} ·
      ${g.cycles ? g.cycles+' billing cycles · around day '+Number(g.latest.slice(-2)) : g.rows.length+' charges'}</small></span>
    <span class="monthly-amount"><strong class="negative">${money(g.amount)}</strong><small>${g.next ? shortDate(g.next)+' '+(g.next<today?'estimate passed':'est.') : 'Last seen '+shortDate(g.latest)}</small>
      ${g.isSubscription&&g.next&&g.priceChange>0?`<small>Last charge up ${money(g.priceChange)}</small>`:''}</span>${icon('right',14)}</button></li>`).join('')}</ul>`;
  const recurringPanel = panel('Monthly subscriptions and bills',
    `All accounts · As of ${rangeName(today,today)}${subscriptions.length?' · '+money(subscriptions.reduce((sum,g)=>sum+g.amount,0))+' per month in detected subscriptions':''}`,'',
    (committed.total?`<div class="wealth-totals"><span>Committed per month <strong>${money(committed.total)}</strong></span>
    <span>Subscriptions annualized <strong>${money(committed.annualSubscriptions)}</strong></span></div>`:'') +
    monthlyRows(subscriptions) +
    (candidates.length ? `<div class="recurring-group"><h3>Possible subscriptions</h3>${monthlyRows(candidates)}</div>` : '') +
    (activeBills.length ? `<div class="recurring-group"><h3>Recurring bills ${activeBills.some(g=>g.tentative)?'<span class="muted">· two cycles suggests a pattern</span>':''}</h3>${monthlyRows(activeBills)}</div>` : '') +
    (past.length ? `<details class="income-sources"><summary>Past monthly patterns · ${past.length}</summary>${monthlyRows(past)}</details>` : '') +
    (unverified.length ? `<details class="income-sources"><summary>Categorized subscriptions · cadence unverified (${unverified.length})</summary>${monthlyRows(unverified)}</details>` : '') +
    (!recurring.length ? empty('No monthly patterns detected') : ''));

  return recurringPanel+(subscriptions.length||activeBills.length?costs:'');
}

function historyPanel(rows, through, account, money, hidden, metric) {
  const monthly=monthlyResults(rows,through,13);
  const percentAxis=value=>hidden?'••••':`${(value/100).toFixed(1)}%`;
  const format=metric==='rate'?percentAxis:money;
  const title=({rate:'Savings rate',cash:'Net cash flow',paycheck:'Paycheck income',cumulative:'Cumulative net cash flow'})[metric];
  let total=0;
  const series=monthly.slice(-12).map(m=>{
    if (!m.missing) total+=m.net;
    const value=m.missing?null:metric==='cash'?m.net:metric==='paycheck'?m.incomeCategories.Paycheck||0:
      metric==='cumulative'?total:m.income>0?Math.round(m.net/m.income*10000):null;
    const start=metric==='cumulative'?monthly.slice(-12).find(p=>!p.missing)?.start||m.start:m.start;
    return {...m,start,account,plot:{title,kind:metric==='paycheck'?'income-category':'cash',category:metric==='paycheck'?'Paycheck':'',
      values:[value],label:`${monthName(m.month)} · ${value===null?'No value':format(value)}${!m.complete&&!m.missing?' · Partial month':''}`}};
  });
  const complete=monthly.filter(m=>m.complete).slice(-12);
  const hasValues=series.some(p=>p.plot.values[0]!==null);
  const averages=[3,6,12].flatMap(n=>complete.length>=n?[{n,total:complete.slice(-n).reduce((sum,m)=>sum+m.net,0)}]:[]);
  const picker=`<select aria-label="Financial history metric" data-change="history-metric">${[['rate','Savings rate'],['cash','Net cash flow'],['paycheck','Paycheck income'],['cumulative','Cumulative cash flow']]
    .map(([key,label])=>option(key,label,metric)).join('')}</select>`;
  return panel('Income and savings history','12 months ending '+monthName(through.slice(0,7)),picker,
    `<div class="panel-body">${hasValues?chart(series,through.slice(0,7),format,{lines:[metric==='paycheck'?'positive':'wealth'],hidden}):empty('No history for this metric')}
    ${averages.length?`<div class="wealth-totals">${averages.map(({n,total})=>`<span>${n}-month average net cash flow <strong>${money(Math.round(total/n))}</strong></span>`).join('')}
      <span>Positive cash-flow months <strong>${complete.filter(m=>m.net>0).length} of ${complete.length}</strong></span></div>`:''}
    <div class="chart-note"><span>Rates use posted cash flow ÷ income. Averages use completed months.</span></div></div>`,'chart-panel');
}

function spendingProfile(state, selected, range, account, money, hidden) {
  const groups = new Map();
  const weekday = date=>new Date(date+'T00:00:00Z').getUTCDay();
  const weekdays=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
  for (const t of selected) {
    if (t.pending||t.currency!=='USD'||!['expense','refund'].includes(t.kind)) continue;
    const value=-t.amount;
    for (const key of ['day:'+weekday(t.date),'acct:'+t.account]) groups.set(key,(groups.get(key)||0)+value);
  }
  const barList=(items,label,attrs)=>{
    const max=Math.max(1,...items.map(([,value])=>Math.abs(value)));
    return items.length?`<ul class="profile-bars" aria-label="${label}">${items.map(([key,value,name])=>
      `<li><button class="profile-bar" ${attrs(key)}><span>${esc(name)}</span>${hidden?'':`<i aria-hidden="true"><b class="${value<0?'refund':''}" style="width:${Math.abs(value)/max*100}%"></b></i>`}
      <strong class="${amountTone(-value)}">${money(value)}</strong></button></li>`).join('')}</ul>`:empty('No posted spending');
  };
  const days=[1,2,3,4,5,6,0].map(n=>[String(n),groups.get('day:'+n)||0,weekdays[n]]);
  const accounts=state.accounts.map(a=>[a.id,groups.get('acct:'+a.id)||0,a.name]).filter(([,value])=>value).sort((a,b)=>b[1]-a[1]);
  const largest=selected.filter(t=>!t.pending&&t.currency==='USD'&&t.kind==='expense').sort((a,b)=>a.amount-b.amount).slice(0,5);
  const totals=summarize(selected);
  const groupTotal=key=>spendingGroups[key].reduce((sum,category)=>sum+(totals.categories[category]||0),0);
  const needs=groupTotal('essential'), wants=groupTotal('discretionary');
  const mix=Object.keys(totals.categories).length?panel('Spending mix','Rule-based groups · net of refunds','',
    `<div class="wealth-totals">${[['essential','Essential categories',needs],['discretionary','Discretionary categories',wants],['other-spend','Other categories',totals.spend-needs-wants]].map(([key,label,value])=>
      `<span>${label}<button class="text-button" ${dateDrill(key,range,'',account)}>${money(value)}</button></span>`).join('')}</div>`):'';
  return `<div class="grid-main">
    ${panel('Spending by weekday','Net spending after refunds','',barList(days,'Weekday spending',n=>dateDrill('weekday',range,n,account)))}
    ${panel('Spending by account','Net spending after refunds','',barList(accounts,'Account spending',id=>dateDrill('spend',range,'',id)))}</div>${mix}
    ${panel('Largest purchases','','',largest.length?`<ul class="monthly-list">${largest.map(t=>`<li><button data-action="detail" data-id="${esc(t.id)}">
    <span class="monthly-name"><strong>${esc(t.merchant)}</strong><small>${esc(t.category)} · ${shortDate(t.date)}</small></span>
    <strong class="negative">${money(-t.amount)}</strong>${icon('right',14)}</button></li>`).join('')}</ul>`:empty('No posted purchases'))}`;
}

export function calendarView(rows, month, today, selected, money, activityList, hidden=false) {
  const start=month+'-01', end=endOfMonth(month), offset=(new Date(start+'T00:00:00Z').getUTCDay()+6)%7;
  const days=dayCount(start,end), slots=Math.ceil((days+offset)/7)*7;
  const data = new Map();
  for (const row of inRange(rows,start,end)) {
    const date = row.date;
    if (!data.has(date)) data.set(date,[]);
    data.get(date).push(row);
  }
  const daily = Array.from({length:days},(_,i)=>{
    const date=addDays(start,i);
    return { date, count:data.get(date)?.length || 0, ...summarize(data.get(date) || []) };
  });
  const scale=daily.map(d=>d.spend).filter(n=>n>0).sort((a,b)=>a-b);
  const level=value=>hidden||value<=0?0:Math.min(5,Math.ceil((scale.findLastIndex(n=>n<=value)+1)*5/scale.length));
  const selectedRows = data.get(selected) || [];
  const {income,spend} = summarize(selectedRows);
  const calendar = panel('Spending heatmap', monthName(month), '', `<div class="panel-body calendar-body">
    <div class="calendar-heading">${['Mon','Tue','Wed','Thu','Fri','Sat','Sun'].map(d=>`<span>${d}</span>`).join('')}</div>
    <div class="calendar-grid">${Array.from({length:slots},(_,index)=>{
      const day=daily[index-offset];
      if (!day) return '<span class="calendar-blank"></span>';
      return `<button class="calendar-day ${day.date===today?'current-day':''}" data-heat="${level(day.spend)}" data-action="calendar-day" data-value="${day.date}"
        aria-pressed="${day.date===selected}" ${day.date===today?'aria-current="date"':''}
        ${day.date>today&&!day.count?'disabled':''} aria-label="${shortDate(day.date)}, ${day.count} transactions${hidden?'':', net spending '+money(day.spend)}">
        <strong>${Number(day.date.slice(-2))}</strong>${day.count?'<i aria-hidden="true"></i>':''}</button>`;
    }).join('')}</div>
    ${hidden?'':`<div class="calendar-heat-key"><span>Net spending · relative to this month</span><span>Less ${[1,2,3,4,5].map(n=>`<i data-heat="${n}" aria-hidden="true"></i>`).join('')} More</span></div>`}</div>`);
  const agenda = panel(rangeName(selected,selected), `${selectedRows.length} transaction${selectedRows.length===1?'':'s'}`,
    selectedRows.length?`<button class="button ghost" data-action="calendar-list">View day in list ${icon('right',13)}</button>`:'',
    (income || spend ? `<div class="calendar-totals"><span>Income <b class="${amountTone(income)}">${money(income)}</b></span>
      <span>Net spending <b class="${amountTone(-spend)}">${money(spend)}</b></span></div>` : '') +
    (selectedRows.length ? activityList(selectedRows) : empty('No activity on this day')), 'calendar-agenda');
  return `<div class="calendar-layout">${calendar}${agenda}</div>`;
}

export function budgetTrend(state, month, today, category, months, money, hidden) {
  const history = budgetHistory(state,month,today,category,months);
  const other = category==='__other';
  const hasAverage=history.some(h=>h.average!==null);
  const controls = `<div class="report-controls"><select aria-label="Budget trend category" data-change="budget-category">
    ${option('','All spending',category)}${option('__other','Outside category budgets',category)}${spending.map(key=>option(key,key,category)).join('')}</select>
    <select aria-label="Budget trend window" data-change="budget-months">${[6,12].map(n=>option(String(n),n+' months',String(months))).join('')}</select></div>`;
  const kind = other ? 'unbudgeted-spend' : category ? 'category' : 'spend';
  const series = history.map(h=>({...h,month:h.key,plot:{title:other?'Other spending and prior average':'Net spending, prior average, and limit',kind,category,
    values:[h.missing?null:h.spent,h.average,h.limit],
    label:`${monthName(h.key)} · ${h.missing?'No imported records':money(h.spent)+' spent'}${h.average===null?'':' · '+money(h.average)+' prior average'}${other?'':h.limit===null?' · No limit':' · '+money(h.limit)+' limit'}`
  }}));
  return panel('Budget trend',other?'Net spending in categories without a limit each month':'Net spending against the limits configured for each month',controls,
    `<div class="panel-body"><div class="legend"><span>${dot('','var(--red-chart)')} ${other?'Other spending':'Net spending'}</span>
    ${hasAverage?`<span>${dot('','var(--primary)')} Prior months average</span>`:''}${other?'':`<span>${dot('','var(--neutral-amount)')} Limit</span>`}</div>
    ${chart(series,month,money,{lines:other?['negative','wealth']:['negative','wealth','baseline'],stepped:[2],hidden})}
    <p class="chart-note">${hasAverage?'Average of up to 3 prior months. Partial months use the same elapsed days.':'At least 2 prior months of history are needed for an average.'}</p>
    </div><details class="income-sources"><summary>Monthly figures</summary>
    <div class="table-wrap"><table><thead><tr><th>Month</th>${other?'':'<th class="amount">Limit</th>'}<th class="amount">Spent</th>
    <th class="amount">Prior avg.</th>
    ${other?'':'<th class="amount">Remaining</th>'}</tr></thead><tbody>${[...history].reverse().map(h=>`<tr>
    <td><button class="text-button" data-action="budget-month" data-value="${h.key}">${monthName(h.key)}</button></td>
    ${other?'':`<td class="amount">${money(h.limit)}</td>`}<td class="amount">${h.missing?'—':`<button class="text-button ${amountTone(-h.spent)}" ${dateDrill(kind,[h.start,h.end],category)}>${money(h.spent)}</button>`}</td>
    <td class="amount">${money(h.average)}</td>
    ${other?'':`<td class="amount ${h.left===null||h.missing?'':amountTone(h.left)}">${money(h.missing?null:h.left)}</td>`}</tr>`).join('')}</tbody></table></div></details>`,
    'budget-trend chart-panel');
}
