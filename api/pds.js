const {session,sameOrigin}=require('../lib/auth');
module.exports=async function(req,res){
res.setHeader('Cache-Control','no-store');
if(!['GET','POST'].includes(req.method))return res.status(405).json({error:'Method not allowed'});
const url=process.env.SUPABASE_URL,key=process.env.SUPABASE_SERVICE_ROLE_KEY;
if(!url||!key)return res.status(503).json({error:'Server configuration missing'});
try{
const auth=await session(req);if(!auth)return res.status(401).json({error:'로그인이 필요합니다.'});if(!sameOrigin(req))return res.status(403).json({error:'Forbidden'});
let body=req.body;if(typeof body==='string')body=JSON.parse(body);
if(req.method==='POST'){
if(!body||!Number.isSafeInteger(body.revision)||!['plans','tasks','logs','reviews','completions'].every(k=>Array.isArray(body[k])&&body[k].length<=10000))return res.status(400).json({error:'Invalid data'});
for(const k of ['plans','tasks','logs'])for(const x of body[k])if(!x||typeof x.id!=='string'||!/^[a-zA-Z0-9_-]{1,100}$/.test(x.id))return res.status(400).json({error:'Invalid ID'});
}
const response=await fetch(url.replace(/\/$/,'')+'/rest/v1/rpc/'+(req.method==='GET'?'pds_read_user':'pds_write_user'),{method:'POST',headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify(req.method==='GET'?{uid:auth.owner_id}:{uid:auth.owner_id,payload:body,expected:body.revision})});
const data=await response.json();
if(!response.ok)return res.status(data.code==='42501'?403:data.code==='40001'?409:422).json({error:data.code==='40001'?'다른 변경이 저장되었습니다. 새로고침 후 다시 시도하세요.':'DB 저장 또는 조회 실패'});
return res.status(200).json(data);
}catch{return res.status(500).json({error:'서버 연결 실패'});}
};