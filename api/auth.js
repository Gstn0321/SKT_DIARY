const crypto=require('node:crypto');const {call,hash,setCookie,session,sameOrigin}=require('../lib/auth');
module.exports=async(req,res)=>{res.setHeader('Cache-Control','no-store');try{
if(req.method==='GET'){const s=await session(req);return res.status(s?200:401).json(s?{user_id:s.owner_id}:{error:'로그인이 필요합니다.'})}
if(req.method!=='POST'||!sameOrigin(req))return res.status(403).json({error:'Forbidden'});
const b=typeof req.body==='string'?JSON.parse(req.body):req.body||{};
if(b.action==='logout'){const s=await session(req);if(s){const r=await call('/rest/v1/pds_sessions?token_hash=eq.'+s.hash,'DELETE');if(!r.ok)return res.status(503).json({error:'로그아웃 실패'})}setCookie(res,'',0);return res.json({ok:true})}
if(!['signup','login'].includes(b.action)||typeof b.email!=='string'||typeof b.password!=='string'||b.password.length<8||b.password.length>256)return res.status(400).json({error:'이메일과 비밀번호를 확인하세요.'});
if(b.action==='signup'){const r=await call('/auth/v1/signup','POST',{email:b.email,password:b.password});return res.status(r.ok?200:400).json(r.ok?{ok:true,message:'가입 요청 완료. 이메일 확인이 필요한 경우 확인 후 로그인하세요.'}:{error:'가입할 수 없습니다.'})}
const r=await call('/auth/v1/token?grant_type=password','POST',{email:b.email,password:b.password});if(!r.ok||!r.data?.user?.id)return res.status(401).json({error:'이메일 또는 비밀번호가 올바르지 않습니다.'});
const old=await session(req);if(old)await call('/rest/v1/pds_sessions?token_hash=eq.'+old.hash,'DELETE');
const t=crypto.randomBytes(32).toString('hex');const saved=await call('/rest/v1/pds_sessions','POST',{token_hash:hash(t),owner_id:r.data.user.id,expires_at:new Date(Date.now()+86400000).toISOString()});if(!saved.ok)return res.status(503).json({error:'세션 생성 실패'});setCookie(res,t,86400);return res.json({ok:true});
}catch{return res.status(500).json({error:'인증 처리 실패'})}};