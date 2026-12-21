const cacheName='fluxline-shell-v28';
const shell=['/phone.html','/theme.js','/app.js','/ui.js','/phone.js','/model.js','/analytics.js','/reports.js','/wealth.js','/investments.js','/style.css','/favicon.ico','/fluxline-tab-v3.png','/mark.png','/apple-touch-icon.png','/icon-512.png','/manifest.webmanifest','/fonts/geist.woff2','/fonts/instrument.woff2'];
self.addEventListener('install',event=>{
  event.waitUntil(caches.open(cacheName).then(cache=>cache.addAll(shell)).then(()=>self.skipWaiting()));
});
self.addEventListener('activate',event=>{
  event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('fluxline-shell-')&&k!==cacheName).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
self.addEventListener('fetch',event=>{
  const url=new URL(event.request.url);
  if (event.request.method!=='GET'||url.origin!==location.origin||!shell.includes(url.pathname)) return;
  event.respondWith(fetch(event.request,{cache:'no-store'}).then(response=>{
    if (response.ok || response.status<500) return response;
    return caches.match(url.pathname).then(saved=>saved||response);
  }).catch(async ()=>await caches.match(url.pathname)||Response.error()));
});
