import { balanceTotals, currentBalances, monthlyResults, rangeName, shortDate } from './analytics.js';
import { monthName, summarize } from './model.js';
import { amountTone, chart, dot, empty, esc, option, panel } from './ui.js';

export function wealthPanel(state,today,account,money,mode='balance',hidden=false) {
  const history=Object.entries(state.balance_history||{}).filter(([date])=>date<=today).sort(([a],[b])=>a.localeCompare(b));
  const byMonth=new Map(history.map(point=>[point[0].slice(0,7),point]));
  const latest=history.at(-1)?.[0].slice(0,7);
  const cohort=entries=>JSON.stringify(entries.map(a=>[a.id,a.kind]).sort((a,b)=>a[0].localeCompare(b[0])));
  let previous;
  const format=mode==='credit'?(value=>hidden?'••••':(value/100).toFixed(1)+'%'):money;
  const points=latest ? monthlyResults([],latest+'-01').map(({month})=>{
    const snapshot=byMonth.get(month);
    const entries=snapshot?.[1].filter(a=>!account||a.id===account)||[];
    const t=balanceTotals(entries);
    const signature=entries.length?cohort(entries):null;
    const growth=signature&&signature===previous?.signature?t.net-previous.net:null;
    const cards=entries.filter(a=>a.kind==='credit'&&a.limit>0);
    const utilization=cards.length?Math.round(10000*cards.reduce((n,a)=>n+Math.max(0,a.cents),0)/cards.reduce((n,a)=>n+a.limit,0)):null;
    const values=mode==='growth'?[growth]:mode==='credit'?[utilization]:entries.length?[t.assets,t.net,t.liabilities]:[null,null,null];
    const label=mode==='credit'?`${monthName(month)} · Credit utilization ${utilization===null?'—':format(utilization)}`:
      mode==='growth'&&growth!==null?`${monthName(month)} · Net worth change ${money(growth)}`:
      snapshot && entries.length ? `${rangeName(snapshot[0],snapshot[0])} · Net worth ${money(t.net)} · Assets ${money(t.assets)} · Liabilities ${money(t.liabilities)}` :
      `${monthName(month)} · No balance snapshot`;
    const changed=Boolean(previous&&signature&&previous.signature!==signature);
    const changeFrom=growth!==null?previous.date:null;
    previous=signature?{signature,net:t.net,date:snapshot[0]}:null;
    return {month,label:monthName(month,true),plot:{title:mode==='growth'?'Monthly change in net worth':mode==='credit'?'Credit utilization':'Recorded balances',
      values,label,breakBefore:changed, tones:[growth<0?'negative':'positive'],
      action:snapshot&&values.some(Number.isFinite)?'wealth-snapshot':null,
      value:mode==='growth'&&changeFrom?snapshot[0]+'|'+changeFrom:snapshot?.[0],account}};
  }) : [];
  const picker=`<select aria-label="Balance history account" data-change="wealth-account">${option('','All accounts',account)}
    ${state.accounts.map(a=>option(a.id,a.name,account)).join('')}</select>`;
  const modePicker=`<select data-change="wealth-mode" aria-label="Wealth metric">${option('balance','Assets, debt & net worth',mode)}${option('growth','Monthly net worth change',mode)}${option('credit','Credit utilization',mode)}</select>`;
  const recorded=points.filter(p=>p.plot.action).length;
  return panel('Net worth trend','Recorded USD balances · latest snapshot per month',`<div class="report-controls">${picker}${modePicker}</div>`,
    `<div class="panel-body">${recorded?`${mode==='balance'?`<div class="legend"><span>${dot('','var(--primary)')} Assets</span>
    <span>${dot('','var(--green-chart)')} Net worth</span><span>${dot('','var(--red-chart)')} Liabilities</span></div>`:''}
    ${chart(points,latest,format,{lines:mode==='balance'?['wealth','positive','negative']:mode==='credit'?['wealth']:[],hidden})}` : empty(mode==='growth'?'Waiting for two comparable monthly snapshots':mode==='credit'?'No recorded credit limits':'No recorded balance history')}
    <p class="chart-note">${recorded<2?'History builds as balances are recorded. ':''}Gaps show missing snapshots or a change in included accounts.</p></div>`,'chart-panel wealth-panel');
}

