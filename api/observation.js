const {call,session,sameOrigin}=require('../lib/auth');
module.exports=async(req,res)=>{res.setHeader('Cache-Control','no-store');try{
const s=await session(req);if(!s)return res.status(401).json({error:'로그인 필요'});const uid=s.owner_id;
const path='/rest/v1/pds_observation',days='/rest/v1/pds_observation_days',where='?owner_id=eq.'+uid;
const read=await call(path+where);if(!read.ok)return res.status(503).json({error:'관찰 SQL 적용 필요'});const o=read.data[0];
const d=await call(days+where+'&order=day.asc');if(!d.ok)return res.status(503).json({error:'조회 실패'});
if(req.method==='GET')return res.json({observation:o||null,days:d.data});
if(req.method!=='POST'||!sameOrigin(req))return res.status(403).json({error:'Forbidden'});
const b=typeof req.body==='string'?JSON.parse(req.body):req.body||{};const day=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Seoul'}).format(new Date());const valid=x=>typeof x==='string'&&x.trim().length>0&&x.length<=2000;let r;
if(b.action==='start'&&!o&&valid(b.question)&&valid(b.rule))r=await call(path,'POST',{owner_id:uid,question:b.question,metric:'일일 할 일 완료율',unit:'%',calculation:'완료 수 / 계획 수 × 100 (계획 0개이면 0%)',initial_rule:b.rule,started_on:day});
else if(b.action==='change'&&o&&!o.changed_at&&d.data.length>=2&&d.data.length<5&&valid(b.rule)&&b.rule!==o.initial_rule&&!d.data.some(x=>x.day===day))r=await call(path+where+'&changed_at=is.null','PATCH',{changed_rule:b.rule,changed_at:new Date().toISOString()});
else if(b.action==='record'&&o&&!d.data.some(x=>x.day===day)&&d.data.length<5&&Number.isInteger(b.planned)&&Number.isInteger(b.completed)&&b.planned>=0&&b.completed>=0&&b.completed<=b.planned)r=await call(days,'POST',{owner_id:uid,day,planned:b.planned,completed:b.completed,note:typeof b.note==='string'?b.note.slice(0,2000):'',rule:o.changed_rule||o.initial_rule});
else return res.status(400).json({error:'입력 또는 관찰 순서를 확인하세요. 하루 한 번 기록 가능합니다.'});
return res.status(r.ok?200:422).json(r.ok?{ok:true}:{error:'저장 실패'});
}catch{return res.status(500).json({error:'서버 오류'})}};