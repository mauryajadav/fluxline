import { categories, incomeCategories, monthName, usd } from './model.js';
export const icons = {
 system:'<rect x="2" y="4" width="20" height="14" rx="2"/><path d="M12 18v3m-4 0h8"/>',
 light:'<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/>',
 dark:'<path d="M20.8 14.1A9 9 0 0 1 9.9 3.2a9 9 0 1 0 10.9 10.9Z"/>',
 bars:'<path d="M4 20V9h3v11zm7 0V4h3v16zm7 0v-7h3v7z"/>',
 portfolio:'<path d="M4 4v16h16M8 14v2m5-8v8m5-11v11"/>',
 eye:'<path d="M2 12Q12-3 22 12Q12 27 2 12Z"/><circle cx="12" cy="12" r="3"/>',
 eyeOff:'<path d="m3 3 18 18M9 5q7-2 13 7l-3 4M6 7l-4 5q7 10 15 6M9 10q-1 6 5 5"/>',
 home:'<path d="m3 10 9-7 9 7v10H3z"/><path d="M9 20v-7h6v7"/>',
 overview:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
 chart:'<path d="M3 3v18h18M7 15l4-5 4 3 5-7"/>', ledger:'<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
 wallet:'<path d="M20 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2M4 8h15a2 2 0 0 1 2 2v5h-6a2 2 0 0 1 0-5h6"/><path d="M16 12.5h.01"/>',
 pie:'<path d="M21 13H11V3a9 9 0 1 0 10 10Z"/><path d="M15 3v6h6a8 8 0 0 0-6-6Z"/>', gift:'<rect x="3" y="8" width="18" height="4" rx="1"/><path d="M5 12v8h14v-8M12 8v12m0-12H8a2.5 2.5 0 1 1 2.5-2.5L12 8Zm0 0h4a2.5 2.5 0 1 0-2.5-2.5L12 8Z"/>',
 flag:'<path d="M5 21V4m0 1c5-4 9 4 14 0v10c-5 4-9-4-14 0"/>', settings:'<circle cx="12" cy="12" r="3"/><path d="m10 3-.8 3-2 .9-2.7-1.5-2 3.5L5 11v2l-2.5 2 2 3.5 2.7-1.5 2 .9.8 3h4l.8-3 2-.9 2.7 1.5 2-3.5-2.5-2v-2l2.5-2.1-2-3.5-2.7 1.5-2-.9L14 3z"/>',
 shield:'<path d="m12 22 4-2c4-2 5-6 5-9V6l-9-4-9 4v5c0 3 1 7 5 9l4 2z"/><path d="m8.5 12 2.3 2.3 4.7-4.7"/>',
 lock:'<rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3m-4 5v2"/>',
 sync:'<path d="M20 7v5h-5M4 17v-5h5M5 9a7.5 7.5 0 0 1 13-3l2 3M4 15l2 3a7.5 7.5 0 0 0 13-3"/>',
 left:'<path d="m14 6-6 6 6 6"/>', right:'<path d="m9 6 6 6-6 6"/>', arrow:'<path d="M4 12h15m-6-6 6 6-6 6"/>',
 external:'<path d="M8 16 17 7m-8 0h8v8"/>', income:'<path d="M12 3v12m-5-5 5 5 5-5M4 17v4h16v-4"/>',
 out:'<path d="M12 15V3m-5 5 5-5 5 5M4 17v4h16v-4"/>', plus:'<path d="M12 5v14M5 12h14"/>',
 bank:'<path d="M3 9h18l-9-6-9 6Zm1 11h16M6 10v7m4-7v7m4-7v7m4-7v7"/>',
 basket:'<path d="M3 10h18l-2 10H5L3 10Zm4 0 5-7 5 7M9 14v3m6-3v3"/>',
 dining:'<path d="M5 3v7a3 3 0 0 0 6 0V3M8 3v18M17 3c-3 4-3 9 1 9h1m0-9v18"/>',
 bag:'<path d="M5 7h14l2 14H3L5 7Zm4 2V6a3 3 0 0 1 6 0v3"/>',
 car:'<path d="m5 11 2-5h10l2 5m-15 7v2m16-2v2M3 11h18v7H3zM6 14h2m8 0h2"/>',
 spark:'<path d="m12 2 2.6 7.4L22 12l-7.4 2.6L12 22l-2.6-7.4L2 12l7.4-2.6L12 2Z"/>',
 bolt:'<path d="m13 2-9 12h7l-1 8 10-12h-7l1-8Z"/>', heart:'<path d="M12 20s-9-5-9-11a5 5 0 0 1 9-3 5 5 0 0 1 9 3c0 6-9 11-9 11Z"/>',
 plane:'<path d="M3 13l18-9-5 17-4-7-9-1Zm9 1 9-10"/>', repeat:'<path d="m16 3 4 4-4 4M4 7h16M8 13l-4 4 4 4m12-4H4"/>',
 book:'<path d="M4 4h7l1 2 1-2h7v15h-7l-1 1-1-1H4zM12 6v14"/>',
 card:'<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 10h18M7 15h3"/>',
 dots:'<path d="M5 12h.01m7 0h.01m7 0h.01" stroke-width="4"/>',
 search:'<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 4 4"/>',
 phone:'<rect x="6" y="2" width="12" height="20" rx="3"/><path d="M11 18h2"/>',
 close:'<path d="m6 6 12 12M18 6 6 18"/>',
 edit:'<path d="m4 20 4-.7L20 7l-3-3L5 16l-1 4Z"/>',
 upload:'<path d="M12 16V4m-5 5 5-5 5 5M4 16v4h16v-4"/>',
 download:'<path d="M12 4v12m-5-5 5 5 5-5M4 16v4h16v-4"/>',
 clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
 check:'<path d="m4 12 5 5L20 6"/>'
};
export const esc = value => String(value ?? '').replace(/[&<>"']/g, char => ({
 '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
}[char]));
export function icon(name, size = 16) {
  return `<svg class="icon" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name] || icons.dots}</svg>`;
}
export const cat = name => categories[name] || categories.Uncategorized;
export const dot = (name, color) => `<i class="dot" style="--dot:${color || cat(name)[0]}"></i>`;
export const badge = (value, type = '') => `<span class="pill ${type}">${esc(value)}</span>`;
export const mark = (name, color = '') => `<span class="box-icon ${color}">${icon(name, 15)}</span>`;
export const arrow = icon('arrow', 13);
export const fmt = new Intl.NumberFormat('en-US');
export const dollars = (cents, currency = 'USD') => {
  if (cents == null) return '—';
  if (currency === 'USD') return usd(cents);
  try { return new Intl.NumberFormat('en-US', { style:'currency', currency, maximumFractionDigits:2 }).format(cents / 100); }
  catch { return `${(cents / 100).toFixed(2)} ${currency}`; }
};
export const signed = (t, hide = false) => hide ? '••••' : (t.amount > 0 ? '+' : '') + dollars(t.amount, t.currency);
export const amountTone = value => value > 0 ? 'positive' : value < 0 ? 'negative' : '';
export const transactionTone = t => ['payment','transfer','unresolved'].includes(t.kind) ? 'neutral-amount' : amountTone(t.amount);
export const budgetTone = percent => percent > 100 ? 'negative' : percent >= 80 ? 'warning-amount' : 'positive';
export const cashFlowLegend = () => `<div class="legend flow-legend">
  <span>${dot('','var(--inflow)')} Income</span><span>${dot('','var(--outflow)')} Net spending</span>
</div>`;
export function metricCard(title, value, glyph, tone, foot, attributes, featured = false) {
  return `<button class="card metric ${tone} ${featured?'featured':''}" ${attributes}>
    <span class="metric-top">${esc(title)}${mark(glyph)}</span>
    <strong class="metric-value">${value}</strong><span class="metric-foot">${foot}</span>
  </button>`;
}
export const dateLabel = value => value ? new Date(value.length === 10 ? value + 'T12:00:00' : value).toLocaleDateString('en-US', { month:'short', day:'numeric', year:'numeric' }) : '—';
export const timeLabel = value => value ? new Date(value).toLocaleString('en-US', { month:'short', day:'numeric', hour:'numeric', minute:'2-digit' }) : '—';
export const option = (value, label, selected = '') => `<option value="${esc(value)}"${value === selected ? ' selected' : ''}>${esc(label)}</option>`;
export const empty = (title, detail = '') => `<div class="empty"><strong>${esc(title)}</strong>${detail ? `<br>${esc(detail)}` : ''}</div>`;
export const progress = (pct, tone) => `<span class="progress ${tone}" aria-hidden="true"><i style="width:${Math.max(0, Math.min(100, pct))}%"></i></span>`;
export const drill = (kind, value = '', month = '') => `data-drill="${esc(kind)}" data-value="${esc(value)}" data-month="${esc(month)}"`;
export function panel(title, subtitle, action, body, cls = '') {
  return `<section class="panel ${cls}"><header class="panel-head"><div><h2>${title}</h2>${subtitle ? `<p>${subtitle}</p>` : ''}</div>${action || ''}</header>${body}</section>`;
}
export function rankedBars(items, display, {hidden=false, diverging=false}={}) {
  if (!items.length) return empty('No amounts to compare');
  const max=Math.max(1,...items.map(item=>Math.abs(item.value)));
  return `<ul class="ranked-bars ${diverging?'diverging-bars':''}">${items.map(({label,value,attrs,color})=>
    `<li><button type="button" ${attrs}><span>${esc(label)}</span>
      ${hidden?'':`<span class="rank-track" aria-hidden="true"><i class="${value<0?'reverse':''}"
      style="--length:${Math.abs(value)/max*(diverging?50:100)}%;--bar:${color||'var(--primary)'}"></i></span>`}
      <strong>${diverging&&value>0&&!hidden?'+':''}${display(value)}</strong></button></li>`).join('')}</ul>`;
}
let chartId=0;
export function chart(series, selected, display, {category = '', lines = [], stepped = [], hidden = false} = {}) {
  if (hidden) return `<div class="chart-redacted">${icon('lock',15)} Chart hidden</div>`;
  const income = incomeCategories.includes(category);
  const isLine = lines.length > 0;
  const values = m => m.plot?.values ?? (category ? [(income ? m.incomeCategories : m.categories)[category] || 0] : [m.income, m.spend]);
  const id=++chartId;
  const data=series.flatMap(values).filter(Number.isFinite);
  if (!data.length || series.every(m=>m.missing&&!m.plot)) return empty('No data in this period');
  const maximum = Math.max(0, ...data);
  const minimum = Math.min(0, ...data);
  const desired = Math.max(1, (maximum-minimum) / 5);
  const magnitude = 10 ** Math.floor(Math.log10(desired));
  const interval = Math.ceil(([1,2,2.5,5,10].find(n => n * magnitude >= desired) || 10) * magnitude);
  const max = Math.max(minimum<0?0:interval, Math.ceil(maximum / interval) * interval);
  const min = Math.floor(minimum / interval) * interval;
  const start=0, end=540, top=0, bottom=210;
  const w=end/series.length, y=value=>bottom-(value-min)/(max-min)*bottom, zero=y(0);
  const center=i=>(i+.5)*w;
  const width=Math.min(28,w*.34);
  const ticks=Array.from({length:Math.round((max-min)/interval)+1},(_,i)=>min+i*interval);
  const tickLabel=v=>{
    const label=display(v);
    if(!label.includes('$')) return `${v/100}%`;
    return new Intl.NumberFormat('en-US',{style:'currency',currency:'USD',notation:'compact',
      maximumFractionDigits:2,minimumFractionDigits:0}).format(v/100);
  };
  const grid=ticks.map(v=>`<line x1="0" x2="${end}" y1="${y(v)}" y2="${y(v)}" class="chart-grid" stroke-dasharray="${v===0?'0':'3 4'}"/>`).join('');
  const axis=ticks.map(v=>`<span class="y-tick" style="top:${y(v)/bottom*100}%">${esc(tickLabel(v))}</span>`).join('');
  const bar=(value,x,tone,size=width)=>!Number.isFinite(value)?'':
    `<rect x="${x}" y="${Math.min(zero,y(value))}" width="${size}" height="${Math.abs(y(value)-zero)}" rx="3" class="chart-bar ${tone}" style="transform-origin:0 ${zero}px"/>`;
  const lineMarks=lines.map((tone,column)=>{
    let path='', area='', dots='', previous, first;
    const finish=()=>{
      if(previous) area+=`L${previous.x} ${zero} H${first} Z `;
      previous=undefined;
    };
    series.forEach((point,i)=>{
      const value=point.missing&&!point.plot?null:values(point)[column];
      if(point.plot?.breakBefore||!Number.isFinite(value)) finish();
      if(!Number.isFinite(value)) return;
      const x=center(i), ordinate=y(value);
      const segment=!previous?`M${x} ${ordinate} `:stepped.includes(column)?
        `H${(previous.x+x)/2} V${ordinate} H${x} `:`L${x} ${ordinate} `;
      if(!previous) first=x;
      path+=segment;
      area+=segment;
      const active=selected===(point.key||point.month);
      if(series.length<=16 || active || !previous || i===series.length-1) {
        dots+=`<circle class="chart-point ${tone}" cx="${x}" cy="${ordinate}" r="${active?4:3}"/>`;
      }
      previous={x};
    });
    finish();
    const gradient=`wash-${id}-${column}`;
    const wash=tone==='baseline'||(lines.length>1&&tone!=='inflow'&&tone!=='outflow')?'':`
      <defs><linearGradient id="${gradient}" x1="0" y1="0" x2="0" y2="1">
        <stop stop-color="var(--chart-color)" stop-opacity=".16"/><stop offset="1" stop-color="var(--chart-color)" stop-opacity=".01"/>
      </linearGradient></defs><path d="${area}" fill="url(#${gradient})"/>`;
    return `<g class="line-group ${tone}">${wash}<path class="chart-line ${tone}" d="${path}"/>${dots}</g>`;
  }).join('');
  const ticksX=series.map((m,i)=>{
    const name=esc(m.label || monthName(m.month,true));
    return `<span class="x-tick ${selected===(m.key||m.month)?'selected-month':''}" style="left:${center(i)/end*100}%">${name}</span>`;
  }).join('');
  const labels = series.map((m, i) => {
    const x = start + i*w, active = selected === (m.key || m.month);
    const amounts=values(m), [amount, second]=amounts;
    const period = m.name || (m.month ? monthName(m.month) : m.label);
    const label = m.plot?.label ?? (m.missing ? period + " · No imported records" : category ? `${period} · ${category} ${display(amount)}` : `${period} · Income ${display(m.income)} · Spending ${display(m.spend)}`);
    const tones = m.plot?.tones ?? (category ? [income || amount < 0 ? 'positive' : 'negative'] : ['positive',second < 0 ? 'positive' : 'negative']);
    const bars = isLine || (m.missing && !m.plot) ? '' :
      amounts.length===3?amounts.map((value,column)=>bar(value,center(i)+(column-1.5)*w*.23,tones[column],w*.20)).join(''):
      second === undefined ? bar(amount,x+(w-width)/2,tones[0]) :
      bar(amount,x+w/2-width-1,tones[0]) + (second === null ? '' : bar(second,x+w/2+1,tones[1]));
    return `<g class="${active?'selected-period':''}">
      ${bars}
      ${m.plot?.action===null?'':`<rect role="button" tabindex="0" aria-label="${esc(label)}" class="plot-target"
      ${m.plot?.action?`data-action="${esc(m.plot.action)}" data-value="${esc(m.plot.value)}" data-account="${esc(m.plot.account)}"`:`data-plot="${m.month || m.key}" ${m.start ? `data-start="${m.start}" data-end="${m.end}"` : ""}${m.account ? ` data-account="${esc(m.account)}"` : ""} data-category="${esc(m.plot?.category ?? category)}" ${m.plot?.kind || income ? `data-plot-kind="${m.plot?.kind ?? 'income-category'}"` : ''}`}
      data-tooltip="${esc(label)}" x="${x}" y="${top}" width="${w}" height="${bottom}" rx="4"/>`}
    </g>`;
  }).join('');
  return `<div class="chart"><div class="plot-frame">${axis}${ticksX}
    <svg viewBox="0 0 ${end} ${bottom}" preserveAspectRatio="none" aria-label="${esc(series[0]?.plot?.title ?? (category || 'Income and net spending'))} by period">
    ${grid}${lineMarks}${labels}</svg></div><div class="chart-tooltip" hidden></div></div>`;
}