export function wealthChange(previous, current, rows, from, through,money) {
  const change=balanceTotals(current).net-balanceTotals(previous).net;
  const ids=new Set(current.map(a=>a.id));
  const activity=rows.filter(t=>t.date>from&&t.date<=through&&ids.has(t.account)&&!t.pending&&t.currency==='USD');
  const totals=summarize(activity);
  const interest=totals.incomeCategories.Interest||0;
  const dividends=totals.incomeCategories.Dividends||0;
  const residual=change-totals.net;
  const parts=[['Net cash flow excluding interest and dividends',totals.net-interest-dividends],
    ['Interest',interest],['Dividends',dividends],['Other balance changes',residual]];
  return `<div class="wealth-totals"><span>Starting net worth<strong>${money(balanceTotals(previous).net)}</strong></span>
    <span>Ending net worth<strong>${money(balanceTotals(current).net)}</strong></span>
    <span>Recorded change<strong class="${amountTone(change)}">${money(change)}</strong></span></div>
    <ul class="wealth-breakdown">${parts.map(([name,amount])=>`<li><span>${name}</span><strong class="${amountTone(amount)}">${money(amount)}</strong></li>`).join('')}</ul>
    <p class="drill-formula">Includes posted activity dated after ${shortDate(from)} through ${shortDate(through)}. Other balance changes can include valuation changes, missing activity, and timing differences.</p>`;
}

export function wealthAllocation(accounts,money,hidden) {
  const entries=currentBalances(accounts);
  const assets=entries.filter(a=>a.cents>0&&!['credit','loan'].includes(a.kind));
  const total=assets.reduce((sum,a)=>sum+a.cents,0);
  const liquid=assets.filter(a=>['checking','savings'].includes(a.kind)).reduce((sum,a)=>sum+a.cents,0);
  return panel('Asset allocation','Positive checking, savings and other tracked asset balances','',
    total?`<div class="panel-body wealth-allocation">
      <div class="wealth-totals"><span>Checking & savings<strong>${money(liquid)}</strong></span><span>Other tracked assets<strong>${money(total-liquid)}</strong></span></div>
      ${hidden?'':`<div class="allocation-bar" aria-label="Share held in checking and savings"><i style="width:${liquid/total*100}%"></i></div>`}
      <ul class="wealth-breakdown">${assets.sort((a,b)=>b.cents-a.cents).map(a=>`<li><button class="text-button" data-action="account-ledger" data-id="${esc(a.id)}">${esc(a.name)}</button>
      <strong>${money(a.cents)}${hidden?'':' · '+(a.cents/total*100).toFixed(1)+'%'}</strong></li>`).join('')}</ul></div>`:empty('No positive asset balances'));
}

export function balanceBreakdown(entries,money) {
  const t=balanceTotals(entries);
  return `<div class="wealth-totals"><span>Assets <strong class="positive">${money(t.assets)}</strong></span>
    <span>Liabilities <strong class="negative">${money(t.liabilities)}</strong></span>
    <span>Net worth <strong class="${amountTone(t.net)}">${money(t.net)}</strong></span></div>
    <ul class="wealth-breakdown">${entries.map(a=>{
      const value=['credit','loan'].includes(a.kind)?-a.cents:a.cents;
      return `<li><span>${esc(a.name)}${a.observed_at?`<small>Balance dated ${esc(shortDate(a.observed_at.slice(0,10)))}</small>`:''}</span>
        <strong class="${amountTone(value)}">${money(value)}${a.kind==='credit'&&a.limit>0?`<small>Limit ${money(a.limit)}</small>`:''}</strong></li>`;
    }).join('')}</ul>`;
}
