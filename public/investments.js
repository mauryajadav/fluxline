import { dayCount, rangeName, shortDate } from './analytics.js';
import { amountTone, chart, dot, empty, esc, option, panel } from './ui.js';

export function investmentMetrics(points) {
  const first=points[0], last=points.at(-1);
  if (!first) return null;
  let growth=1, peak=1, drawdown=0, contributions=0, valid=true;
  const series=points.map((p,i)=>{
    if (i) {
      contributions+=p.flow;
      const previous=points[i-1].value, beforeFlow=p.value-p.flow;
      valid &&= previous>0&&beforeFlow>=0;
      if (valid) growth*=beforeFlow/previous;
    }
    if (valid) { peak=Math.max(peak,growth); drawdown=growth/peak-1; }
    return {...p,contributions,gain:p.value-first.value-contributions,return:valid?growth-1:null,drawdown:valid?drawdown:null,
      benchmarkReturn:first.benchmark&&p.benchmark?p.benchmark/first.benchmark-1:null};
  });
  const cashflows=points.map((p,i)=>({
    time:(dayCount(first.date,p.date)-1)/365,
    cash:(i===0?-p.value:-p.flow)+(i===points.length-1?p.value:0)
  })).filter(p=>p.cash!==0);
  const changes=cashflows.slice(1).filter((p,i)=>Math.sign(p.cash)!==Math.sign(cashflows[i].cash)).length;
  let xirr=null;
  if (changes===1&&cashflows[0].cash<0&&cashflows.at(-1).cash>0&&first.date!==last.date) {
    const npv=rate=>cashflows.reduce((n,p)=>n+p.cash*Math.exp(-p.time*rate),0);
    let lo=-20, hi=20;
    if (npv(lo)>0&&npv(hi)<0) {
      for (let i=0;i<90;i++) {
        const mid=(lo+hi)/2;
        if (npv(mid)>0) lo=mid; else hi=mid;
      }
      xirr=Math.expm1((lo+hi)/2);
    }
  }
  return {twr:points.length>1?series.at(-1).return:null,xirr,series,contributions,
    dividends:points.reduce((sum,p)=>sum+p.dividends,0),interest:points.reduce((sum,p)=>sum+p.interest,0),
    realized:points.some(p=>p.realized!=null)?points.reduce((sum,p)=>sum+(p.realized||0),0):null,unrealized:last.unrealized};
}

