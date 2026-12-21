import { spending, spendingGroups, incomeCategories, categoriesForKind, labels, usd, monthName, shift, summarize, budgetRows, outsideBudget } from './model.js';
import { esc, icon, cat, dot, badge, mark, arrow, fmt, dollars, signed, amountTone, transactionTone, budgetTone, cashFlowLegend, metricCard, dateLabel, timeLabel, option, empty, progress, drill, panel, chart, bindCharts } from './ui.js';
import { addDays, endOfMonth, dayCount, rangeName, inRange, report, shortDate, stepPeriod, recurringPayments, upcomingPayments, balanceTotals, currentBalances, spendingBaseline } from './analytics.js';
import { cashSeries, trendsView, calendarView, budgetTrend, dateDrill, recurringView } from './reports.js';
import { investmentPanel } from './investments.js';
import { balanceBreakdown, wealthPanel, wealthAllocation, wealthChange } from './wealth.js';
import { client, mountPhoneGate, stashPhone, clearPhone, isPhone } from './phone.js';

const root = document.querySelector('#app');
const dialog = document.querySelector('#dialog');
const toast = document.querySelector('#toast');
const pages = {
  overview:['Overview','overview'], trends:['Trends','chart'], transactions:['Activity','ledger'],
  budgets:['Budgets','pie'], accounts:['Accounts','wallet'], movement:['Money movement','repeat'],
  recurring:['Recurring','clock'], investments:['Investments','portfolio'],
  review:['Review inbox','flag'], settings:['Settings','settings']
};
const storageKey = 'fluxline-hide';
let hidden = localStorage.getItem(storageKey) === '1';
let state, month, range = 6, toastTimeout, plaidWidget;
let companionLink, checkingCompanion = false;
let budgetCategory = '', budgetMonths = 6, calendarDate;
let reviewFilter = '';
let paymentDays = 30;
let refreshingPhone = false;
let reports, ledgerView = 'list', showLedgerFilters = false;
let wealthAccount = '';
let wealthMode = 'balance';
let historyMetric = 'rate', reportTab = 'flow', flowStyle = 'line';
const investmentFilters={account:'',from:'',to:'',metric:'value'};
let search = '', categoryFilter = '', kindFilter = '', accountFilter = '', period = '', activityDay = '', statusFilter = '', ordering = 'newest', pageIndex = 0;
const pageSize = 35;
const filename = 'fluxline-transactions.csv';
const localDate = (date = new Date()) => {
  return [date.getFullYear(),date.getMonth()+1,date.getDate()].map(n=>String(n).padStart(2,'0')).join('-');
};
const asOf = () => state.demo ? '2026-11-13' : isPhone && state.captured
  ? localDate(new Date(state.captured)) : localDate();
