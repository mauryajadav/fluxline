import { addDays, endOfMonth, inRange, monthlyResults, rangeName, recurringPayments } from './analytics.js';
import { spending, summarize, shift } from './model.js';
import { amountTone, empty, esc, panel } from './ui.js';

export function ledgerAnswer(query,state,today) {
  const text=query.toLowerCase().trim();
  const month=today.slice(0,7);
  const lastMonth=shift(month,-1);
  const start=text.includes('last year')?String(Number(today.slice(0,4))-1)+'-01-01':
    text.includes('this year')?today.slice(0,4)+'-01-01':text.includes('last month')?lastMonth+'-01':month+'-01';
  const end=text.includes('last year')?start.slice(0,4)+'-12-31':text.includes('last month')?endOfMonth(lastMonth):today;
  if (/subscription.*(price|increase)|price.*subscription/.test(text)) {
    return {type:'recurring',items:recurringPayments(state.transactions,today).filter(p=>p.isSubscription&&p.next&&p.priceChange>0),today};
  }
  if (/why.*(spend|expenses)|(?:spend|expenses).*compar|compar.*(?:spend|expenses)/.test(text)) {
    const compareStart=text.includes('year')?String(Number(start.slice(0,4))-1)+start.slice(4):shift(start.slice(0,7),-1)+'-01';
    const compareEnd=text.includes('year')?
      [String(Number(end.slice(0,4))-1)+end.slice(4),endOfMonth(String(Number(end.slice(0,4))-1)+end.slice(4,7))].sort()[0]:
      [compareStart.slice(0,7)+end.slice(7),endOfMonth(compareStart.slice(0,7))].sort()[0];
    const prior=inRange(state.transactions,compareStart,compareEnd).filter(t=>!t.pending&&t.currency==='USD');
    if (!prior.length) return {type:'missing',range:[compareStart,compareEnd]};
    const previous=summarize(prior), current=summarize(inRange(state.transactions,start,end));
    const changes=spending.map(k=>[k,(current.categories[k]||0)-(previous.categories[k]||0)]).filter(([,n])=>n).sort((a,b)=>Math.abs(b[1])-Math.abs(a[1]));
    return {type:'comparison',range:[start,end],prior:[compareStart,compareEnd],value:current.spend-previous.spend,changes};
  }
  if (/forecast|project|reach|invest every|invest per/.test(text)) return {type:'goals'};
  const category=spending.find(k=>new RegExp('(?:^|\\W)'+k.toLowerCase().replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'(?:\\W|$)').test(text)) ||
    (/restaurant|eating out/.test(text)?'Dining':'');
  const kind=category?'category':/savings|cash flow/.test(text)?'cash':/earn|income/.test(text)?'income':/spend|expense|spent/.test(text)?'spend':'';
  if (!kind) return {type:'unsupported'};
  const rows=inRange(state.transactions,start,end).filter(t=>!t.pending&&t.currency==='USD');
  if (!rows.length) return {type:'missing',range:[start,end]};
  const s=summarize(rows);
  return {type:'total',kind,category,range:[start,end],value:category?(s.categories[category]||0):s[{cash:'net',income:'income',spend:'spend'}[kind]]};
}