export function investmentPanel(state, filters, today, money, hidden, phone) {
  const accounts=state.accounts.filter(a=>a.type==='investment'&&a.currency==='USD');
  const account=accounts.find(a=>a.id===filters.account)||accounts.find(a=>state.investments?.[a.id]?.length)||accounts[0];
  const data=(state.investments?.[account?.id]||[]).filter(p=>p.date<=today);
  const rows=data.filter(p=>(!filters.from||p.date>=filters.from)&&(!filters.to||p.date<=filters.to));
  const result=investmentMetrics(rows);
  const mode=filters.metric;
  const percent=value=>value===null?'—':hidden?'••••':(value*100).toFixed(2)+'%';
  const measure=mode==='returns'||mode==='drawdown';
  const format=measure?n=>percent(n/10000):money;
  const limit=Math.max(1,Math.ceil(rows.length/24));
  const visible=result?.series.filter((p,i)=>i%limit===0||i===rows.length-1)||[];
  const values=p=>({
    value:[p.value,rows[0].value+p.contributions], contribution:[p.contributions,p.gain], returns:[p.return,p.benchmarkReturn],drawdown:[p.drawdown],
    income:[p.dividends,p.interest]
  })[mode].map(n=>n===null?null:measure?Math.round(n*10000):n);
  const names={value:['Portfolio value','Opening value + net contributions'],contribution:['Net contributions','Investment gain'],returns:['Portfolio TWR','Benchmark'],drawdown:['Drawdown'],income:['Dividends','Interest']}[mode];
  const tones=['wealth','positive'].slice(0,names.length);
  const points=visible.map(p=>({key:p.date,label:shortDate(p.date),plot:{title:names.join(' and '),values:values(p),
    label:shortDate(p.date)+' · '+values(p).map((n,i)=>names[i]+' '+(n===null?'—':format(n))).join(' · '),
    action:'investment-observation',value:p.date,account:account.id}}));
  const selector=(label,key,opts,value)=>`<select aria-label="${label}" data-change="${key}">${opts.map(([k,v])=>option(k,v,value)).join('')}</select>`;
  return panel('Portfolio analytics',account?esc(account.name)+' · Imported USD valuations':'Add a USD investment account in Accounts','',
    `<div class="panel-body"><div class="report-controls investment-controls">
    ${accounts.length?selector('Investment account','investment-account',accounts.map(a=>[a.id,a.name]),account.id):''}
    ${!phone&&accounts.length?`<button class="button" data-action="investment-import" data-id="${esc(account.id)}">Import history CSV</button>`:''}</div>
    ${data.length?`<div class="report-controls investment-controls">
    <label>From <input type="date" aria-label="Investment from" data-change="investment-from" value="${filters.from}" max="${filters.to||today}"></label>
    <label>Through <input type="date" aria-label="Investment through" data-change="investment-to" value="${filters.to}" min="${filters.from}" max="${today}"></label>
    ${selector('Investment metric','investment-metric',[['value','Portfolio value'],['contribution','Contributions & gains'],['returns','Returns vs. benchmark'],['drawdown','Drawdown'],['income','Dividend & interest']],mode)}</div>`:''}
    ${result?`<div class="wealth-totals"><span>Cumulative TWR<strong>${percent(result.twr)}</strong></span><span>Annualized XIRR<strong>${percent(result.xirr)}</strong></span>
    <span>Dividend income<strong>${money(result.dividends)}</strong></span><span>Interest income<strong>${money(result.interest)}</strong></span>
    <span>Realized gains<strong>${money(result.realized)}</strong></span><span>Latest unrealized gains<strong>${money(result.unrealized)}</strong></span></div>
    <div class="legend investment-legend">${names.map((name,i)=>`<span>${dot('',i?'var(--green-chart)':'var(--primary)')}${esc(name)}</span>`).join('')}</div>
    ${chart(points,points.at(-1).key,format,{lines:tones,hidden})}
    <small class="muted">${rangeName(rows[0].date,rows.at(-1).date)} · ${rows.length} observations</small>`:
    empty(data.length?'No valuations in this date range':'No imported portfolio history',accounts.length?'Import dated valuations and external cash flows from your Mac.':'Create an investment account to get started.')}
    <details class="calculation"><summary>Return methodology</summary><p>Enter closing USD values after any external flow and include a valuation on every flow date. Positive flow is a contribution. TWR chains subperiod returns assuming end-of-day flows. XIRR uses actual days over 365 and is shown only for a single cash-flow sign change. Benchmark uses your imported index levels. Dividend, interest, and realized gains are period amounts. Unrealized gains use the final observation.</p></details></div>`) +
    (account?holdingsPanel(state.holdings?.[account.id],account,money,hidden,phone):'');
}

function holdingsPanel(snapshot,account,money,hidden,phone) {
  const [date,rows]=snapshot||['',[]];
  const total=rows.reduce((sum,row)=>sum+row.value,0);
  const group=(key)=>[...rows.reduce((out,r)=>out.set(r[key],(out.get(r[key])||0)+r.value),new Map())]
    .sort((a,b)=>b[1]-a[1]);
  const list=(heading,items)=>`<section><h3>${heading}</h3><ul class="wealth-breakdown">${items.map(([name,value])=>
    `<li><span>${esc(name)}</span><strong>${money(value)}${hidden||!total?'':' · '+(value/total*100).toFixed(1)+'%'}</strong></li>`).join('')}</ul></section>`;
  return panel('Holdings and allocation',date?rangeName(date,date)+' · '+money(total):'Latest imported holdings',
    phone?'':`<button class="button" data-action="holdings-import" data-id="${esc(account.id)}">Import holdings CSV</button>`,
    rows.length?`<div class="panel-body planning-grid">${list('Asset classes',group('asset_class'))}
    ${list('Holdings concentration',group('symbol').slice(0,15))}</div>`:empty('No holdings snapshot for this account'),'wealth-panel');
}
