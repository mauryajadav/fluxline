export const isPhone=location.pathname==='/phone.html';
const storage='fluxline-companion-v1';
const enc=new TextEncoder(), dec=new TextDecoder();
let session;
const storeName='snapshot', recordKey='ledger';
let dbPromise;
function database() {
  dbPromise ??= new Promise((resolve,reject)=>{
    const request=indexedDB.open(storage,1);
    request.onupgradeneeded=()=>request.result.createObjectStore(storeName);
    request.onsuccess=()=>resolve(request.result);
    request.onerror=()=>reject(Error('Allow website storage to save your offline snapshot.'));
  });
  return dbPromise;
}
async function snapshot(method, value) {
  const db=await database();
  return new Promise((resolve,reject)=>{
    const transaction=db.transaction(storeName,method==='get'?'readonly':'readwrite');
    const store=transaction.objectStore(storeName);
    const request=method==='put'?store.put(value,recordKey):store[method](recordKey);
    transaction.oncomplete=()=>resolve(request.result);
    transaction.onabort=()=>reject(Error('Could not access the snapshot stored on this device.'));
  });
}
export async function client(path,data) {
  const response=await fetch(path,data===undefined?{cache:'no-store'}:{
    method:'POST',cache:'no-store',headers:{'content-type':'application/json'},body:JSON.stringify(data)
  });
  if (!response.ok) {
    const failure=await response.json().catch(()=>({}));
    throw Error(failure.error || (response.status===413?'The file is too large.':`Request failed (${response.status}).`));
  }
  return response.json();
}
async function derive(pass,salt) {
  const material=await crypto.subtle.importKey('raw',enc.encode(pass),'PBKDF2',false,['deriveKey']);
  return crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations:600000,hash:'SHA-256'},material,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
async function phoneRead(token) {
  const controller=new AbortController(), timer=setTimeout(()=>controller.abort(),3500);
  try {
    const response=await fetch('/api/phone/state',{cache:'no-store',headers:{authorization:'Bearer '+token},signal:controller.signal});
    if (!response.ok) {
      const error=Error(response.status===401?'Pairing key is invalid. Generate a new key on your Mac.':'The Mac did not return a snapshot.');
      error.revoked=response.status===401;
      throw error;
    }
    return await response.json();
  } catch (error) {
    if (error.name==='AbortError'||error instanceof TypeError) {
      throw Error('Could not reach Fluxline on your Mac. Check that your Mac is awake and Tailscale is connected on both devices.');
    }
    throw error;
  } finally {clearTimeout(timer);}
}
async function encrypt(auth,state) {
  const iv=crypto.getRandomValues(new Uint8Array(12));
  const payload=enc.encode(JSON.stringify({token:auth.token,state}));
  const ciphertext=await crypto.subtle.encrypt({name:'AES-GCM',iv},auth.aes,payload);
  await snapshot('put',{salt:auth.salt,iv,body:ciphertext});
}
async function decrypt(pass) {
  const {salt,iv,body}=await snapshot('get');
  const aes=await derive(pass,salt);
  const clear=await crypto.subtle.decrypt({name:'AES-GCM',iv},aes,body);
  const {token,state}=JSON.parse(dec.decode(clear));
  return {auth:{salt,aes,token},state};
}
export async function stashPhone() {
  if (!session) throw Error('Unlock the snapshot first.');
  const auth=session;
  let state;
  try { state=await phoneRead(auth.token); }
  catch(error) {
    if (error.revoked) throw error;
    throw Object.assign(Error('The Mac is unavailable. Showing your saved snapshot.'),{unreachable:true});
  }
  if (session!==auth) throw Error('Unlock the snapshot first.');
  await encrypt(auth,state);
  return state;
}
export async function clearPhone() { session=undefined; await snapshot('delete'); }
export async function mountPhoneGate(root,done) {
  session=undefined;
  if (!globalThis.crypto?.subtle || !('serviceWorker' in navigator)) {
    root.innerHTML=`<div class="phone-gate"><section class="panel block"><h1>Open over HTTPS</h1><p>Use the private HTTPS address from your Mac to pair this device.</p></section></div>`;
    return;
  }
  const saved=Boolean(await snapshot('get'));
  const worker=navigator.serviceWorker.register('/offline.js').then(async registration=>{
    const installing=registration.installing;
    if (registration.active) return true;
    if (!installing) return Boolean(registration.waiting);
    return await new Promise(resolve=>installing.addEventListener('statechange',()=>{
      if (installing.state==='activated'||installing.state==='redundant') resolve(installing.state==='activated');
    }));
  }).catch(()=>false);
  root.innerHTML=`<div class="phone-gate"><section class="panel block"><h1>${saved?'Unlock your ledger':'Pair your iPhone'}</h1>
    <p>${saved?'Open the encrypted snapshot with your device passphrase.':'Open Settings → iPhone companion in Fluxline on your Mac to generate a pairing key.'}</p>
    <form>
    ${saved?'':'<label class="field">Pairing key<input name="token" autocomplete="off" autocapitalize="none" spellcheck="false" required></label>'}
    <label class="field">${saved?'Snapshot passphrase':'Create a snapshot passphrase'}<input name="pass" type="password" autocomplete="${saved?'current-password':'new-password'}" minlength="12" required></label>
    ${saved?'':'<p>Use 12 or more characters. You’ll need it to open your ledger offline.</p>'}
    <div class="form-error" role="alert"></div><button type="submit" class="button primary">${saved?'Unlock snapshot':'Pair and save snapshot'}</button>
    ${saved?'<button class="button ghost" type="button" id="forget-local">Forget saved snapshot</button>':''}
    </form></section></div>`;
  root.querySelector('#forget-local')?.addEventListener('click',async ()=>{
    if (!confirm('Remove the saved copy and pairing key from this device?')) return;
    try { await clearPhone(); await mountPhoneGate(root,done); }
    catch(error) { root.querySelector('.form-error').textContent=error.message; }
  });
  root.querySelector('form').addEventListener('submit',async e=>{
    e.preventDefault();
    const form=e.currentTarget, values=new FormData(form), button=form.querySelector('[type=submit]'), error=form.querySelector('.form-error');
    button.disabled=true;error.textContent='';
    try {
      if (saved) {
        const cached=await decrypt(values.get('pass')).catch(()=>{throw Error('Could not unlock the snapshot. Check the passphrase.');});
        session=cached.auth;
        let next;
        try {next=await phoneRead(session.token);}
        catch(fetchError) {
          if (fetchError.revoked) throw fetchError;
          done({...cached.state,offline:true});
          return;
        }
        try { await encrypt(session,next); }
        catch { done({...cached.state,offline:true}); return; }
        done(next);
      } else {
        if (!await worker) throw Error('The offline app could not be installed. Reload this page over private HTTPS.');
        const token=values.get('token').trim();
        const next=await phoneRead(token);
        const salt=crypto.getRandomValues(new Uint8Array(16));
        session={token,salt,aes:await derive(values.get('pass'),salt)};
        try { await encrypt(session,next); }
        catch { throw Error('Could not save the offline snapshot. Check available storage and try pairing again.'); }
        done(next);
      }
    } catch(failure) {session=undefined;error.textContent=failure.message;}
    finally {button.disabled=false;}
  });
}