// Measure labels in CSS pixels so even a narrow phone chart keeps full-size text.
export function bindCharts(root) {
  const observer=new ResizeObserver(entries=>{
    for(const {target,contentRect} of entries) {
      const labels=[...target.querySelectorAll('.x-tick')];
      if(!labels.length || !contentRect.width) continue;
      target.style.setProperty('--dot-scale',540/210*contentRect.height/contentRect.width);
      const space=contentRect.width/labels.length;
      const stride=Math.ceil(Math.max(...labels.map(n=>n.offsetWidth+10))/space);
      labels.reverse().forEach((label,i)=>{
        label.style.visibility=i%stride?'hidden':'visible';
        const x=contentRect.width-(i+.5)*space, margin=label.offsetWidth/2;
        label.style.marginLeft=Math.min(contentRect.width+12-margin-x,Math.max(margin-x,0))+'px';
      });
    }
  });
  new MutationObserver(changes=>{
    if (!changes.some(change=>change.target===root || change.target.matches('.overview-grid'))) return;
    current=null;
    touch=null;
    observer.disconnect();
    root.querySelectorAll('.plot-frame').forEach(frame=>observer.observe(frame));
  }).observe(root,{childList:true,subtree:true});
  let current, touch;
  function hide() {
    if(!current) return;
    current.closest('.chart').querySelector('.chart-tooltip').hidden=true;
    current.classList.remove('inspecting');
    current=null;
  }
  function show(node) {
    if(current===node) return;
    hide();
    if(!node) return;
    current=node;
    node.classList.add('inspecting');
    const chart=node.closest('.chart'), tip=chart.querySelector('.chart-tooltip');
    const box=chart.getBoundingClientRect(), point=node.getBoundingClientRect();
    tip.textContent=node.dataset.tooltip.split(' · ').join('\n');
    tip.hidden=false;
    const x=point.left-box.left+point.width/2;
    tip.style.left=Math.max(0,Math.min(box.width-tip.offsetWidth,x<box.width/2?x+10:x-tip.offsetWidth-10))+'px';
  }
  root.addEventListener('focusin',e=>show(e.target.closest('[data-tooltip]:focus-visible')));
  root.addEventListener('focusout',hide);
  root.addEventListener('keydown',e=>{
    if(e.key==='Escape') hide();
    if(!e.target.matches('[data-tooltip]') || !['ArrowLeft','ArrowRight'].includes(e.key)) return;
    const targets=[...e.target.closest('.chart').querySelectorAll('[data-tooltip]')];
    e.preventDefault();
    targets[targets.indexOf(e.target)+(e.key==='ArrowRight'?1:-1)]?.focus();
  });
  root.addEventListener('pointerdown',e=>{
    touch=null;
    if(e.pointerType==='touch' && e.target.closest('[data-tooltip]')) touch={x:e.clientX,drag:false};
  });
  root.addEventListener('pointermove',e=>{
    if(e.pointerType==='touch') {
      if(!touch || (!touch.drag && Math.abs(touch.x-e.clientX)<6)) return;
      touch.drag=true;
      show(document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-tooltip]'));
    } else show(e.target.closest('[data-tooltip]'));
  });
  root.addEventListener('pointerout',e=>{if(e.pointerType!=='touch'&&!e.relatedTarget?.closest?.('[data-tooltip]')) hide();});
  root.addEventListener('pointercancel',()=>{touch=null;hide();});
  root.addEventListener('pointerup',()=>{if(touch) hide();});
  root.addEventListener('click',e=>{
    if(touch?.drag && e.target.closest('.chart')) e.stopPropagation();
    touch=null;
  });
}
