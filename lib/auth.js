const crypto=require('node:crypto');
const base=()=>process.env.SUPABASE_URL.replace(/\/$/,'');
const key=()=>process.env.SUPABASE_SERVICE_ROLE_KEY;
async function call(path,method='GET',body,token){const r=await fetch(base()+path,{method,headers:{apikey:key(),Authorization:'Bearer '+(token||key()),'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body)});let data=await r.json().catch(()=>null);return {ok:r.ok,status:r.status,data}}
const hash=t=>crypto.createHash('sha256').update(t).digest('hex');
const cookie=req=>(req.headers.cookie||'').match(/(?:^|;\s*)pds_session=([a-f0-9]{64})(?:;|$)/)?.[1];
function setCookie(res,t,age){res.setHeader('Set-Cookie','pds_session='+t+'; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age='+age)}
async function session(req){const t=cookie(req);if(!t)return null;const r=await call('/rest/v1/pds_sessions?token_hash=eq.'+hash(t)+'&select=owner_id,expires_at');const s=r.data?.[0];return r.ok&&s&&Date.parse(s.expires_at)>Date.now()?{...s,hash:hash(t)}:null}
function sameOrigin(req){return !req.headers.origin||req.headers.origin==='https://'+req.headers.host}
module.exports={call,hash,cookie,setCookie,session,sameOrigin};