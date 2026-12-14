const {call,session,sameOrigin,setCookie}=require('../lib/auth');
module.exports=async(req,res)=>{res.setHeader('Cache-Control','no-store');try{
const s=await session(req);if(!s)return res.status(401).json({error:'로그인 필요'});
if(req.method!=='POST'||!sameOrigin(req))return res.status(403).json({error:'Forbidden'});
const b=typeof req.body==='string'?JSON.parse(req.body):req.body||{};
if(!['password','delete'].includes(b.action)||typeof b.password!=='string')return res.status(400).json({error:'잘못된 요청'});
const user=await call('/auth/v1/admin/users/'+s.owner_id);if(!user.ok)return res.status(503).json({error:'계정 조회 실패'});
const verified=await call('/auth/v1/token?grant_type=password','POST',{email:user.data.email,password:b.password});
if(!verified.ok||verified.data?.user?.id!==s.owner_id)return res.status(403).json({error:'현재 비밀번호 불일치'});
if(b.action==='password'){
if(typeof b.newPassword!=='string'||b.newPassword.length<8||b.newPassword.length>72||b.newPassword===b.password)return res.status(400).json({error:'새 비밀번호를 확인하세요.'});
const r=await call('/auth/v1/admin/users/'+s.owner_id,'PUT',{password:b.newPassword});if(!r.ok)return res.status(422).json({error:'비밀번호 변경 실패'});
}else{
if(b.confirm!=='DELETE')return res.status(400).json({error:'삭제 확인 필요'});
const r=await call('/rest/v1/rpc/pds_delete_account_data','POST',{uid:s.owner_id});if(!r.ok)return res.status(503).json({error:'데이터 삭제 실패'});
const d=await call('/auth/v1/admin/users/'+s.owner_id,'DELETE');if(!d.ok)return res.status(503).json({error:'데이터 삭제 완료, 계정 삭제는 관리자 확인 필요'});
}
const revoked=await call('/rest/v1/pds_sessions?owner_id=eq.'+s.owner_id,'DELETE');if(!revoked.ok)return res.status(503).json({error:'세션 무효화 실패'});
setCookie(res,'',0);return res.json({ok:true});
}catch{return res.status(500).json({error:'계정 처리 실패'})}};