export function insightPanel(state,today,query,money,drill) {
  const year=today.slice(0,4), month=today.slice(0,7);
  const complete=monthlyResults(state.transactions,today,7).filter(m=>m.complete&&m.month<month);
  const recent=complete.slice(-3), previous=complete.slice(-6,-3);
  const avg=rows=>Math.round(rows.reduce((sum,m)=>sum+m.net,0)/rows.length);
  const now=summarize(inRange(state.transactions,month+'-01',today));
  const days=Number(today.slice(-2));
  const baseline=recent.map(m=>summarize(inRange(state.transactions,m.start,addDays(m.start,Math.min(days,Number(m.end.slice(-2)))-1))));
  const unusual=baseline.length===3?spending.map(k=>{
    const usual=Math.round(baseline.reduce((sum,s)=>sum+(s.categories[k]||0),0)/3);
    return [k,(now.categories[k]||0)-usual,usual];
  }).filter(([,delta,usual])=>usual>0&&delta>=2500&&delta/usual>=.25).sort((a,b)=>b[1]-a[1]).slice(0,3):[];
  const concentration=Object.entries(now.incomeCategories).sort((a,b)=>b[1]-a[1])[0];
  return `<div class="report-stack">${panel('Ask your ledger','Runs on this device using your saved data','',
    `<div class="panel-body"><form id="ledger-question"><label class="field">Question<input name="query" value="${esc(query)}" autocomplete="off" maxlength="180" required></label>
    <button class="button primary" type="submit">Ask</button></form>
    <div class="question-examples">${['How much did I spend on restaurants this year?','Why did my expenses increase last month?','Which subscriptions increased in price?'].map(q=>
      `<button class="button" data-action="example-question" data-value="${esc(q)}">${esc(q)}</button>`).join('')}</div>
    ${query?renderAnswer(ledgerAnswer(query,state,today),money,drill):''}</div>`)}
    ${panel('Ledger signals','Based on posted USD activity','',`<div class="panel-body stats-details">
    ${recent.length===3&&previous.length===3?`<div><span>Average monthly cash flow change · last three complete months</span>
      <strong class="${amountTone(avg(recent)-avg(previous))}">${money(avg(recent)-avg(previous))}</strong></div>`:''}
    ${concentration&&now.income>0?`<div><span>Largest income category this month</span>
      <button class="text-button" ${drill('income-category',[month+'-01',today],concentration[0])}>${esc(concentration[0])} · ${money(concentration[1])} of ${money(now.income)}</button></div>`:''}
    ${unusual.map(([key,delta,usual])=>`<div><span>${esc(key)} above same-day pace · baseline ${money(usual)}</span>
      <button class="text-button negative" ${drill('category',[month+'-01',today],key)}>+${money(delta)}</button></div>`).join('')}
    ${!concentration&&!unusual.length&&previous.length!==3?'<div><span>More posted history is needed for comparisons.</span></div>':''}
    <div><span>Year-to-date net cash flow</span><button class="text-button" ${drill('cash',[year+'-01-01',today])}>${money(summarize(inRange(state.transactions,year+'-01-01',today)).net)}</button></div>
    </div>`)}</div>`;
}

function renderAnswer(result,money,drill) {
  const link=(label,hash)=>`<a class="button" href="#${hash}">${label}</a>`;
  if (result.type==='recurring') return `<div class="query-answer"><strong>Latest subscription charge increases</strong>
    ${result.items.length?`<ul class="wealth-breakdown">${result.items.map(item=>`<li><span>${esc(item.label)}</span>
      <button class="text-button negative" data-action="recurring-review" data-through="${result.today}" data-value="${esc(item.key)}">+${money(item.priceChange)}</button></li>`).join('')}</ul>`:
    '<p>No increase detected in comparable recent subscription charges.</p>'}</div>`;
  if (result.type==='goals') return `<div class="query-answer">Explore your assumptions in ${link('Goals and projections','goals')}</div>`;
  if (result.type==='missing') return empty('No posted USD history for '+rangeName(...result.range));
  if (result.type==='unsupported') return empty('Try a question about spending, income, cash flow, or subscriptions');
  if (result.type==='total') {
    const label=result.category||({income:'Income',cash:'Net cash flow',spend:'Net spending'})[result.kind];
    return `<div class="query-answer"><strong>${esc(label)} · ${rangeName(...result.range)}</strong>
      <button class="text-button" ${drill(result.kind,result.range,result.category)}>${money(result.value)}</button></div>`;
  }
  return `<div class="query-answer"><strong>Net spending change ${money(result.value)}</strong>
    <p>${rangeName(...result.range)} vs. ${rangeName(...result.prior)}</p>
    <ul class="wealth-breakdown">${result.changes.slice(0,5).map(([category,delta])=>`<li><span>${esc(category)}</span>
      <button class="text-button ${amountTone(-delta)}" ${drill('category',result.range,category)}>${delta>0?'+':''}${money(delta)}</button></li>`).join('')}</ul></div>`;
}