const nowMonth = () => asOf().slice(0,7);
function initDates() {
  month ??= nowMonth();
  if (month > nowMonth()) month = nowMonth();
  reports ??= {mode:'month',anchor:asOf(),from:asOf().slice(0,4)+'-01-01',to:asOf(),account:'',category:'Groceries'};
}
const view = () => {
  const route = location.hash.slice(1).split('?')[0];
  const name = route === 'iphone' || route === 'settings/iphone' ? 'settings' : route;
  return Object.hasOwn(pages,name) ? name : 'overview';
};
const display = (amount, compact = false) => hidden ? '••••' : usd(amount, compact);
const cardMoney = (v, code) => hidden ? '••••' : dollars(v, code);
const accounts = () => new Map(state.accounts.map(a => [a.id,a]));
const monthRows = (m = month) => state.transactions.filter(t => t.date.startsWith(m));
const budgetList = (m = month) => budgetRows({...state,transactions:state.transactions.filter(t=>t.date<=asOf())},m).sort((a,b) => b.pct-a.pct);
const budgetFields = [['__overall','Overall spending limit'],...spending.map(category=>[category,category])];
const btn = (name, text, action, cls = '', attributes = '') => `<button type="button" class="button ${cls}" data-action="${action}" ${attributes}>${name ? icon(name,14) : ''}${text}</button>`;
const linkButton = (text,to) => `<a class="text-button" href="#${to}">${text} ${arrow}</a>`;
function notify(message) {
  toast.textContent = message;
  toast.classList.add('show');
  clearTimeout(toastTimeout);
  toastTimeout = setTimeout(() => toast.classList.remove('show'), 4200);
}
async function refresh(show = false) {
  try {
    const next = await client('/api/state');
    state = next;
    initDates();
    render();
    if (show) notify('Ledger refreshed');
  } catch (error) {
    if (state) notify(error.message);
    else root.innerHTML = `<div class="phone-gate"><section class="panel"><h1>Ledger unavailable</h1><p>${esc(error.message)}</p><br>${btn('sync','Try again','refresh','primary')}</section></div>`;
  }
}
function monthPicker() {
  const selected = view()==='transactions' ? period || month : month;
  return `<div class="date-controls"><div class="month-picker"><button aria-label="Previous month" data-action="prev" ${selected<='1900-01'?'disabled':''}>${icon('left',14)}</button>
    <input type="month" min="1900-01" max="${nowMonth()}" value="${selected}" aria-label="${view()==='transactions'?'Calendar month':'Reporting month'}" data-change="month">
    <button aria-label="Next month" data-action="next" ${selected>=nowMonth()?'disabled':''}>${icon('right',14)}</button></div>
    ${selected===nowMonth()?'':btn('','Today','now','now-button')}</div>`;
}
function heading(page, action = '') {
  return `<div class="page-head"><h1>${pages[page][0]}</h1>${action?`<div class="page-actions">${action}</div>`:''}</div>`;
}
function themePicker(compact = false) {
  return `<div class="segment theme-picker" role="group" aria-label="Appearance">
    ${['System','Light','Dark'].map(label => {
      const value = label.toLowerCase();
      return `<button type="button" data-action="theme" data-value="${value}" aria-pressed="${fluxlineTheme.preference === value}"
        aria-label="${label} theme" title="${label} theme">${icon(value)}${compact ? '' : label}</button>`;
    }).join('')}</div>`;
}
bindCharts(root);
function render() {
  if (!state) return;
  const active = view(), reviews = state.transactions.filter(t => t.review && !t.pending).length;
  const nav = key => {
    const [label, glyph] = pages[key];
    return `<a href="#${key}" class="${active===key?'active':''}" ${active===key?'aria-current="page"':''}>${icon(glyph)}<span>${label}</span>${key==='review' && reviews ? `<span class="count">${reviews}</span>` : ''}</a>`;
  };
  const phoneTabs = ['overview','trends','transactions','budgets'];
  const extraActive = !phoneTabs.includes(active);
  const phoneNav = `<nav class="phone-nav" aria-label="Phone navigation">
    ${phoneTabs.map(key=>`<a href="#${key}" ${active===key?'aria-current="page"':''}>${icon(pages[key][1],19)}<span>${pages[key][0]}</span></a>`).join('')}
    <button data-action="phone-menu" aria-haspopup="dialog" aria-label="${reviews?`More · ${reviews} to review`:'More'}" ${extraActive?'class="active"':''}>${icon('dots',19)}<span>More${reviews?`<span class="phone-nav-count" aria-hidden="true">${reviews}</span>`:''}</span></button></nav>`;
  const latest = state.items.filter(i => i.last_sync).map(i => i.last_sync).sort().at(-1);
  const failed = state.items.some(i => i.error);
  const status = isPhone ? (state.offline ? 'Offline snapshot' : 'Phone snapshot') : state.demo ? 'Sample data' : failed ? 'Sync needs attention' : latest ? 'Bank synced' : state.imported ? 'CSV imported' : 'On this Mac';
  const timestamp = isPhone ? state.captured : latest || state.imported;
  const brand = `<a class="brand" href="#overview"><img src="/mark.png?v=2" width="32" height="32" alt="">Fluxline</a>`;
  const tools = `<div class="sync-tools"><div class="sync-info">
    <span class="status ${state.offline || failed ? 'off' : ''}"><i></i>${status}</span>
    ${timestamp ? `<span class="timestamp">${esc(timeLabel(timestamp))}</span>` : ''}</div>
    <button class="icon-button" aria-label="${hidden?'Show':'Hide'} amounts" title="${hidden?'Show':'Hide'} amounts" data-action="hide">${icon(hidden?'eyeOff':'eye',17)}</button>
    <button class="icon-button" title="${isPhone?'Refresh snapshot':'Sync'}" aria-label="${isPhone?'Refresh snapshot':'Sync'}" data-action="${isPhone?'phone-sync':'sync'}" ${refreshingPhone?'disabled':''}>${icon('sync',17)}</button>
  </div>`;
  const focus=document.activeElement;
  const restore=focus && root.contains(focus) && focus.matches(':focus-visible') ? focus.dataset : null;
  root.innerHTML = `<div class="app ${isPhone?'phone-app':''}">
    <aside class="sidebar">${brand}<nav class="nav" aria-label="Main navigation">
    ${['overview','transactions','trends','accounts'].map(nav).join('')}
    <div class="nav-section extra">FINANCES</div>${['budgets','investments','recurring','movement'].map(nav).join('')}
    <div class="nav-section extra">MANAGE</div>${nav('review')}${nav('settings')}</nav>
    <div class="sidebar-footer">${themePicker(true)}${tools}</div></aside>
    <main class="workspace"><header class="topbar">${brand}${tools}</header>
      <div class="content">
      ${({ overview, trends, transactions, budgets, accounts:accountPage, movement, review:reviewPage, settings,
        recurring:()=>heading('recurring')+`<div class="report-stack">${upcomingPanel(true)}${recurringView(state,asOf(),display,hidden)}</div>`,
        investments:()=>heading('investments')+investmentPanel(state,investmentFilters,asOf(),display,hidden,isPhone) })[active]()}
      </div></main>${phoneNav}</div>`;
  if (restore?.action || restore?.change) {
    const candidates=root.querySelectorAll('[data-action],[data-change]');
    [...candidates].find(el=>el.offsetWidth && el.dataset.action===restore.action &&
      el.dataset.change===restore.change && el.dataset.value===restore.value)?.focus({preventScroll:true});
  }
}
function monthChange(current, before, inverse = false) {
  if (hidden) return '';
  if (!before) return 'No prior comparison';
  const change = (current - before) / Math.abs(before) * 100;
  const type = change === 0 ? '' : (inverse ? change < 0 : change > 0) ? 'good' : 'bad';
  return `${badge((change > 0 ? '+' : '')+change.toFixed(1)+'%',type)} vs ${monthName(shift(month,-1),true)}${month===nowMonth()?' MTD':''}`;
}
const monthReport = () => report(state.transactions,'month',month+'-01',asOf());
function overview() {
  const result=monthReport();
  const {stats,prior,selected:rows,start,through}=result;
  const interval=[start,through];
  const balances=currentBalances(state.accounts);
  const latest=balances.length ? display(balanceTotals(balances).net) : '—';
  const waves=Array.from({length:22},(_,i)=>`<path d="M0 ${85+i*3} C130 ${190-i*3} 185 ${-65+i*6} 330 ${44+i*5}"/>`).join('');
  return heading('overview',monthPicker()) + `<div class="cards overview-cards">
    <button class="card metric worth" data-action="wealth-snapshot">
      <svg viewBox="0 0 300 140" preserveAspectRatio="none" aria-hidden="true">${waves}</svg>
      <span class="metric-top">Net worth ${icon('external')}</span><strong class="metric-value">${latest}</strong>
      <span class="metric-foot">Latest · ${balances.length} USD account${balances.length===1?'':'s'}</span>
    </button>
    ${metricCard('Income',display(stats.income),'income','inflow',monthChange(stats.income,prior.income),dateDrill('income',interval))}
    ${metricCard('Net spending',display(stats.spend),'out','outflow',monthChange(stats.spend,prior.spend,true),dateDrill('spend',interval))}
    ${metricCard('Net cash flow',display(stats.net),'chart','net-flow',monthChange(stats.net,prior.net),dateDrill('cash',interval))}
    </div><div class="grid-main overview-grid">
    ${flowPanel(result)}${mixPanel(stats)}
    ${panel('Recent transactions','',btn('','View all '+arrow,'month-ledger','ghost'),
      rows.length ? activityList(rows.slice(0,6)) : empty('No transactions this month',isPhone?'Refresh to check for a newer snapshot.':'Import a statement or connect an account.'),'recent-panel')}
    <div class="report-stack overview-side">${upcomingPanel()}${budgetWatch(stats,interval)}</div></div>`;
}
function budgetWatch(stats,interval) {
  const overall = state.budgets[month]?.__overall ?? state.budgets['*']?.__overall;
  const plan = budgetList();
  if (!plan.length && !overall) return '';
  const other = outsideBudget(stats,plan.map(b=>b.category));
  const remaining=overall>0?overall-stats.spend:plan.reduce((n,b)=>n+b.left,0);
  return panel('Budget watch',`${display(Math.abs(remaining))} ${remaining<0?'over':'left'} ${overall>0?'overall':'across categories'}`,linkButton('Budgets','budgets'),
    `<div class="panel-body budget-list">${!plan.length?`<button class="budget-line" ${dateDrill('spend',interval)}><strong>Overall limit</strong>
      <span>${display(overall)}</span>${hidden?'':progress(stats.spend/overall*100,budgetTone(stats.spend/overall*100))}</button>`:''}${plan.slice(0,3).map(b => `<button class="budget-line" ${drill('category',b.category,month)}><strong>${esc(b.category)}</strong>
      <span class="${amountTone(b.left)}">${display(Math.abs(b.left))} ${b.left<0?'over':'left'}</span>${hidden ? '' : progress(b.pct,budgetTone(b.spent/b.limit*100))}</button>`).join('')}
      ${other&&plan.length?`<button class="budget-line budget-watch-other" ${dateDrill('unbudgeted-spend',interval)}><strong>Outside category budgets</strong>
      <span>${display(other)} ${icon('right',12)}</span></button>`:''}</div>`);
}
function upcomingPanel(full = false) {
  const today=asOf(), days=full?paymentDays:30;
  const payments = upcomingPayments(state,today,days);
  const visible = full ? payments : payments.slice(0,3);
  const content = visible.length ? `<ul class="upcoming-list">${visible.map(p=>{
    const action = p.type==='card' ? `data-action="card-due" data-id="${esc(p.key)}"` :
      `data-action="recurring-review" data-value="${esc(p.key)}" data-through="${asOf()}"`;
    return `<li><button ${action}>
      <time class="due-date" datetime="${p.due}" aria-label="${dateLabel(p.due)}"><small>${shortDate(p.due).split(' ')[0]}</small><b>${Number(p.due.slice(-2))}</b></time>
      <span class="due-name"><strong>${esc(p.label)}</strong><small>${p.type==='card'?'Bank-reported due date':p.tentative?'Possible recurring charge':'Estimated recurring charge'}</small></span>
      <span class="due-amount ${p.type==='card'?'neutral-amount':p.tentative?'warning-amount':'negative'}">${p.amount===null?'—':cardMoney(p.amount,p.currency)}
        ${p.type==='card'&&p.amount!==null?'<small>Minimum</small>':''}</span>${icon('right',14)}
    </button></li>`;
  }).join('')}</ul>` : empty('No upcoming payments in this window','Card due dates appear when your bank provides them.');
  const controls=full?`<div class="segment payment-window" role="group" aria-label="Payment window">${[7,14,30].map(n=>`<button
    class="${n===days?'active':''}" aria-pressed="${n===days}" data-action="payment-window" data-value="${n}">${n} days</button>`).join('')}</div>`:
    linkButton('View all','recurring');
  const cardTotals=new Map();
  let estimated=0, possible=0, unknown=0;
  for (const payment of payments) {
    if (payment.type==='card') {
      if (payment.amount===null) unknown++;
      else cardTotals.set(payment.currency,(cardTotals.get(payment.currency)||0)+payment.amount);
    } else if (payment.tentative) possible+=payment.amount;
    else estimated+=payment.amount;
  }
  const totals=full&&payments.length?`<dl class="payment-summary">
    <div><dt>Card minimums</dt><dd>${[...cardTotals].map(([code,amount])=>cardMoney(amount,code)+(code==='USD'?'':' '+esc(code))).join(' · ')||'—'}</dd>
    ${unknown?`<small>${unknown} ${unknown===1?'card':'cards'} without an amount</small>`:''}</div>
    <div><dt>Estimated charges</dt><dd class="negative">${display(estimated)}</dd></div>
    ${possible?`<div><dt>Possible charges</dt><dd class="warning-amount">${display(possible)}</dd></div>`:''}</dl>`:'';
  return panel('Upcoming payments',full?rangeName(today,addDays(today,days-1))+(state.offline?' · Offline snapshot':''):
    (state.offline?`30 days from ${shortDate(today)} snapshot`:'Next 30 days'),controls,totals+content,'upcoming-panel');
}
function flowPanel(result) {
  const {stats,days,start,through}=result;
  const series=cashSeries(result.series.slice(-range),display);
  const select = `<div class="segment" role="group" aria-label="Chart range">${[3,6,12].map(n=>`<button class="${range===n?'active':''}" aria-pressed="${range===n}" data-action="range" data-value="${n}">${n}M</button>`).join('')}</div>`;
  const toggle = btn(flowStyle==='line'?'bars':'chart','','flow-style','ghost',`aria-label="Show ${flowStyle==='line'?'bar':'line'} chart" title="Switch chart type"`);
  const interval=[start,through];
  return panel('Cash flow','',hidden?'':`<div class="chart-controls">${toggle}${select}</div>`,
    `<div class="panel-body"><div class="flow-key">${cashFlowLegend()}${through<result.end?`<small>Through ${shortDate(through)}</small>`:''}</div>${chart(series,start,display,{lines:flowStyle==='line'?['inflow','outflow']:[],hidden})}</div>
    <div class="quick-stats">
      <button ${dateDrill('cash',interval)}>Savings rate<strong>${hidden?'••••':stats.income?(stats.net/stats.income*100).toFixed(1)+'%':'—'}</strong></button>
      <button ${dateDrill('spend',interval)}>Spend / day<strong>${display(Math.round(stats.spend/days))}</strong></button>
      <button ${dateDrill('purchases',interval)}>Purchases<strong>${hidden?'••••':fmt.format(stats.purchases)}</strong></button>
      ${btn('','Stats '+arrow,'month-stats','ghost')}
    </div>`,'chart-panel overview-flow');
}
function updateFlow(selector) {
  const flow=root.querySelector('.overview-flow');
  if (!flow) return;
  flow.outerHTML=flowPanel(monthReport());
  root.querySelector(selector)?.focus({preventScroll:true});
}
function monthlyStats() {
  const {stats,median,p90,days,start,through,prior}=monthReport();
  const rate=s=>s.income?s.net/s.income*100:null;
  const change=rate(stats)!==null && rate(prior)!==null ? rate(stats)-rate(prior) : null;
  const gross=stats.spend+stats.refunds;
  const rows=[
    ['Gross purchases',gross,'purchases'],['Refunds',stats.refunds,'refunds'],['Cash rewards',stats.rewards,'reward'],
    ['Mean purchase',stats.purchases?Math.round(gross/stats.purchases):null,'purchases'],
    ['Median purchase',median,'purchases'],['90th percentile',p90,'purchases'],
    ['Daily net spending',Math.round(stats.spend/days),'spend']
  ];
  openDialog('Monthly statistics',rangeName(start,through)+' · Posted USD activity',
    `<ul class="stat-list">${rows.map(([title,value,kind])=>`<li><button ${dateDrill(kind,[start,through])}>${title}<b>${display(value)} ${icon('right',14)}</b></button></li>`).join('')}
      <li>Savings rate change vs prior month<b>${hidden?'••••':change===null?'—':(change>0?'+':'')+change.toFixed(1)+' pp'}</b></li></ul>
    <p class="drill-formula">Savings rate = (income − net spending + cash rewards) ÷ income. Partial months compare the same elapsed days where available.</p>`,null);
}
function mixPanel(stats) {
  const entries=Object.entries(stats.categories).filter(([,v])=>v!==0).sort((a,b)=>b[1]-a[1]);
  const positive=entries.filter(([,v])=>v>0);
  const total=positive.reduce((sum,[,value])=>sum+value,0);
  const colors=['#5855df','#26b39d','#fa9655','#64a5ed','#c388df','#b2bdcf'];
  const visible=positive.slice(0,5);
  if(positive.length>5) visible.push(['Remaining',positive.slice(5).reduce((sum,[,v])=>sum+v,0)]);
  const detail=i=>i===5?drill('other','',month):drill('category',visible[i][0],month);
  let offset=0;
  const slices=visible.map(([name,value],i)=>{
    const share=value/total*100, gap=visible.length===1?0:Math.min(.55,share*.1);
    const arc=`<circle cx="80" cy="80" r="65" pathLength="100" fill="none" stroke="${colors[i]}" stroke-width="21"
      stroke-dasharray="${share-gap} ${100-share+gap}" stroke-dashoffset="${-offset}" ${detail(i)}><title>${esc(name)} · ${display(value)}</title></circle>`;
    offset+=share;
    return arc;
  }).join('');
  const credits=entries.filter(([,v])=>v<0);
  const ring=hidden||!total?'':`<div class="donut-wrap"><svg viewBox="0 0 160 160" class="donut" aria-hidden="true">${slices}</svg>
    <div class="donut-label"><small>${credits.length?'Before credits':'Net spending'}</small><strong>${display(total)}</strong></div></div>`;
  const list=[...visible,...credits].map(([label,value],i)=>`<button ${value<0?drill('category',label,month):detail(i)}>
    ${dot('',value<0?'var(--green)':colors[i])}<span>${esc(label)}</span>
    <small>${hidden?'':value<0?'Credit':(value/total*100).toFixed(1)+'%'}</small><b>${display(value)}</b></button>`).join('');
  return panel('Spending mix','',btn('','Trends '+arrow,'month-trends','ghost'),
    entries.length?`<div class="panel-body mix-body">${ring}<div class="mix-list">${list}</div></div>`:empty('No spending this month'),'mix-panel');
}
function activityList(rows) {
  const map = accounts();
  return `<ul class="transaction-list" aria-label="Transactions">${rows.map(t => {
    const [color,glyph] = cat(t.category);
    const name = t.merchant || t.original || 'Unknown merchant';
    const account = map.get(t.account)?.name || 'Unknown account';
    const status = t.pending ? 'Pending' : t.review ? 'Needs review' : t.pair ? 'Matched' : '';
    return `<li><button class="activity-item" data-action="detail" data-id="${esc(t.id)}" title="${esc(name)}">
      <span class="box-icon merchant-mark" style="--merchant-color:${color}">${icon(glyph,16)}</span>
      <span class="activity-main"><span class="activity-name">${esc(name)}</span><span class="activity-meta">${esc(t.category)} · ${esc(account)}</span></span>
      <span class="activity-side"><strong class="${transactionTone(t)}">${esc(signed(t,hidden))}</strong>
        <span class="activity-meta"><time datetime="${esc(t.date)}">${dateLabel(t.date).replace(/, (\d{4})$/, (_,year)=>year===asOf().slice(0,4)?'':', '+year)}</time></span></span>
      ${status?`<span class="activity-status ${t.pending||t.review?'warning-amount':''}">${status}</span>`:''}
    </button></li>`;
  }).join('')}</ul>`;
}
function trends() {
  return heading('trends') + trendsView(state,{...reports,historyMetric,reportTab},asOf(),display,hidden);
}
function filteredRows({calendar=false}={}) {
  const query = search.trim().toLowerCase();
  const rows = state.transactions.filter(t => (!period || t.date.startsWith(period)) && (calendar || !activityDay || t.date===activityDay) &&
    (!accountFilter || t.account===accountFilter) &&
    (!categoryFilter || t.category===categoryFilter) && (!kindFilter || (kindFilter==='spend' ? ['expense','refund'].includes(t.kind) : t.kind===kindFilter)) &&
    (!statusFilter || (statusFilter==='pending' ? t.pending : statusFilter==='posted' ? !t.pending : t.review)) &&
    (!query || [t.merchant,t.original,t.note,t.category,t.id,t.counterparty,t.payment_memo].some(s=>s?.toLowerCase().includes(query))));
  if (ordering==='oldest') return rows.reverse();
  if (ordering==='largest') return rows.sort((a,b)=>Math.abs(b.amount)-Math.abs(a.amount));
  return rows;
}
function ledgerFilters() {
  return [
    ['accountFilter',accounts().get(accountFilter)?.name],
    ['categoryFilter',categoryFilter],
    ['kindFilter',kindFilter==='spend'?'Purchases & refunds':labels[kindFilter]],
    ...(ledgerView==='list'?[['activityDay',activityDay&&dateLabel(activityDay)],['period',period&&!activityDay&&monthName(period)]]:[]),
    ['statusFilter',({posted:'Posted',pending:'Pending',review:'Needs review'})[statusFilter]],
    ['ordering',({oldest:'Oldest first',largest:'Largest amount'})[ordering]]
  ].filter(([,label])=>label);
}
function filterChips(filters) {
  return filters.map(([key,label])=>`<button type="button" data-action="remove-filter" data-value="${key}"
    aria-label="Remove ${esc(label)} filter"><span>${esc(label)}</span>${icon('close',12)}</button>`).join('');
}
function selectedCalendarDate() {
  const selectedMonth=period||month;
  return calendarDate?.startsWith(selectedMonth)?calendarDate:selectedMonth===nowMonth()?asOf():selectedMonth+'-01';
}
function calendarResults() {
  return calendarView(filteredRows({calendar:true}),period||month,asOf(),selectedCalendarDate(),display,activityList,hidden);
}
function transactions() {
  const calendar=ledgerView==='calendar';
  const filters = ledgerFilters(), activeFilters = filters.length;
  const stats = summarize(filteredRows({calendar})), headerAction = isPhone ? '' :
    btn('download',calendar?'Export day':'Export CSV','export')+' '+btn('upload','Import CSV','import','primary');
  const mode = `<div class="segment report-tabs" aria-label="Ledger view">${[['list','List'],['calendar','Calendar']].map(([id,label])=>
    `<button data-action="ledger-view" data-value="${id}" aria-pressed="${ledgerView===id}" class="${ledgerView===id?'active':''}">${label}</button>`).join('')}</div>`;
  return heading('transactions',mode+(calendar?monthPicker():'')+headerAction) + `<div class="summary-strip">
    <button data-action="ledger-kind" data-value="income" aria-pressed="${kindFilter==='income'}">Income <b class="${amountTone(stats.income)}">${display(stats.income)}</b></button>
    <button data-action="ledger-kind" data-value="spend" aria-pressed="${kindFilter==='spend'}">Net spending <b class="${amountTone(-stats.spend)}">${display(stats.spend)}</b></button>
    <button data-action="ledger-kind" data-value="payment" aria-pressed="${kindFilter==='payment'}">Card payments <b class="neutral-amount">${display(stats.payments)}</b></button>
    <button data-action="ledger-kind" data-value="transfer" aria-pressed="${kindFilter==='transfer'}">Transfers <b class="neutral-amount">${display(stats.transfers)}</b></button>
    </div><section class="panel ledger-panel">
    <div class="filterbar ${showLedgerFilters?'filters-open':''}">
    <label class="search">${icon('search',15)}<input type="search" placeholder="Search transactions" aria-label="Search transactions" value="${esc(search)}" data-change="search"></label>
    <button type="button" class="button ledger-filter-toggle" data-action="ledger-filter-toggle" aria-expanded="${showLedgerFilters}" aria-controls="ledger-filters">
      ${icon('settings',15)} Filters <span class="filter-count" ${activeFilters?'':'hidden'}>${activeFilters}</span></button>
    <div id="ledger-filters" class="ledger-filters">
    <select aria-label="Account" data-change="accountFilter">${option('','All accounts',accountFilter)}${state.accounts.map(a=>option(a.id,a.name,accountFilter)).join('')}</select>
    <select aria-label="Category" data-change="categoryFilter">${option('','All categories',categoryFilter)}${`<optgroup label="Spending">${spending.map(k=>option(k,k,categoryFilter)).join('')}</optgroup>
    <optgroup label="Income">${incomeCategories.map(k=>option(k,k==='Income'?'General income':k,categoryFilter)).join('')}</optgroup>
    <optgroup label="Other activity">${['Transfer','Card payment','Rewards'].map(k=>option(k,k,categoryFilter)).join('')}</optgroup>`}</select>
    <select aria-label="Activity type" data-change="kindFilter">${option('','All activity',kindFilter)}${option('spend','Purchases & refunds',kindFilter)}${Object.entries(labels).map(([k,v])=>option(k,v,kindFilter)).join('')}</select>
    <select aria-label="Status" data-change="statusFilter">${[['','All statuses'],['posted','Posted'],['pending','Pending'],['review','Needs review']].map(([k,v])=>option(k,v,statusFilter)).join('')}</select>
    ${calendar?'':`<input type="month" aria-label="Filter by month" title="Filter by month" min="1900-01" max="${nowMonth()}" value="${period}" data-change="period">`}
    <select aria-label="Sort order" data-change="ordering">${[['newest','Newest first'],['oldest','Oldest first'],['largest','Largest amount']].map(([k,v])=>option(k,v,ordering)).join('')}</select>
    ${btn('','Clear filters','reset','ghost')}</div></div>
    <div class="filter-chips" aria-label="Active filters" ${activeFilters?'':'hidden'}>${filterChips(filters)}</div>
    ${calendar?'':'<div id="ledger-results">'+ledgerResults()+'</div>'}</section>
    ${calendar?`<div class="ledger-calendar-results" id="ledger-results">${calendarResults()}</div>`:''}`;
}
function ledgerResults() {
  const rows = filteredRows(), pageCount = Math.max(1,Math.ceil(rows.length/pageSize));
  pageIndex = Math.min(pageIndex,pageCount-1);
  const first = pageIndex*pageSize, last = Math.min(first+pageSize,rows.length);
  return (rows.length ? activityList(rows.slice(first,last)) : empty('No matching transactions','Change the filters or import a statement.')) +
    `<footer class="ledger-foot"><span>${rows.length ? `${fmt.format(first+1)}–${fmt.format(last)} of ${fmt.format(rows.length)} transactions` : '0 transactions'}</span>
    <span class="inline-actions"><button class="icon-button" aria-label="Previous page" data-action="page-prev" ${pageIndex<=0?'disabled':''}>${icon('left',13)}</button>
    ${pageIndex+1} / ${pageCount}<button class="icon-button" aria-label="Next page" data-action="page-next" ${pageIndex>=pageCount-1?'disabled':''}>${icon('right',13)}</button></span></footer>`;
}
function updateLedger() {
  const calendar=ledgerView==='calendar';
  document.querySelector('#ledger-results').innerHTML = calendar ? calendarResults() : ledgerResults();
  const filterCount = document.querySelector('.filter-count');
  const filters=ledgerFilters(), activeFilters=filters.length;
  filterCount.textContent = activeFilters;
  filterCount.hidden = activeFilters === 0;
  const chips=document.querySelector('.filter-chips');
  chips.hidden = activeFilters === 0;
  chips.innerHTML = filterChips(filters);
  const stats = summarize(filteredRows({calendar}));
  document.querySelectorAll('[data-action="ledger-kind"]').forEach(el => {
    const kind = el.dataset.value;
    el.setAttribute('aria-pressed',String(kindFilter===kind));
    const value = stats[{income:'income',spend:'spend',payment:'payments',transfer:'transfers'}[kind]];
    const amount = el.querySelector('b');
    amount.textContent = display(value);
    amount.className = kind==='income' ? amountTone(value) : kind==='spend' ? amountTone(-value) : 'neutral-amount';
  });
}
function budgets() {
  const rows=budgetList(), start=month+'-01', end=endOfMonth(month), through=[asOf(),end].sort()[0], interval=[start,through];
  const stats=summarize(inRange(state.transactions,...interval));
  const limit=state.budgets[month]?.__overall ?? state.budgets['*']?.__overall ?? 0;
  const elapsed=dayCount(start,through), totalDays=dayCount(start,end);
  const forecast = elapsed > 0 && elapsed < totalDays ? Math.round(stats.spend*totalDays/elapsed) : null;
  const daysLeft=totalDays-elapsed;
  const allocated=rows.reduce((total,row)=>total+row.limit,0);
  const baseline=spendingBaseline(state.transactions,month);
  const other=outsideBudget(stats,rows.map(b=>b.category));
  const actions=monthPicker()+(isPhone?'':btn('edit','Edit budget plan','budget-plan','primary'));
  const projectedOver=forecast!==null&&limit>0&&forecast>limit;
  const metrics=[
    ['Overall limit',display(limit||null),'pie',limit?(stats.spend>limit?display(stats.spend-limit)+' over':display(limit-stats.spend)+' left'+(daysLeft>0?' · '+display(Math.floor((limit-stats.spend)/daysLeft))+'/day':'')):'No overall limit set',''],
    ['Projected spending',display(forecast),'chart',forecast===null?'Available during the current month':
      projectedOver?`${display(forecast-limit)} over limit at this pace`:`Based on ${elapsed} of ${totalDays} days`,projectedOver?'negative':'']
  ];
  const budgetRow=(name,spent,cap,attrs,note='',edit='')=>{
    const left=cap-spent, pct=spent/cap*100;
    return `<li class="budget-visual-row"><button class="category-budget-title" ${attrs}>
      <strong>${esc(name)}</strong><span class="${left<0?'negative':''}">${display(spent)} / ${display(cap)}</span>${icon('right',14)}</button>
      ${hidden?'':progress(pct,budgetTone(pct))}
      <div class="category-budget-meta"><span><b class="${amountTone(left)}">${display(Math.abs(left))} ${left<0?'over budget':'remaining'}</b>
      ${note}</span>${edit}</div></li>`;
  };
  const categoryBody=`<ul class="category-budget-list" aria-label="Monthly budget utilization">
    ${limit?budgetRow('Total utilization',stats.spend,limit,dateDrill('spend',interval)):''}
    <li class="budget-visual-row budget-other"><button type="button" class="category-budget-title" ${dateDrill('unbudgeted-spend',interval)}>
      <strong>Other spending<small>Categories without a limit</small></strong><span class="${amountTone(-other)}">${display(other)}</span>${icon('right',14)}</button></li>
    ${rows.map(b=>budgetRow(b.category,b.spent,b.limit,dateDrill('category',interval,b.category),
      (b.rollover?' · '+display(b.rollover)+' carried over':'')+(daysLeft>0&&b.left>=0?' · '+display(Math.floor(b.left/daysLeft))+'/day':''),
      isPhone?'':btn('edit','Edit','budget','',`data-value="${esc(b.category)}" aria-label="Edit ${esc(b.category)} budget"`))).join('')}</ul>`;
  const budgetSubtitle=rows.length?`${display(allocated)} across ${rows.length} category limit${rows.length===1?'':'s'}`:'No category limits set';
  return heading('budgets',actions) + `<div class="cards budget-cards">
    ${metricCard('Posted spending',display(stats.spend),'out',amountTone(-stats.spend),'Purchases minus refunds',dateDrill('spend',interval))}
    ${metrics.map(([label,value,glyph,detail,tone])=>`<article class="card metric ${tone}"><span class="metric-top">${label}${mark(glyph)}</span>
    <strong class="metric-value">${value}</strong><p class="metric-foot">${detail}</p></article>`).join('')}</div><div class="report-stack">
    ${panel('Monthly budget utilization',`${monthName(month)} · ${budgetSubtitle}`,'',categoryBody)}
    ${budgetTrend(state,month,asOf(),budgetCategory,budgetMonths,display,hidden)}
    ${baseline.count?`<details class="panel calculation"><summary>Historical budget starting points</summary>
      <p>Average net spending across ${baseline.count} completed month${baseline.count===1?'':'s'} before ${monthName(month)}. Limits only change when you save them.</p>
      <ul class="wealth-breakdown">${Object.entries(baseline.amounts).filter(([,value])=>value>0)
        .sort((a,b)=>b[1]-a[1]).map(([category,value])=>`<li><span>${esc(category)}</span><strong>${display(value)}</strong></li>`).join('')}</ul></details>`:''}
    <details class="panel calculation"><summary>Budget methodology</summary><p>Spent is posted USD purchases minus refunds. Remaining = limit − spending.
    Other spending is total net spending minus net spending in categories with active limits. The overall limit covers both amounts.
    The pace estimate divides spending so far by elapsed calendar days and multiplies by the days in this month. Bills and irregular spending can change the result.</p></details></div>`;
}
function accountPage() {
  const groups = [['Bank accounts',state.accounts.filter(a=>a.type!=='credit')],['Credit cards',state.accounts.filter(a=>a.type==='credit')]];
  const samplePay = monthRows().filter(t=>!t.pending && t.kind==='payment');
  const known = currentBalances(state.accounts);
  const {assets,liabilities:debt,net}=balanceTotals(known);
  const balanceCards = `<div class="full-grid">${[['Tracked assets',assets],['Tracked debt',debt],['Tracked net worth',net]].map(([label,n])=>
    `<div class="panel block"><span class="small">${label}</span><strong class="insight-value ${amountTone(label==='Tracked debt'?-n:n)}">${known.length?display(n):'—'}</strong><p>${known.length} accounts with USD balances</p></div>`).join('')}</div>`;
  return heading('accounts',(isPhone?'':btn('plus','Add account','account')+' '+btn('bank','Connect a bank','connect','primary'))) + balanceCards +
    wealthPanel(state,asOf(),wealthAccount,display,wealthMode,hidden) + wealthAllocation(state.accounts,display,hidden) +
    groups.map(([label,rows])=>`<section><div class="panel-head"><h2>${label}</h2></div>
      ${rows.length?`<div class="full-grid">${rows.map(a=>{
        const liability=a.liability || {}, utilization=a.balance!=null && a.limit>0 ? Math.round(a.balance/a.limit*100) : null;
        return `<article class="panel block account-card"><header><div><h2>${esc(a.name)}</h2><p>${esc(a.institution)}${a.mask?' · ••'+esc(a.mask):''}</p></div>${mark(a.type==='credit'?'card':'bank')}</header>
          <span class="small">${a.type==='credit'?'Current card balance':'Current balance'}</span><strong class="balance ${amountTone(['credit','loan'].includes(a.type)?-a.balance:a.balance)}">${cardMoney(a.balance,a.currency)}</strong>
          ${a.available!=null?`<p>Available balance ${cardMoney(a.available,a.currency)}</p>`:''}
          ${utilization!=null?`<p>${hidden?'••••':utilization+'%'} of ${cardMoney(a.limit,a.currency)} credit limit</p>`:''}
          ${liability.next_payment_due_date?`<p>Next due ${dateLabel(liability.next_payment_due_date)}${liability.minimum_payment_amount!=null?` · Minimum ${cardMoney(Math.round(liability.minimum_payment_amount*100),a.currency)}`:''}</p>`:''}
          ${liability.last_statement_balance!=null?`<p>Last statement ${cardMoney(Math.round(liability.last_statement_balance*100),a.currency)}</p>`:''}
          ${liability.last_payment_date?`<p>Last payment ${dateLabel(liability.last_payment_date)}${liability.last_payment_amount!=null?` · ${cardMoney(Math.round(liability.last_payment_amount*100),a.currency)}`:''}</p>`:''}
          ${a.balance_at?`<p class="small">Balance received ${dateLabel(a.balance_at)}</p>`:''}
          <div class="inline-actions">${btn('ledger','Transactions','account-ledger','',`data-id="${esc(a.id)}"`)}
          ${!isPhone&&(state.demo||a.id.startsWith('local:'))?btn('edit','Edit','account','',`data-id="${esc(a.id)}"`):''}</div></article>`;
      }).join('')}</div>`:`<div class="panel">${empty(label==='Credit cards'?'No credit cards yet':'No bank accounts yet')}</div>`}</section>`).join('') +
    panel('Card payments',monthName(month),monthPicker(),samplePay.length?activityList(samplePay):empty('No posted card payments this month'));
}
function movement() {
  const rows=monthRows().filter(t=>['payment','transfer','unresolved'].includes(t.kind));
  const posted=rows.filter(t=>!t.pending&&t.date<=asOf());
  const stats=summarize(posted);
  const interval=[month+'-01',[asOf(),endOfMonth(month)].sort()[0]];
  const paired=posted.filter(t=>t.pair).length;
  const byId=new Map(state.transactions.map(t=>[t.id,t]));
  const routes=new Map();
  for (const t of posted) {
    const target=t.pair&&byId.get(t.pair);
    if (t.amount>=0||t.currency!=='USD'||!target||target.amount<=0||!['transfer','payment'].includes(t.kind)) continue;
    const key=JSON.stringify([t.account,target.account]);
    const entry=routes.get(key)||{amount:0,ids:[],from:t.account,to:target.account};
    entry.amount-=t.amount;
    entry.ids.push(t.id);
    routes.set(key,entry);
  }
  const routeRows=[...routes.values()].sort((a,b)=>b.amount-a.amount);
  const flowGraphic=(()=>{
    if (hidden||!routeRows.length) return '';
    const flows=routeRows.slice(0,8);
    const total=flows.reduce((n,flow)=>n+flow.amount,0);
    const positions=side=>{
      const groups=new Map();
      for (const flow of flows) groups.set(flow[side],(groups.get(flow[side])||0)+flow.amount);
      let y=8;
      const space=(150-(groups.size-1)*6)/total;
      return {space, nodes:[...groups].map(([id,amount])=>{
        const node={id,y,height:amount*space,offset:0};
        y+=node.height+6;
        return node;
      })};
    };
    const left=positions('from'),right=positions('to');
    const edges=flows.map(flow=>{
      const a=left.nodes.find(n=>n.id===flow.from),b=right.nodes.find(n=>n.id===flow.to);
      const ay=a.y+a.offset, by=b.y+b.offset, ah=flow.amount*left.space,bh=flow.amount*right.space;
      a.offset+=ah;b.offset+=bh;
      return `<path d="M122 ${ay} C220 ${ay} 280 ${by} 378 ${by} V${by+bh} C280 ${by+bh} 220 ${ay+ah} 122 ${ay+ah}Z"/>`;
    }).join('');
    const nodes=(side,x,anchor)=>side.nodes.map(n=>`<text x="${x}" y="${n.y+n.height/2}" text-anchor="${anchor}">${esc((accounts().get(n.id)?.name||'Account').slice(0,21))}</text>`).join('');
    return `<svg class="account-flow-chart" viewBox="0 0 500 168" role="img" aria-label="Largest matched money flows from sending accounts to receiving accounts">${edges}${nodes(left,116,'end')}${nodes(right,384,'start')}</svg>`;
  })();
  return heading('movement',monthPicker()) + `<div class="cards">
    ${metricCard('Outgoing card payments',display(stats.payments),'card','neutral-amount','Posted USD debits',dateDrill('payment',interval))}
    ${metricCard('Outgoing transfers',display(stats.transfers),'repeat','neutral-amount','Posted USD debits',dateDrill('transfer',interval))}
    <article class="panel block"><span class="small">Matched records</span><strong class="insight-value">${paired}</strong><p>Entries linked to another account</p></article>
    ${metricCard('Unresolved movement',fmt.format(stats.unresolved),'flag','warning-amount','Review to confirm the purpose',dateDrill('unresolved',interval))}
    </div><div class="report-stack">
    ${panel('Matched account flows',monthName(month)+' · counted once on the outgoing side','',
      routeRows.length?`${flowGraphic}<ul class="wealth-breakdown">${routeRows.map(flow=>`<li>
      <button class="text-button" data-action="flow-detail" data-value="${esc(JSON.stringify(flow.ids))}">
        ${esc(accounts().get(flow.from)?.name||'Account')} → ${esc(accounts().get(flow.to)?.name||'Account')}</button>
      <strong>${display(flow.amount)}</strong></li>`).join('')}</ul>`:empty('No matched account flows'))}
    ${panel('Card payments',monthName(month),'',rows.some(t=>t.kind==='payment')?activityList(rows.filter(t=>t.kind==='payment')):empty('No card payments in this month'))}
    ${panel('Transfers',monthName(month),'',rows.some(t=>t.kind==='transfer')?activityList(rows.filter(t=>t.kind==='transfer')):empty('No transfers in this month'))}
    ${panel('Unresolved movement','Open a record to review the bank description','',rows.some(t=>t.kind==='unresolved')?activityList(rows.filter(t=>t.kind==='unresolved')):empty('No unresolved movement'))}
    </div>`;
}
function reviewGroups() {
  const groups=new Map();
  for (const t of state.transactions.filter(t=>t.review&&!t.pending)) {
    const key=JSON.stringify([t.rule_key||t.id,t.amount>0?'credit':'debit',t.currency,t.suggested_kind||t.kind,t.suggestion||'']);
    if (!groups.has(key)) groups.set(key,[]);
    groups.get(key).push(t);
  }
  return [...groups.entries()].sort((a,b)=>Number(b[1].some(t=>t.suggestion))-Number(a[1].some(t=>t.suggestion)) || b[1].length-a[1].length);
}
function reviewPage() {
  const groups=reviewGroups(), count=groups.reduce((n,[,rows])=>n+rows.length,0);
  const filtered = groups.filter(([,rows])=>!reviewFilter ||
    (reviewFilter==='suggestions' ? rows.some(t=>t.suggestion) : rows.some(t=>t.kind==='unresolved')));
  return heading('review',`<span class="pill ${count?'warn':'good'}">${count} to review</span>`) +
    panel('Categorization review','',`<select aria-label="Review filter" data-change="review-filter">${[['','All items'],['suggestions','Has a suggestion'],['movement','Unclear payments']].map(([k,v])=>option(k,v,reviewFilter)).join('')}</select>`,filtered.length?
      `<ul class="review-list" aria-label="Flagged transactions">${filtered.map(([key,rows])=>{
        const first=rows[0], name=first.counterparty || first.merchant;
        const amount=rows.reduce((n,t)=>n+t.amount,0);
        return `<li><button type="button" class="review-item" data-action="review-group" data-value="${esc(key)}">
        <span class="review-name"><strong>${esc(name)}</strong>
          <small>${esc(first.decision)}${first.payment_memo?` · ${esc(first.payment_memo)}`:''}</small></span>
        <span class="review-tags">${first.suggestion?badge(first.suggestion,'purple'):''}</span>
        <span class="review-amount"><strong class="${transactionTone(first)}">${cardMoney(amount,first.currency)}</strong>
          <small>${rows.length} ${rows.length===1?'entry':'entries'}</small></span>${icon('right',14)}</button></li>`;
      }).join('')}</ul>` : empty(count?'No matching items':'You’re caught up'));
}
async function checkCompanion(start = false) {
  if (checkingCompanion) return;
  checkingCompanion = true;
  render();
  try {
    companionLink = await client('/api/iphone-link', start ? {} : undefined);
  } catch (error) {
    companionLink = {message:error.message, can_start:false};
  } finally {
    checkingCompanion = false;
    if (view()==='settings') render();
  }
}
function iphoneSettings() {
  const preview = state.phoneUrl || 'http://127.0.0.1:4318/phone.html';
  const url = companionLink?.url;
  const status = checkingCompanion ? 'Checking Tailscale…' : companionLink?.message || 'Check your Mac’s private link.';
  return `<section class="panel block" id="iphone-companion">
    <div class="action-row phone-link-heading"><h2>iPhone companion</h2>
      <span class="pill ${url?'good':''}" role="status">${esc(status)}</span></div>
      ${url ? `${companionLink.peer_count===0 ? '<div class="banner warn">Tailscale on this Mac sees no other devices. On your iPhone, connect to the same Tailscale account and look for this Mac in the device list.</div>' : ''}
      <div class="phone-link-row"><a href="${esc(url)}" target="_blank" rel="noopener" class="phone-url">${esc(url)}</a>
        ${btn('','Copy link','copy-phone-link')}</div>
        <ol class="phone-steps">
          <li>Open <strong>Tailscale</strong> on your iPhone. Sign in with the same account you used on this Mac and turn on <strong>Connected</strong>. Look for this Mac in the device list.</li>
          <li>Open the exact HTTPS link above in Safari. Tap <strong>Share → Add to Home Screen</strong>, then open Fluxline from its new icon.</li>
          <li>Enter your pairing key from this page. Create a passphrase of at least 12 characters, then tap <strong>Pair and save snapshot</strong>.</li>
        </ol>
        ${state.phoneEnabled ? '<p>Already paired? Open the Home Screen app and unlock with your current passphrase.</p>' : ''}
        <p>While your Mac is awake and running Fluxline, tap the <strong>refresh icon</strong> on your iPhone to sync. When the Mac is off, unlock the last saved snapshot.</p>` :
        '<p>Once private HTTPS is ready, this page will show the Safari link and pairing steps.</p>'}
      <div class="inline-actions">
        ${!url && companionLink?.can_start ? btn('phone','Start private link','start-iphone-link','primary',checkingCompanion?'disabled':'') : ''}
        ${url ? btn('lock',state.phoneEnabled?'Replace pairing key':'Generate pairing key','pair','primary') : ''}
        ${btn('sync','Check connection','check-iphone-link','',checkingCompanion?'disabled':'')}
        <a class="text-button" href="${esc(preview)}" target="_blank" rel="noopener">Preview on this Mac ${arrow}</a>
        ${state.phoneEnabled?btn('lock','Revoke web access','unpair','danger'):''}
      </div>
      ${typeof state.nativeEnabled==='boolean' ? `<h3>Native iPhone app</h3>
        <p>Use this Mac’s private link and a separate sync key in the Swift app. This key allows reading and editing your ledger, including accounts, statements, budgets, goals, investments and rules. Keep it private. Bank administration also requires direct bank access.</p>
        <div class="inline-actions">
          ${url?btn('lock',state.nativeEnabled?'Replace native sync key':'Create native sync key','native-pair'):''}
          ${state.nativeEnabled?btn('lock','Revoke native sync','native-revoke','danger'):''}
        </div>` : ''}
    </section>`;
}
function settings() {
  const appearance = `<section class="panel block appearance">
    <div><h2>Appearance</h2><p>System follows this device’s light or dark mode.</p></div>
    ${themePicker()}</section>`;
  if (isPhone) {
    const latest=state.items.filter(i=>i.last_sync).map(i=>i.last_sync).sort().at(-1);
    return heading('settings') + appearance + panel('iPhone snapshot','', '', `<div class="panel-body">
      ${listDetails([
        ['Status',state.offline?'Offline snapshot':'Snapshot available'],
        ['Saved on this device',state.captured?esc(timeLabel(state.captured)):'—'],
        ['Latest bank sync in snapshot',latest?esc(timeLabel(latest)):'—']
      ])}
      <p>Categorize transactions, edit budgets, and manage bank connections on your Mac.</p>
      <div class="inline-actions snapshot-actions">${btn('sync',refreshingPhone?'Refreshing…':'Refresh snapshot','phone-sync','',refreshingPhone?'disabled':'')}
      ${btn('lock','Lock snapshot','phone-lock')}${btn('','Forget snapshot','phone-clear','danger')}</div></div>`);
  }
  return heading('settings') + appearance + `<div class="stacked">
    <section class="panel block"><h2>Bank connections</h2>
    <p>${state.demo ? 'This sample ledger is separate from your personal data. Set LEDGER_PROFILE=personal in .env and restart to begin.' : state.plaid ? 'Plaid sync runs while the Mac app is running. You can also sync now.' : 'Add Plaid credentials to .env for automatic feeds, or use CSV statements.'}</p>
    <div class="inline-actions">${btn('bank','Connect a bank','connect','primary')}${btn('sync','Sync now','sync')}${btn('upload','Import CSV','import')}</div>
    ${state.items.map(i=>`<div class="action-row"><div><strong>${esc(i.institution || 'Bank connection')}</strong><p>${esc(i.environment)} · ${i.last_sync?esc(timeLabel(i.last_sync)):'Waiting for first sync'}${i.history_status==='HISTORICAL_UPDATE_COMPLETE'?' · History loaded':''}</p>
      ${i.error?`<span class="pill bad">${esc(i.error)}</span>`:''}</div><div class="inline-actions">${btn('sync','Reconnect','connect','',`data-id="${esc(i.id)}"`)}${btn('','Disconnect','disconnect','danger',`data-id="${esc(i.id)}"`)}</div></div>`).join('')}
    </section>
    ${iphoneSettings()}
    <section class="panel block"><h2>Learned rules</h2><p>Person-to-person rules match the recipient or sender, direction, and memo.</p>
    ${Object.entries(state.rules).map(([key,r])=>`<div class="action-row"><span>${esc(key)} → <strong>${esc(r.category)}</strong></span>${btn('close','Remove','rule-remove','',`data-value="${esc(key)}"`)}</div>`).join('') || '<p>No merchant rules yet.</p>'}</section>
    <section class="panel block"><h2>Data and privacy</h2><p>SQLite stores your data on this Mac. The desktop editor listens on loopback. Plaid is contacted only when you enable it in the personal profile.</p>
    <p>Analytics use posted USD activity. Accounts and transactions in other currencies remain visible with their own currency.</p></section>
  </div>`;
}
function openDialog(title, subtitle, body, submit, layout = '') {
  dialog.className = layout;
  if (dialog.open) dialog.close();
  dialog.setAttribute('aria-labelledby','dialog-title');
  dialog.innerHTML = `<header class="dialog-head"><div><h2 id="dialog-title">${title}</h2>${subtitle ? `<p>${subtitle}</p>` : ''}</div><button type="button" class="icon-button" aria-label="Close dialog" data-action="close">${icon('close',15)}</button></header><div class="dialog-body">${body}</div>`;
  dialog.showModal();
  if (submit) {
    const form = dialog.querySelector('form');
    form.addEventListener('submit', async event => {
      event.preventDefault();
      const error = form.querySelector('.form-error');
      const button = form.querySelector('[type=submit]');
      button.disabled = true;
      error.textContent = '';
      try { await submit(new FormData(form),form); }
      catch (e) { error.textContent = e.message; }
      finally { button.disabled = false; }
    });
  }
}
const field = (label,control) => `<label class="field">${label}${control.replace(/^(<\w+)/, `$1 aria-label="${esc(label)}"`)}</label>`;
const input = (name,value='',attributes='') => `<input name="${name}" value="${esc(value)}" ${attributes}>`;
const select = (name, values) => `<select name="${name}">${values}</select>`;
const formEnd = (text = 'Save',extra = '') => `<div class="form-error" role="alert"></div><div class="form-actions">${extra}${btn('','Cancel','close')}<button class="button primary" type="submit">${text}</button></div>`;
const listDetails = rows => `<dl class="details">${rows.filter(([,v])=>v!=null&&v!=='').map(([k,v])=>`<dt>${esc(k)}</dt><dd>${v}</dd>`).join('')}</dl>`;
async function save(path, data, message) {
  await client(path,data);
  dialog.close();
  await refresh();
  notify(message);
}
function detail(id) {
  const t = state.transactions.find(row=>row.id===id);
  if (!t) return;
  const a = accounts().get(t.account), other = state.transactions.find(row=>row.id===t.pair);
  const location = ['address','city','region','postal_code','country'].map(k=>t.raw?.location?.[k]).filter(Boolean).join(', ');
  const stampField = (date, datetime) => typeof datetime === 'string' && /T\d{2}:\d{2}/.test(datetime) ?
    `<code class="record-value">${esc(datetime)}</code>` :
    date ? `<code class="record-value">${esc(date)}</code> <span class="muted">Date only</span>` : '—';
  const bankCategory = t.raw?.personal_finance_category || {};
  const summary=listDetails([
    ['Account',esc(a?.name || 'Unknown account')],['Activity',esc(labels[t.kind])],['Category',esc(t.category)],
    ['Status',t.pending?'Pending':'Posted'],['Counterparty',esc(t.counterparty)],['Payment memo',esc(t.payment_memo)],
    ['Suggested category',esc(t.suggestion)],['Categorization',esc(t.decision)],['Note',isPhone?esc(t.note):''],
    ['Counterpart',other?btn('repeat',esc(accounts().get(other.account)?.name || 'Open matching transaction'),'detail','ghost',`data-id="${esc(other.id)}"`):'']
  ]);
  const fields = listDetails([
    ['Posted',t.pending?'Pending':stampField(t.date,t.raw?.datetime)],
    ['Authorized',stampField(t.authorized,t.raw?.authorized_datetime)],['Bank record date',stampField(t.date,null)],
    ['Institution',esc(a?.institution)],['Confidence',esc(t.confidence)],
    ['Plaid category',bankCategory.detailed?`<code class="record-value">${esc(bankCategory.detailed)}</code>`:''],
    ['Plaid confidence',esc(bankCategory.confidence_level)],['Transaction ID',`<code class="record-value">${esc(t.id)}</code>`],
    ['Amount in minor units',hidden?'••••':fmt.format(t.amount)],['Linked record ID',t.pair?`<code class="record-value">${esc(t.pair)}</code>`:''],['Original description',esc(t.original)],['Payment channel',esc(t.raw?.payment_channel)],
    ['Location',esc(location)],['Source',esc(t.source)],['Currency',esc(t.currency)],
  ]);
  const choices = t.amount>0 ? ['refund','income','payment','transfer','reward'] : ['expense','payment','transfer','reward'];
  const initialKind = t.suggested_kind || (t.kind==='unresolved' && t.suggestion ? (t.amount>0?'refund':'expense') : t.kind);
  const kindSelect = `<select name="kind" required>${option('','Choose activity type',choices.includes(initialKind)?initialKind:'')}${choices.map(key=>option(key,labels[key],initialKind)).join('')}</select>`;
  const catSelect = select('category','');
  const edit = isPhone?'':`<form><div class="form-grid">${field('Activity type',kindSelect)}${field('Category',catSelect)}</div>
    ${field('Note',`<textarea name="note" maxlength="2000">${esc(t.note)}</textarea>`)}
    ${learnControl(t,t.review && t.kind!=='unresolved')}${formEnd('Save correction')}</form>`;
  const raw = hidden?'':`<details><summary>Source record</summary><pre>${esc(JSON.stringify(t.raw,null,2))}</pre></details>`;
  openDialog(esc(t.merchant),`<strong class="${transactionTone(t)}">${esc(signed(t,hidden))}</strong> · ${dateLabel(t.date)}`,`${summary}<details><summary>Bank details and identifiers</summary>${fields}</details>${raw}${edit}`,isPhone?null:async values=>{
    await save('/api/correct',{id,rule:{kind:values.get('kind'),category:values.get('category')},learn:values.has('learn'),
      note:values.get('note')},'Transaction updated');
  },'record-dialog');
  if (!isPhone) {
    const kind = dialog.querySelector('[name=kind]'), category = dialog.querySelector('[name=category]');
    const populate = () => {
      if (!kind.value) { category.innerHTML=option('','Choose activity type first');return; }
      const set = categoriesForKind(kind.value);
      const suggested = t.review && t.suggestion ? t.suggestion : t.category;
      const selected = set.includes(suggested)?suggested:(set.includes('Uncategorized')?'Uncategorized':set[0]);
      category.innerHTML = set.map(c=>option(c,c,selected)).join('');
    };
    kind.addEventListener('change',populate);
    populate();
  }
}
function openDrill(node) {
  const {drill:kind,value,month:m,start,end,account} = node.dataset;
  const interval = start && end ? [start,end] : [m+'-01',[endOfMonth(m),asOf()].sort()[0]];
  const all = inRange(state.transactions,...interval).filter(t=>!account||t.account===account)
    .filter(t=>kind==='period' || kind==='month' || !t.pending&&t.currency==='USD');
  const categorySpend = t => ['expense','refund'].includes(t.kind);
  const budgeted = kind==='unbudgeted-spend' ? new Set(budgetList(interval[0].slice(0,7)).map(b=>b.category)) : null;
  const categories = kind==='other' ? summarize(all).categories : {};
  const top = Object.entries(categories).filter(([,n])=>n>0).sort((a,b)=>b[1]-a[1]).slice(0,5).map(([k])=>k);
  const rows = all.filter(t=>({
    income:t.kind==='income', 'income-category':t.kind==='income'&&t.category===value, 'income-source':t.kind==='income'&&(t.rule_key||t.merchant)===value,
    spend:categorySpend(t), weekday:categorySpend(t)&&new Date(t.date+'T00:00:00Z').getUTCDay()===Number(value), cash:categorySpend(t)||['income','reward'].includes(t.kind),
    'income-spending':categorySpend(t)||t.kind==='income',
    essential:categorySpend(t)&&spendingGroups.essential.includes(t.category),
    discretionary:categorySpend(t)&&spendingGroups.discretionary.includes(t.category),
    'other-spend':categorySpend(t)&&!spendingGroups.essential.includes(t.category)&&!spendingGroups.discretionary.includes(t.category),
    'unbudgeted-spend':categorySpend(t)&&budgeted&&!budgeted.has(t.category),
    category:categorySpend(t)&&t.category===value,other:categorySpend(t)&&!top.includes(t.category)&&(categories[t.category]||0)>0,
    payment:t.kind==='payment',transfer:t.kind==='transfer',
    'merchant-group':(t.rule_key||t.merchant)===value&&t.kind==='expense',
    purchases:t.kind==='expense',refunds:t.kind==='refund',reward:t.kind==='reward',unresolved:t.kind==='unresolved',
    period:true,month:true
  })[kind]);
  const title = ({income:'Income',spend:'Net spending',weekday:['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'][Number(value)]+' spending',cash:'Net cash flow',category:value,'income-category':value==='Income'?'General income':value,other:'Other categories',
    payment:'Card payments',transfer:'Transfers','merchant-group':rows[0]?.merchant || 'Merchant activity',
    'income-source':rows[0]?.merchant || 'Income source',purchases:'Gross purchases',refunds:'Refunds',reward:'Cash rewards',
    essential:'Essential spending',discretionary:'Discretionary spending','other-spend':'Other spending',
    'unbudgeted-spend':'Other spending',
    'income-spending':'Income and net spending',
    unresolved:'Unresolved movement',month:'Monthly transactions',period:'Transactions in this period'})[kind];
  const stats=summarize(rows);
  const total=({income:stats.income,'income-category':stats.income,'income-source':stats.income,spend:stats.spend,weekday:stats.spend,cash:stats.net,category:stats.spend,other:stats.spend,
    essential:stats.spend,discretionary:stats.spend,'other-spend':stats.spend,'unbudgeted-spend':stats.spend,
    payment:stats.payments,transfer:stats.transfers,'merchant-group':stats.spend,purchases:stats.spend,refunds:stats.refunds,reward:stats.rewards})[kind];
  const formula = ({spend:'Gross purchases − refunds',category:'Category purchases − refunds',other:'Purchases − refunds across the remaining positive categories',
    'unbudgeted-spend':'Net spending across categories without an active limit',
    cash:'Income − net spending + cash rewards',payment:'Sum of outgoing card payments',transfer:'Sum of outgoing transfers',
    unresolved:'Bank movements awaiting classification'})[kind];
  const breakdown=kind==='unbudgeted-spend'&&rows.length? `<section class="budget-drill"><h3>By category</h3>
    <ul class="wealth-breakdown">${Object.entries(stats.categories).sort((a,b)=>b[1]-a[1]||a[0].localeCompare(b[0])).map(([category,amount])=>`
      <li><button class="text-button" ${dateDrill('category',interval,category,account)}>${dot(category)} ${esc(category)}</button>
        <strong class="${amountTone(-amount)}">${display(amount)}</strong>
        ${!isPhone&&interval[0].slice(0,7)===month&&spending.includes(category)?btn('','Set limit','budget','ghost',
          `data-value="${esc(category)}" aria-label="Set limit for ${esc(category)}"`):''}</li>`).join('')}</ul>
    <h3>Transactions</h3></section>`:'';
  const summary=kind==='income-spending'?` · Income ${display(stats.income)} · Net spending ${display(stats.spend)}`:
    total!=null?' · '+display(total):'';
  openDialog(esc(title),`${rangeName(...interval)} · ${rows.length} transaction${rows.length===1?'':'s'}${summary}`,
    `${formula?`<p class="drill-formula">${formula}</p>`:''}${breakdown}${rows.length?activityList(rows):empty('No transactions for this total')}`,null,'wide-dialog');
}
function numberCents(value) {
  if (value === '') return null;
  const n=Number(value);
  if (!Number.isFinite(n) || !/^-?\d+(?:\.\d{1,2})?$/.test(value)) throw Error('Enter the amount with at most two decimal places.');
  return Math.round(n*100);
}
function asDollars(value) { return value==null?'':(value/100).toFixed(2); }
function budgetEditor(category) {
  const selected = category || 'Groceries';
  const current = state.budgets[month]?.[selected] ?? state.budgets['*']?.[selected];
  openDialog('Set a budget',monthName(month),`<form>
    ${field('Category',select('category',spending.map(k=>option(k,k,selected)).join('')))}
    ${field('Applies to',select('scope',option(month,monthName(month),state.budgets[month]?.[selected]!=null?month:'*')+option('*','Every month',state.budgets[month]?.[selected]!=null?month:'*')))}
    ${field('Monthly limit (USD)',input('amount',asDollars(current),'type="number" min="0" step="0.01" required'))}
    <label class="check"><input type="checkbox" name="rollover" ${state.rollover?.[selected]?'checked':''}> Carry unused budget into future months</label>
    <p>Use 0 to turn off the limit for this scope. Remove an override to restore its recurring limit.</p>
    ${formEnd('Save budget',btn('','Remove limit','budget-remove','danger'))}</form>`,
    async values=>{
      const category=values.get('category'), enabled=values.has('rollover'), scope=values.get('scope');
      const already=Boolean(state.rollover?.[category]), rollover=enabled===already?undefined:enabled;
      if (rollover===true&&scope==='*') throw Error('Choose a starting month to enable rollover.');
      await save('/api/budget',{month:scope,category,amount:numberCents(values.get('amount')),rollover},'Budget saved');
    });
  const form=dialog.querySelector('form');
  for (const name of ['category','scope']) form.elements[name].addEventListener('change',()=>{
    form.elements.amount.value=asDollars(state.budgets[form.elements.scope.value]?.[form.elements.category.value]);
    if (name==='category') form.elements.rollover.checked=Boolean(state.rollover?.[form.elements.category.value]);
  });
}
function budgetPlanEditor() {
  const defaults = state.budgets['*'] || {};
  const currentMonth = month;
  const updateFields = (form, scope, values) => {
    for (const [key] of budgetFields) {
      const element = form.elements[key];
      element.value=asDollars(values[key]);
      element.placeholder=scope===currentMonth&&defaults[key]!=null?'Recurring '+asDollars(defaults[key]):'—';
    }
  };
  openDialog('Edit budget plan',monthName(currentMonth),`<form>
    ${field('Applies to',select('scope',option(currentMonth,'This month',currentMonth)+option('*','Recurring every month',currentMonth)))}
    <p>Blank values use the recurring limit for this month. Enter 0 to disable a limit for this month.</p>
    <div class="form-grid budget-form">${budgetFields.map(([key,label])=>field(esc(label),input(key,'','type="number" min="0" max="1000000000" step="0.01"'))).join('')}</div>
    ${formEnd('Save plan',btn('','Use previous month','budget-copy'))}</form>`,async values=>{
    const scope=values.get('scope'), existing=state.budgets[scope]||{};
    const limits=Object.fromEntries(budgetFields.map(([key])=>[key,numberCents(values.get(key))])
      .filter(([key,amount])=>(existing[key]??null)!==amount));
    await save('/api/budgets',{month:scope,limits},'Budget plan saved');
  },'wide-dialog');
  const form=dialog.querySelector('form');
  const load=()=>updateFields(form,form.elements.scope.value,state.budgets[form.elements.scope.value]||{});
  form.elements.scope.addEventListener('change',load);
  load();
}
function reviewGroupEditor(key) {
  const rows = reviewGroups().find(([group])=>group===key)?.[1];
  if (!rows) return;
  const first=rows[0], name=first.counterparty || first.merchant;
  if (isPhone) {
    if (rows.length===1) { detail(first.id); return; }
    openDialog(esc(name), rows.length+' flagged transactions',
      `${first.suggestion?`<p class="drill-formula">Suggested category <strong>${esc(first.suggestion)}</strong></p>`:''}
      ${activityList(rows)}`,null,'wide-dialog');
    return;
  }
  editMerchantGroup(rows,'Review activity',name);
}
function learnControl(t, checked) {
  if (!t.rule_key) return '';
  const peer = t.rule_key.startsWith('peer:');
  return `<label class="check"><input type="checkbox" name="learn" ${checked&&!peer?'checked':''}>
    ${peer?'Remember for this person, direction, and memo':'Remember this merchant rule'}</label>`;
}
function editMerchantGroup(rows, title, subtitle, category) {
  const first=rows[0], choices=first.amount>0?['refund','income','transfer','payment','reward']:['expense','transfer','payment','reward'];
  const suggestions = [...new Set(rows.map(t=>t.suggestion).filter(Boolean))];
  const suggested = category || (suggestions.length===1?suggestions[0]:first.category);
  const kinds = [...new Set(rows.map(t=>t.suggested_kind).filter(Boolean))];
  const initial = category ? 'expense' : kinds.length===1 ? kinds[0] : first.kind==='unresolved' && suggestions.length===1 ? (first.amount>0?'refund':'expense') : first.kind;
  openDialog(title,esc(subtitle),`${activityList(rows)}
    <form class="review-form"><div class="form-grid">${field('Activity type',`<select name="kind" required>${option('','Choose activity type',choices.includes(initial)?initial:'')}${choices.map(k=>option(k,labels[k],initial)).join('')}</select>`)}
    ${field('Category',select('category',''))}</div>
    ${learnControl(first,!category&&first.kind!=='unresolved')}
    ${formEnd(`Apply to ${rows.length} transaction${rows.length===1?'':'s'}`)}</form>`, async values=>
      save('/api/review/batch',{ids:rows.map(t=>t.id),rule:{kind:values.get('kind'),category:values.get('category')},
        learn:values.has('learn')},'Transactions categorized'),'wide-dialog');
  const form=dialog.querySelector('form');
  const populate=()=>{
    const kind=form.elements.kind.value;
    if (!kind) { form.elements.category.innerHTML=option('','Choose activity type first');return; }
    const choices=categoriesForKind(kind);
    form.elements.category.innerHTML=choices.map(c=>option(c,c,choices.includes(suggested)?suggested:(choices.includes('Uncategorized')?'Uncategorized':choices[0]))).join('');
  };
  form.elements.kind.addEventListener('change',populate);
  populate();
}
function accountEditor(id) {
  const a = accounts().get(id);
  openDialog(a?'Edit account':'Add an account','Create a local account for bank or card statements.',`<form>
    ${field('Account name',input('name',a?.name,'required maxlength="100"'))}
    ${field('Institution',input('institution',a?.institution,'maxlength="100"'))}
    <div class="form-grid">${field('Account type',select('kind',[['checking','Checking'],['savings','Savings'],['credit','Credit card'],['loan','Loan'],['investment','Investment'],['other','Other']].map(([k,v])=>option(k,v,a?.type)).join('')))}
    ${field('Last four digits',input('mask',a?.mask,'maxlength="4" inputmode="numeric" pattern="[0-9]{0,4}"'))}</div>
    <div class="form-grid">${field('Currency',input('currency',a?.currency??'USD','required maxlength="3" pattern="[A-Za-z]{3}"'))}
    ${field('Current balance',input('balance',asDollars(a?.balance),'type="number" step="0.01"'))}</div>
    ${field('Credit limit (optional)',input('limit',asDollars(a?.limit),'type="number" min="0" step="0.01"'))}
    ${formEnd('Save account')}</form>`,async values=>{
    await save('/api/account',{...Object.fromEntries(values),id:id||null,currency:values.get('currency').toUpperCase(),
      balance:numberCents(values.get('balance')),limit:numberCents(values.get('limit'))},'Account saved');
  });
}
function importDialog() {
  if (!state.accounts.length) {
    openDialog('Add an account for your statement','','<p>Choose or create an account before importing a CSV statement.</p>'+
      btn('plus','Add account','account','primary'));
    return;
  }
  let confirmed;
  openDialog('Import a CSV statement','Inspect the rows before saving them.',`<form>
    ${field('Account',select('account',state.accounts.map(a=>option(a.id,a.name,accountFilter)).join('')))}
    ${field('Statement file',input('file','','type="file" accept=".csv,text/csv" required'))}
    <label class="check"><input type="checkbox" name="outflows"> Positive amounts are purchases in this file</label>
    <p>Required columns are Date, Description or Merchant, and Amount or Debit/Credit. Optional columns include Transaction ID, Category, Currency and Points.</p>
    <div class="import-preview" aria-live="polite"></div>
    ${formEnd('Preview import')}</form>`,async (values,form)=>{
    const file=values.get('file');
    if (file.size>8*1024*1024) throw Error('Choose a CSV smaller than 8 MB.');
    const data={account:values.get('account'),csv:await file.text(),outflows_positive:values.has('outflows')};
    const signature=JSON.stringify(data), commit=confirmed===signature;
    const result=await client(commit?'/api/import':'/api/import/preview',data);
    if (result.errors.length) throw Error(result.errors.join('\n'));
    if (commit) {
      dialog.close();
      await refresh();
      notify(`Imported ${result.inserted} transactions · ${result.duplicates} duplicate rows skipped`);
      return;
    }
    form.querySelector('.import-preview').innerHTML=`<p><strong>${result.inserted} new</strong> · ${result.duplicates} duplicate rows</p>
      <div class="table-wrap"><table><tbody>${result.preview.map(r=>`<tr><td>${dateLabel(r.date)}</td><td>${esc(r.merchant)}</td><td>${cardMoney(r.amount,r.currency)}</td></tr>`).join('')}</tbody></table></div>`;
    if (result.inserted>0) {
      confirmed=signature;
      form.querySelector('[type=submit]').textContent='Import transactions';
    }
  });
  dialog.querySelector('form').addEventListener('change',e=>{
    confirmed=undefined;
    e.currentTarget.querySelector('[type=submit]').textContent='Preview import';
    e.currentTarget.querySelector('.import-preview').textContent='';
  });
}
function exportCsv() {
  const calendar=ledgerView==='calendar';
  const date=calendar?selectedCalendarDate():activityDay;
  const selected=filteredRows({calendar}).filter(t=>!calendar||t.date===date);
  if (!selected.length) { notify('No transactions to export'); return; }
  const csvCell = value => {
    let text=String(value??'');
    if (typeof value==='string' && /^[\s]*[=+\-@]/.test(text)) text="'"+text;
    return '"'+text.replaceAll('"','""')+'"';
  };
  const header=['Transaction ID','Date','Merchant','Amount','Currency','Account','Category','Activity','Status','Note'];
  const names=accounts();
  const rows=selected.map(t=>[t.id,t.date,t.merchant,t.amount/100,t.currency,names.get(t.account)?.name,t.category,t.kind,t.pending?'Pending':'Posted',t.note]);
  const blob=new Blob([[header,...rows].map(row=>row.map(csvCell).join(',')).join('\r\n')],{type:'text/csv;charset=utf-8'});
  const href=URL.createObjectURL(blob), link=document.createElement('a');
  link.href=href;
  link.download=date?`fluxline-transactions-${date}.csv`:filename;
  link.click();
  setTimeout(()=>URL.revokeObjectURL(href),5000);
}
async function syncBank(id = null) {
  if (!state.plaid || !state.items.length) {
    await refresh();
    notify(state.demo?'Sample ledger refreshed':state.plaid?'Connect a bank to start syncing':'Plaid is disabled. CSV imports are available.');
    return;
  }
  notify('Syncing bank transactions…');
  const result=await client('/api/plaid/sync',{id});
  await refresh();
  const issue=result.items.find(i=>i.error);
  notify(issue?issue.error:`Bank sync complete · ${result.items.reduce((n,i)=>n+(i.changes||0),0)} transaction updates`);
}
function loadPlaid() {
  if (window.Plaid) return Promise.resolve();
  return new Promise((resolve,reject)=>{
    const loader=document.createElement('script');
    loader.src='https://cdn.plaid.com/link/v2/stable/link-initialize.js';
    loader.onload=resolve;
    loader.onerror=()=>{loader.remove();reject(Error('Could not load Plaid Link.'));};
    document.head.append(loader);
  });
}
const plaidSession = 'fluxline-plaid-link';
async function connect(id = null, redirectUri = null) {
  if (!state.plaid) {
    openDialog('Connect with Plaid','','<p>Switch to the personal profile and set Plaid credentials in <code>.env</code>. See the project README for production and OAuth setup.</p>'+
      btn('upload','Import CSV instead','import','primary'));
    return;
  }
  const previous = redirectUri ? JSON.parse(sessionStorage.getItem(plaidSession)||'null') : null;
  if (redirectUri && !previous) throw Error('Restart the connection from Settings to resume Plaid Link.');
  if (previous) id=previous.id;
  const session = previous || await client('/api/plaid/link',{id});
  const {token} = session;
  if (session.hosted_url) { openHosted(token,session.hosted_url,id); return; }
  await loadPlaid();
  sessionStorage.setItem(plaidSession,JSON.stringify({token,id}));
  const clean = () => {
    sessionStorage.removeItem(plaidSession);
    if (redirectUri) history.replaceState(null,'',location.pathname+'#settings');
  };
  plaidWidget?.destroy();
  plaidWidget=window.Plaid.create({
    token,...(redirectUri?{receivedRedirectUri:redirectUri}:{}),
    onSuccess:async (publicToken,metadata)=>{
      clean();
      try {
        const result=id?{id}:await client('/api/plaid/exchange',{token:publicToken,institution:metadata.institution?.name||'Bank connection'});
        await refresh();
        await syncBank(result.id);
      } catch(e) { notify(e.message); }
    },
    onExit:error=>{ clean(); if (error) notify(error.display_message || error.error_message || 'Plaid Link closed'); }
  });
  plaidWidget.open();
}
function openHosted(token,url,id) {
  const checked = new URL(url);
  if (checked.protocol!=='https:' || !['plaid.com','secure.plaid.com','cdn.plaid.com'].includes(checked.hostname)) {
    throw Error('Plaid returned an unexpected link address.');
  }
  openDialog(id?'Reconnect your bank':'Connect your bank','Plaid opens in a separate tab.',`<p>Complete the connection there, then return here and select Finish connection.</p>
    <form><a class="button" href="${esc(checked.href)}" target="_blank" rel="noopener noreferrer">Open Plaid ${arrow}</a>${formEnd('Finish connection')}</form>`,
    async ()=>{
      const result=await client('/api/plaid/hosted',{token,id});
      if (result.status==='waiting') throw Error('Plaid has not recorded a finished session yet. Try again after completing the bank sign-in.');
      if (result.status==='closed') throw Error('The Plaid session closed without a bank connection. Start again from Settings.');
      dialog.close();
      await refresh();
      await syncBank(result.id);
    });
}
function resetFilters() {
  search=categoryFilter=kindFilter=accountFilter=period=activityDay=statusFilter='';
  ordering='newest';
  pageIndex=0;
}
function setLedgerFilter(key,value) {
  switch (key) {
    case 'period': period = value; activityDay=''; break;
    case 'activityDay': activityDay = value; break;
    case 'accountFilter': accountFilter = value; break;
    case 'categoryFilter': categoryFilter = value; break;
    case 'kindFilter': kindFilter = value; break;
    case 'statusFilter': statusFilter = value; break;
    case 'ordering': ordering = value || 'newest'; break;
  }
  pageIndex=0;
  updateLedger();
}
function setReportingMonth(value) {
  if (view()==='transactions') {
    period=value;
    calendarDate=activityDay='';
    pageIndex=0;
  } else month=value;
  render();
}
function stepReportingMonth(amount) {
  const target=shift(view()==='transactions'?period||month:month,amount);
  if (target>='1900-01'&&target<=nowMonth()) setReportingMonth(target);
}
function stepLedgerPage(amount) {
  pageIndex+=amount;
  updateLedger();
  const next=amount>0?'page-next':'page-prev';
  const control=root.querySelector(`[data-action="${next}"]:enabled`)||root.querySelector('.ledger-foot button:enabled');
  control?.focus({preventScroll:true});
}
function navigate(page) {
  if (view()===page) render();
  else location.hash=page;
}
const confirmAction = (title,copy,submit,label='Confirm') => openDialog(title,'',`<p>${copy}</p><form>${formEnd(label)}</form>`,submit);
const actions = {
  next:()=>stepReportingMonth(1),prev:()=>stepReportingMonth(-1),
  now:()=>setReportingMonth(nowMonth()),
  'calendar-day':node=>{
    calendarDate=node.dataset.value;
    activityDay='';
    updateLedger();
    root.querySelector('.calendar-day[aria-pressed=true]')?.focus({preventScroll:true});
  },
  'calendar-list':()=>{
    activityDay=selectedCalendarDate();
    period=activityDay.slice(0,7);
    ledgerView='list';
    pageIndex=0;
    render();
    root.querySelector('#ledger-results')?.scrollIntoView({block:'nearest'});
  },
  'ledger-view':node=>{
    ledgerView=node.dataset.value;
    if (ledgerView==='calendar') period ||= month;
    render();
  },
  'month-stats':monthlyStats,
  'flow-style':()=>{flowStyle=flowStyle==='line'?'bar':'line';updateFlow('[data-action=flow-style]');},
  'report-tab':node=>{reportTab=node.dataset.value;render();},
  'month-trends':()=>{
    reportTab='spend';
    reports={...reports,mode:'month',anchor:month+'-01',account:''};
    navigate('trends');
  },
  'report-mode':node=>{reports.mode=node.dataset.value;render();},
  'report-prev':()=>{reports.anchor=[stepPeriod(reports.mode,reports.anchor,-1),'1900-01-01'].sort().at(-1);render();},
  'report-next':()=>{reports.anchor=[stepPeriod(reports.mode,reports.anchor,1),asOf()].sort()[0];render();},
  'report-today':()=>{reports.anchor=asOf();reports.from=asOf().slice(0,4)+'-01-01';reports.to=asOf();render();},
  'budget-plan':budgetPlanEditor,
  'flow-detail':node=>{
    const ids=new Set(JSON.parse(node.dataset.value));
    const rows=state.transactions.filter(t=>ids.has(t.id)||ids.has(t.pair));
    openDialog('Matched account flows','Both sides of each matched movement',activityList(rows),null,'wide-dialog');
  },
  'wealth-snapshot':node=>{
    const [date,from]=(node.dataset.value||'').split('|');
    const scoped=entries=>entries.filter(a=>!node.dataset.account||a.id===node.dataset.account);
    const entries=scoped(date ? state.balance_history?.[date]||[] : currentBalances(state.accounts));
    const comparison=from?wealthChange(scoped(state.balance_history?.[from]||[]),entries,state.transactions,from,date,display):'';
    openDialog(from?'Net worth change':'Tracked net worth',date?dateLabel(date)+' · Recorded USD balances':'Latest reported USD balances',
      entries.length?comparison+balanceBreakdown(entries,display):empty('No balances available'),null,'wide-dialog');
  },
  'investment-import':node=>openDialog('Import investment history','USD · dated valuations and flows',`<form>
    <p>Required CSV columns are <code>date,value,flow</code>. Optional columns are <code>benchmark,dividends,interest,realized,unrealized</code>.</p>
    <p>Use YYYY-MM-DD and dollar amounts. Positive flow is a deposit. Include a valuation after every deposit or withdrawal. Rows replace the same dates for this account.</p>
    ${field('Investment CSV','<input name="file" type="file" accept=".csv,text/csv" required>')}${formEnd('Import history')}</form>`,async values=>{
      const file=values.get('file');
      if (!file?.size || file.size>5000000) throw Error('Choose a CSV under 5 MB.');
      await save('/api/investments/import',{account:node.dataset.id,csv:await file.text()},'Investment history saved');
    }),
  'investment-observation':node=>{
    const row=state.investments?.[node.dataset.account]?.find(p=>p.date===node.dataset.value);
    if (!row) return;
    openDialog('Portfolio observation',dateLabel(row.date),listDetails([
      ['Closing value',display(row.value)],['External flow',display(row.flow)],['Benchmark level',hidden?'••••':row.benchmark],
      ['Dividends',display(row.dividends)],['Interest',display(row.interest)],['Realized gains',display(row.realized)],['Unrealized gains',display(row.unrealized)]
    ]),null,'record-dialog');
  },
  'holdings-import':node=>openDialog('Import holdings','Latest USD positions',`<form>
    <p>Use CSV columns <code>symbol,asset_class,value</code>. Value is the position’s total market value in dollars.</p>
    ${field('Holdings date',input('date',asOf(),`type="date" required max="${asOf()}"`))}
    ${field('Holdings CSV','<input name="file" type="file" accept=".csv,text/csv" required>')}${formEnd('Import holdings')}</form>`,async values=>{
      const file=values.get('file');
      if (!file?.size || file.size>5000000) throw Error('Choose a CSV under 5 MB.');
      await save('/api/investments/holdings',{account:node.dataset.id,date:values.get('date'),csv:await file.text()},'Holdings saved');
    }),
  'payment-window':node=>{
    paymentDays=Number(node.dataset.value);
    render();
    root.querySelector('[data-action="payment-window"][aria-pressed="true"]')?.focus({preventScroll:true});
  },
  'card-due':node=>{
    const a=accounts().get(node.dataset.id);
    if (!a?.liability) return;
    const bill=a.liability, money=n=>Number.isFinite(n)?cardMoney(Math.round(n*100),a.currency):'—';
    openDialog(esc(a.name),'Bank-reported card details',listDetails([
      ['Payment due',dateLabel(bill.next_payment_due_date)],['Minimum payment',money(bill.minimum_payment_amount)],
      ['Last statement balance',money(bill.last_statement_balance)],['Current balance',cardMoney(a.balance,a.currency)]
    ])+`<div class="form-actions">${btn('ledger','Card transactions','account-ledger','',`data-id="${esc(a.id)}"`)}</div>`,null,'record-dialog');
  },
  'compare-spending':node=>{
    const category=node.dataset.value;
    const rows=reports.account ? state.transactions.filter(t=>t.account===reports.account) : state.transactions;
    const result=report(rows,reports.mode,reports.anchor,asOf(),[reports.from,reports.to]);
    const section=(label,start,end)=>{
      const entries=inRange(rows,start,end).filter(t=>!t.pending&&t.currency==='USD'&&
        t.category===category&&['expense','refund'].includes(t.kind));
      return `<section><div class="comparison-head"><div><h3>${label}</h3><small>${rangeName(start,end)}</small></div>
        <strong class="${amountTone(-summarize(entries).spend)}">${display(summarize(entries).spend)}</strong></div>
        ${entries.length?activityList(entries):empty('No posted activity')}</section>`;
    };
    const delta=(result.stats.categories[category]||0)-(result.prior.categories[category]||0);
    openDialog(esc(category),`<span class="${amountTone(-delta)}">${delta>0?'+':''}${display(delta)}</span> change in net spending`,
      `<div class="comparison-grid">${section('Selected period',result.start,result.through)}
      ${section('Prior period',result.priorStart,result.priorThrough)}</div>`,null,'wide-dialog');
  },
  'recurring-review':node=>{
    const item = recurringPayments(state.transactions,node.dataset.through).find(g=>g.key===node.dataset.value);
    if (!item) return;
    const evidence = item.cycles ? `${item.cadence} · ${item.cycles} billing cycles · ${display(item.amount)} average per cycle` : item.cadence;
    if (isPhone || !item.suggestSubscription) {
      openDialog(esc(item.label),evidence,activityList(item.rows),null,'wide-dialog');
      return;
    }
    editMerchantGroup(item.rows,'Review monthly charges',evidence, 'Subscriptions');
  },
  'budget-month':node=>{month=node.dataset.value;render();},
  'budget-copy':()=>{
    const form=dialog.querySelector('form'), previous={...state.budgets['*'],...state.budgets[shift(month,-1)]};
    form.elements.scope.value=month;
    for (const [key] of budgetFields) form.elements[key].value=asDollars(previous[key]);
  },
  'review-group':node=>reviewGroupEditor(node.dataset.value),
  range:node=>{range=Number(node.dataset.value);updateFlow('[data-action=range][aria-pressed=true]');},
  hide:()=>{hidden=!hidden;localStorage.setItem(storageKey,hidden?'1':'0');render();},
  theme:node=>fluxlineTheme.set(node.dataset.value),
  refresh:()=>refresh(true), sync:()=>syncBank(),
  'phone-sync':async ()=>{
    if (refreshingPhone) return;
    refreshingPhone=true;
    const opened=state;
    render();
    try {
      const next=await stashPhone();
      if (state!==opened) return;
      state=next;
      initDates();
      notify('Phone snapshot updated');
    } catch(error) {
      if (state!==opened) return;
      if (error.unreachable) state={...state,offline:true};
      notify(error.message);
    } finally {
      refreshingPhone=false;
      if (state) render();
    }
  },
  'phone-menu':()=>openDialog('More','',`<div class="phone-menu-actions">
    ${btn('wallet','Accounts','phone-navigate','', 'data-value="accounts"')}
    ${['investments','recurring'].map(key=>btn(pages[key][1],pages[key][0],'phone-navigate','',`data-value="${key}"`)).join('')}
    ${btn('repeat','Money movement','phone-navigate','', 'data-value="movement"')}
    ${btn('flag',`Review inbox${state.transactions.some(t=>t.review&&!t.pending)?` ${badge(state.transactions.filter(t=>t.review&&!t.pending).length,'warn')}`:''}`,'phone-navigate','', 'data-value="review"')}
    ${btn('settings','Settings','phone-navigate','', 'data-value="settings"')}</div>`,null,'wide-dialog'),
  'phone-navigate':node=>{dialog.close();navigate(node.dataset.value);},
  'phone-lock':()=>{if(dialog.open) dialog.close();state=undefined;startPhone();},
  'ledger-filter-toggle':node=>{
    showLedgerFilters=!showLedgerFilters;
    node.setAttribute('aria-expanded',String(showLedgerFilters));
    node.closest('.filterbar').classList.toggle('filters-open',showLedgerFilters);
  },
  'phone-clear':()=>confirmAction('Forget this snapshot?','This removes the encrypted copy and pairing key from this device.',async ()=>{
    await clearPhone(); dialog.close(); state=undefined; startPhone();
  },'Forget snapshot'),
  budgets:()=>navigate('budgets'),
  detail:node=>detail(node.dataset.id),close:()=>dialog.close(),
  'ledger-kind':node=>{kindFilter=kindFilter===node.dataset.value?'':node.dataset.value;pageIndex=0;render();},
  'remove-filter':node=>{
    const control=root.querySelector(`[data-change="${node.dataset.value}"]`);
    if (control) control.value=node.dataset.value==='ordering'?'newest':'';
    setLedgerFilter(node.dataset.value,'');
    (root.querySelector('.filter-chips button') || root.querySelector('.ledger-filter-toggle'))?.focus();
  },
  reset:()=>{
    const calendarMonth=ledgerView==='calendar'?period:'';
    resetFilters();
    period=calendarMonth;
    render();
  },
  'page-prev':()=>stepLedgerPage(-1),'page-next':()=>stepLedgerPage(1),
  budget:node=>budgetEditor(node.dataset.value),
  'budget-remove':()=>{const v=new FormData(dialog.querySelector('form'));return save('/api/budget',{month:v.get('scope'),category:v.get('category'),amount:null},'Budget removed');},
  'account-ledger':node=>{
    if (dialog.open) dialog.close();
    resetFilters();
    ledgerView='list';
    accountFilter=node.dataset.id;
    navigate('transactions');
  },
  'month-ledger':()=>{
    resetFilters();
    ledgerView='list';
    period=month;
    navigate('transactions');
  },
  account:node=>accountEditor(node.dataset.id),
  connect:node=>connect(node.dataset.id || null),import:importDialog,export:exportCsv,
  'check-iphone-link':()=>checkCompanion(),
  'start-iphone-link':()=>checkCompanion(true),
  'copy-phone-link':async ()=>{await navigator.clipboard.writeText(companionLink.url);notify('iPhone link copied');},
  pair:async ()=>{
    if (state.phoneEnabled) {
      confirmAction('Replace pairing key?','Devices using the current key will need to pair again to refresh.',showPairingKey,'Replace key');
      return;
    }
    await showPairingKey();
  },
  'copy-key':async ()=>{ await navigator.clipboard.writeText(dialog.querySelector('.pair-key').textContent); notify('Pairing key copied'); },
  'native-pair':()=>{
    const issue=async()=>{
      const {key}=await client('/api/native/pair',{});
      await refresh();
      openDialog('Pair the native app','This key grants write access. It is shown only once.',
        `<p>Enter this private link and sync key in Fluxline on your iPhone.</p>
        <p class="phone-url">${esc(companionLink?.url)}</p><div class="pair-key">${esc(key)}</div>
        <div class="form-actions">${btn('','Copy sync key','copy-key','primary')}</div>`);
    };
    if (state.nativeEnabled) return confirmAction('Replace native sync key?', 'The previous key will stop working. Bank access configured separately on the iPhone is unaffected.', issue,'Replace key');
    return issue();
  },
  'native-revoke':()=>confirmAction('Revoke native sync?', 'This stops Mac sync. Local copies and independently supplied bank credentials stay on the phone.',async()=>save('/api/native/revoke',{},'Native sync revoked'),'Revoke sync'),
  unpair:()=>confirmAction('Revoke phone access?','The phone will be unable to refresh. To erase an existing offline copy, use Forget snapshot on the device.',()=>save('/api/unpair',{},'Phone access revoked'),'Revoke access'),
  disconnect:node=>confirmAction('Disconnect this bank?','Fluxline will stop syncing. Existing balances and transactions will stay in the ledger.',
    ()=>save('/api/plaid/disconnect',{id:node.dataset.id},'Bank disconnected'),'Disconnect bank'),
  'rule-remove':node=>save('/api/rules/remove',{key:node.dataset.value},'Merchant rule removed')
};
async function showPairingKey() {
    const {key}=await client('/api/pair',{});
    await refresh();
    const link = companionLink?.url;
    openDialog('Pair your iPhone','',`<p>Open Fluxline from the Home Screen after adding it in Safari. Enter this key and create your snapshot passphrase.</p>
      ${link ? `<p><a href="${esc(link)}" target="_blank" rel="noopener">${esc(link)}</a></p>` : ''}
      <div class="pair-key">${esc(key)}</div><div class="form-actions">${btn('','Copy key','copy-key','primary')}</div>`);
}
document.addEventListener('click',event=>{
  const node=event.target.closest('[data-action],[data-drill],[data-plot]');
  if (!node) return;
  if (node.dataset.plot) {
    const m=node.dataset.plot,c=node.dataset.category;
    openDrill({dataset:{...node.dataset,drill:node.dataset.plotKind || (c?'category':'period'),value:c,month:m}});
    if (!node.dataset.start && !c) dialog.classList.add('wide-dialog');
  } else if (node.dataset.drill) openDrill(node);
  else Promise.resolve().then(()=>actions[node.dataset.action]?.(node)).catch(error=>notify(error.message));
});
document.addEventListener('keydown',event=>{
  if (event.key==='Enter'||event.key===' ') {
    const node=event.target.closest('svg [role=button]');
    if (node) { event.preventDefault(); node.dispatchEvent(new MouseEvent('click',{bubbles:true})); }
  }
});
document.addEventListener('input',e=>{
  if (e.target.dataset.change==='search') { search=e.target.value;pageIndex=0;updateLedger(); }
});
document.addEventListener('change',e=>{
  const value=e.target.value;
  switch(e.target.dataset.change) {
    case 'month':
      if (value && e.target.validity.valid && /^\d{4}-\d{2}$/.test(value)) setReportingMonth(value);
      else e.target.value=view()==='transactions'?period||month:month;
      break;
    case 'budget-category': budgetCategory=value;render();break;
    case 'budget-months': budgetMonths=Number(value);render();break;
    case 'wealth-account': wealthAccount=value;render();break;
    case 'wealth-mode': wealthMode=value;render();break;
    case 'history-metric': historyMetric=value;render();break;
    case 'investment-account': investmentFilters.account=value;investmentFilters.from=investmentFilters.to='';render();break;
    case 'investment-metric': investmentFilters.metric=value;render();break;
    case 'investment-from': case 'investment-to':
      if (e.target.validity.valid) investmentFilters[e.target.dataset.change.slice(11)]=value;
      render();break;
    case 'review-filter': reviewFilter=value;render();break;
    case 'compare': reports.category=value;render();break;
    case 'report-account': reports.account=value;render();break;
    case 'report-anchor':
      if (value && e.target.validity.valid) reports.anchor=value.length===7?value+'-01':value;
      render();break;
    case 'report-from': if(value&&value<=reports.to&&e.target.validity.valid) reports.from=value;render();break;
    case 'report-to': if(value&&value>=reports.from&&value<=asOf()&&e.target.validity.valid) reports.to=value;render();break;
    case 'period':
      if (!e.target.validity.valid) { e.target.value=period; break; }
      setLedgerFilter('period',value);break;
    case 'accountFilter': case 'categoryFilter': case 'kindFilter': case 'statusFilter': case 'ordering':
      setLedgerFilter(e.target.dataset.change,value);break;
  }
});
function openCurrentPage() {
  const route = location.hash.slice(1);
  if (!isPhone && route === 'iphone') history.replaceState(null,'','#settings/iphone');
  if (!isPhone && view()==='settings' && state) checkCompanion();
  if (!isPhone && location.hash==='#settings/iphone') document.querySelector('#iphone-companion')?.scrollIntoView();
  else window.scrollTo(0,0);
}
window.addEventListener('hashchange',()=>{
  if(dialog.open) dialog.close();
  render();
  openCurrentPage();
});
function startPhone() {
  mountPhoneGate(root,next=>{
    state=next;
    initDates();
    render();
  }).catch(error=>{
    root.innerHTML=`<div class="phone-gate"><section class="panel block"><h1>Snapshot unavailable</h1><p>${esc(error.message)}</p></section></div>`;
  });
}
if (isPhone) startPhone();
else {
  await refresh();
  openCurrentPage();
  let checkingRevision = false;
  const idle = () => state && !document.hidden && !dialog.open && !document.activeElement?.matches('input,select,textarea');
  async function checkRevision() {
    if (checkingRevision || !idle()) return;
    checkingRevision = true;
    try {
      const revision = await client('/api/revision');
      if (idle() && state.updated !== revision.updated) {
        const next = await client('/api/state');
        if (idle() && next.updated === revision.updated) {
          state = next;
          initDates();
          render();
        }
      }
    } catch { /* Keep the existing ledger visible while the service restarts. */ }
    finally { checkingRevision = false; }
  }
  document.addEventListener('visibilitychange', checkRevision);
  window.addEventListener('focus', checkRevision);
  setInterval(checkRevision, 12000);
  if (new URLSearchParams(location.search).has('oauth_state_id')) {
    connect(null,location.href).catch(e=>notify(e.message));
  }
}
