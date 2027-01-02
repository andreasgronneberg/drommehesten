const V='dh-28cf52b98d';
self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(n=>n.startsWith('dh-')&&n!==V).map(n=>caches.delete(n)))).then(()=>self.clients.claim())));
/* siden hentes ny når nettet er der, bildene fra lageret. Uten nett brukes siste utgave */
self.addEventListener('fetch',e=>{const q=e.request,u=new URL(q.url);if(q.method!=='GET'||u.origin!==location.origin||u.pathname.endsWith('versjon.json'))return;const legg=r=>{if(r.ok){const k=r.clone();e.waitUntil(caches.open(V).then(c=>c.put(q,k)))}return r};
 if(u.pathname.includes('/musikk/')){e.respondWith(caches.open('dhmusikk').then(c=>c.match(q).then(r=>r||fetch(q).then(x=>{if(x.ok)c.put(q,x.clone());return x}))));return}
 if(q.mode==='navigate')e.respondWith(fetch(q,{cache:'no-cache'}).then(legg).catch(()=>caches.match(q,{ignoreSearch:true}).then(r=>r||caches.match('./'))));
 else e.respondWith(caches.open(V).then(c=>c.match(q)).then(r=>r||fetch(q,{cache:'no-cache'}).then(legg)))});
