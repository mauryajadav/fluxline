import test from 'node:test';
import assert from 'node:assert/strict';
import { usd } from '../public/model.js';
import { report } from '../public/analytics.js';
import { chart } from '../public/ui.js';
import { cashSeries, trendsView, incomeFlow } from '../public/reports.js';

const today='2026-11-13';
const transaction=(kind,amount,category='Dining',extra={})=>({
  date:today,account:'primary',currency:'USD',merchant:'Test',kind,amount,category,...extra
});
const state={
  accounts:[{id:'primary',name:'Primary'}],budgets:{},transactions:[
    transaction('income',50000,'Paycheck'),transaction('expense',-1050),
    transaction('refund',250),transaction('reward',50,'Rewards'),
    transaction('expense',-500,'Dining',{pending:true}),
    transaction('expense',-900,'Dining',{currency:'EUR'}),
    transaction('expense',-1100,'Dining',{date:'2026-10-13'}),
    transaction('expense',-2100,'Dining',{date:'2026-10-14'})
  ]
};

test('cash flow uses posted USD activity and compares matching elapsed days',()=>{
  const r=report(state.transactions,'month',today,today);
  assert.equal(r.stats.net,49250);
  assert.equal(r.prior.spend,1100);
  assert.equal(r.median,1050);
  const series=cashSeries(r.series,usd);
  assert.deepEqual(series.at(-1).plot.values,[50000,800]);
  assert.deepEqual(series.at(-3).plot.values,[null,null]);
  const html=chart(series,r.start,usd,{lines:['inflow','outflow']});
  assert.match(html,/data-start="2026-11-01" data-end="2026-11-13"/);
  assert.match(html,/data-plot-kind="income-spending"/);
  assert.doesNotMatch(html,/NaN|undefined|Infinity/);
});

test('negative values and gaps do not create connecting segments or negative bar heights',()=>{
  const series=[-30,null,50,0].map((value,i)=>({key:String(i),label:String(i),
    plot:{values:[value],tones:['wealth'],label:'Test'}}));
  const line=chart(series,'3',usd,{lines:['wealth']});
  const path=line.match(/class="chart-line wealth" d="([^"]+)"/)[1];
  assert.equal(path.match(/M/g).length,2);
  assert.doesNotMatch(chart(series,'3',usd),/height="-|NaN|Infinity/);
  assert.match(chart([],'',usd),/No data/);
});

test('privacy mode removes values, tooltips and chart geometry',()=>{
  const series=cashSeries(report(state.transactions,'month',today,today).series,usd);
  assert.doesNotMatch(chart(series,today,usd,{hidden:true}),/\$|data-tooltip|chart-line|chart-bar|plot-frame|plot-target/);
});

test('each Trends tab keeps the account filter and renders only its own detail',()=>{
  const sections={flow:'Income and savings history',spend:'Purchase statistics',income:'Income distribution',ledger:'Period ledger'};
  for(const [reportTab,title] of Object.entries(sections)){
    const filters={reportTab,mode:'month',anchor:today,category:'Dining',account:'primary'};
    const html=trendsView(state,filters,today,usd,false);
    assert.match(html,/data-account="primary"/);
    for(const heading of Object.values(sections)) assert.equal(html.includes(heading),heading===title);
  }
});

test('income chart balances credits, reversals and shortfalls and hides amounts in privacy mode',()=>{
  const rows=[transaction('expense',-1000),transaction('refund',300,'Travel'),transaction('reward',-50,'Rewards')];
  const {stats}=report(rows,'month',today,today);
  const render=hidden=>incomeFlow(stats,[today,today],'primary',usd,hidden);
  const html=render(false);
  assert.match(html,/Cash shortfall.*?\$7\.50/);
  assert.match(html,/Travel credits.*?\$3\.00/);
  assert.match(html,/Reward reversals.*?\$0\.50/);
  assert.match(html,/data-account="primary"/);
  assert.doesNotMatch(html,/NaN|undefined|Infinity/);
  assert.doesNotMatch(render(true),/\$|<svg|<path/);
  assert.match(incomeFlow(report([],'month',today,today).stats,[today,today],'',usd,false),/No posted/);
});
