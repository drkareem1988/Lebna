/* ===== لبنة: الربط بالسيرفر (Supabase) ===== */
const LB=(()=>{
 const CFG=window.LEBNA_CFG,SB=supabase.createClient(CFG.url,CFG.key,{auth:{persistSession:true,autoRefreshToken:true,storageKey:"lebna.auth",detectSessionInUrl:true}});
 const meta=new WeakMap(),newIds=new WeakMap(),S={admin:false,user:null,busy:false,st:"",ids:new Map(),members:{},audit:{},timers:[],loaded:false,lastPoll:0,backoff:0,fails:0,offline:false};
 const KEYS=["exps","caps","advs","dists","units","partners","kpays","mpays","loans","counts","cancels","outs","items","payees","ntf","shh"],DK=[...KEYS,"boq","mats"];
 const ERR={LEBNA_NO_REF:"الحاجة دي مبقتش موجودة أو اتنفذت",LEBNA_CHANGED:"المبلغ اتغير من وقت ما فتحت الصفحة. راجعه تاني",LEBNA_DENIED:"مش مسموحلك تعمل ده",LEBNA_CONFLICT:"المشروع اتعدل من جهاز تاني",LEBNA_LOG:"سجل التعديلات مينفعش يتغير",LEBNA_NO_USER:"مفيش حساب بالإيميل ده. اعمله الأول من Supabase",LEBNA_NO_PARTNER:"اختار شريك من المشروع",LEBNA_TAKEN:"الشريك ده أو الحساب ده مربوط قبل كده. شيل الربط القديم الأول",LEBNA_SELF:"ده حسابك انت (المدير)",LEBNA_NOTE:"اكتب السبب",LEBNA_RATE:"كتير قوي في ساعة. استنى شوية",LEBNA_SHORT:"كلمة السر لازم 8 حروف أو أكتر",LEBNA_AUTH:"لازم تسجل دخول"};
 const code=e=>{const m=String(e?.message||e||"");for(const k of["LEBNA_TERMS","LEBNA_BAD_DATA",...Object.keys(ERR)])if(m.includes(k))return k;if(/does not exist|Could not find the function|PGRST202/i.test(m))return"NOSETUP";return/fetch|network|Failed|timeout|offline|Load failed/i.test(m)?"NET":"X"};
 const msg=e=>{const t=String(e?.message||e||""),c=code(e);if(c==="LEBNA_TERMS")return"السيرفر رفض: "+t.replace(/^.*LEBNA_TERMS: */,"");if(c==="LEBNA_BAD_DATA"){console.warn(t);return"في مشكلة في شكل البيانات، فالسيرفر ما قبلهاش"}if(c==="NOSETUP")return"قاعدة البيانات لسه متركبتش أو محتاجة تحديث. الصق ملف schema.sql في Supabase";return ERR[c]||(c==="NET"?"مفيش نت":"حصلت مشكلة: "+t.slice(0,80))};
 async function rpc(fn,args){if(!navigator.onLine)throw new Error("offline");const{data,error}=await SB.rpc(fn,args||{});if(error)throw new Error(error.message||error.code);return data}
 const cairoTs=iso=>{const x=new Intl.DateTimeFormat("en-CA",{timeZone:"Africa/Cairo",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).formatToParts(new Date(iso)).reduce((a,p)=>(a[p.type]=p.value,a),{});return`${x.year}-${x.month}-${x.day} ${x.hour}:${x.minute}`};
 const canon=v=>Array.isArray(v)?"["+v.map(canon).join(",")+"]":v&&typeof v==="object"?"{"+Object.keys(v).filter(k=>v[k]!==undefined).sort().map(k=>JSON.stringify(k)+":"+canon(v[k])).join(",")+"}":JSON.stringify(v===undefined?null:v);
 const clone=o=>JSON.parse(JSON.stringify(o));
 const uuid=()=>crypto.randomUUID?crypto.randomUUID():"10000000-1000-4000-8000-100000000000".replace(/[018]/g,c=>(c^crypto.getRandomValues(new Uint8Array(1))[0]&15>>c/4).toString(16));
 const pendK=id=>"lebna.pend."+id,sheetOpen=()=>$$(".sheet.on").length>0;
 const isDirty=P=>{const m=meta.get(P);return!m||(m.role==="mgr"&&JSON.stringify(P)!==m.saved)};
 const dirty=()=>DB.projects.some(isDirty);
 function status(s){S.st=s;const el=$("#syncSt");if(!el)return;el.textContent={ok:"✓ محفوظ",save:"بيحفظ…",load:"بيحمّل…",off:"⚠ مفيش نت",err:"⚠ ما اتحفظش",view:"بتشوف بس"}[s]||"";el.title=s==="off"?"اللي بتسجله بيتحفظ على الموبايل، وبيتبعت أول ما النت يرجع":"";el.className="sst "+s}
 /* ---- ملخص بالكلام لحاجات اتضافت (للتنبيه لو ما اتحفظتش) ---- */
 const LBL={exps:"مصروف",caps:"دفعة رأس مال",advs:"سلفة",dists:"توزيع",units:"وحدة",partners:"شريك",kpays:"سداد مورد",mpays:"رد للمدير",loans:"قرض",counts:"جرد خزنة",cancels:"إلغاء بيع",outs:"خروج شريك",items:"بند",payees:"جهة",boq:"سطر مقايسة",mats:"خامة"};
 function addedLines(base,local){const out=[];for(const k of DK){if(!LBL[k])continue;const b=new Set((base?.[k]||[]).map(x=>x.id||x.n));for(const x of local?.[k]||[]){if(b.has(x.id||x.n))continue;const v=x.amt??x.a??x.p;out.push(`${LBL[k]}${v!=null?" "+f(v):""}${x.desc||x.n?" ("+(x.desc||x.n)+")":x.it?" ("+iName(x.it)+")":""}${x.d?" يوم "+fd(x.d):""}`)}}return out}
 function keepRej(id,js,why,lines){try{const k="lebna.rej."+id,L=JSON.parse(localStorage.getItem(k)||"[]");L.unshift({at:new Date().toISOString(),why,lines:lines||[],js});localStorage.setItem(k,JSON.stringify(L.slice(0,20)))}catch(e){}rejBar()}
 const rejKeys=()=>Object.keys(localStorage).filter(k=>k.startsWith("lebna.rej."));
 function dl(name,obj){const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([JSON.stringify(obj,null,1)],{type:"application/json"}));a.download=name;document.body.append(a);a.click();a.remove()}
 function rejBar(){let b=$("#rejBar");const ks=rejKeys();if(!ks.length){if(b)b.remove();return}if(!b){b=document.createElement("div");b.id="rejBar";b.className="rejbar";$(".demo").after(b)}
  const C=ks.flatMap(k=>JSON.parse(localStorage.getItem(k)||"[]")),lines=C.flatMap(c=>c.lines||[]);
  b.innerHTML=`<b>⚠ فيه تعديلات ما اتحفظتش على السيرفر</b>${C[0]?.why?`<div class="s">السبب: ${esc(C[0].why)}</div>`:""}${lines.length?`<div>سجّل دول تاني:</div><ul>${lines.slice(0,8).map(l=>`<li>${esc(l)}</li>`).join("")}${lines.length>8?`<li>و${lines.length-8} كمان</li>`:""}</ul>`:'<div class="s">كانت تعديلات على حاجات موجودة. راجع آخر حاجة عملتها وسجّلها تاني.</div>'}<div class="btns"><button class="lnk" id="rejX">خلاص، سجّلتهم تاني</button><button class="lnk" id="rejDl">نزّل نسخة منهم</button></div>`}
 document.addEventListener("click",ev=>{if(ev.target.closest("#rejDl")){dl(`lebna-unsaved-${today()}.json`,rejKeys().map(k=>({project:k.slice(10),copies:JSON.parse(localStorage.getItem(k)||"[]").map(c=>({...c,js:undefined,data:JSON.parse(c.js)}))})));return}
  const x=ev.target.closest("#rejX");if(x){if(!x.dataset.armed){x.dataset.armed=1;x.textContent="متأكد؟ دوس تاني";return}rejKeys().forEach(k=>localStorage.removeItem(k));rejBar()}});
 /* ---- كل سجل فلوس ليه رقم تعريف ---- */
 function ensureIds(P){for(const k of KEYS)(P[k]||[]).forEach(x=>{if(x&&typeof x==="object"&&!x.id)x.id=nid(k.slice(0,2))})}
 /* ---- لو نسب الشركاء اتغيرت من أي شاشة، لازم يوصلهم تنبيه (السيرفر بيرفض من غيره) ---- */
 function autoNtf(P,base){if(!base)return;const bp=Object.fromEntries((base.partners||[]).map(p=>[p.id,p]));const ch=P.partners.some(p=>bp[p.id]&&((bp[p.id].pct??0)!==(p.pct??0)||!!bp[p.id].m!==!!p.m));if(!ch)return;
  const bn=new Set((base.ntf||[]).map(n=>n.id));if((P.ntf||[]).some(n=>!bn.has(n.id)))return;
  const old={},nw={};base.partners.forEach(p=>old[p.id]=p.pct||0);P.partners.forEach(p=>nw[p.id]=p.pct||0);
  const h={id:nid("sh"),d:today(),old,nw,capO:base.capT,capN:P.capT,why:"تعديل في الشركاء",by:mgrP(P)?.id||""},n={id:nid("nt"),sh:h.id,d:h.d,seen:{}};
  (P.shh||(P.shh=[])).push(h);(P.ntf||(P.ntf=[])).push(n);log("اتبعت تنبيه للشركاء بتغيير النسب",P,"النظام")}
 /* ---- حاجات الشركاء (تأكيد/موافقة/رفض/شاف) بتتطبق على نسخة المشروع ---- */
 function applyAct(P,a){const nm=pName(P,a.pid),isP=P.partners.some(p=>p.id===a.pid&&!p.m),skip=why=>log(`اتجاهل ${({conf:"تأكيد سلفة",ap:"موافقة على توزيع",rj:"رفض توزيع",ntfok:"شاف تنبيه"})[a.kind]||a.kind} من حساب ${nm}: ${why}`,P,"النظام");
  if(!isP)return skip("مبقاش شريك في المشروع");
  if(a.kind==="conf"){const x=P.advs.find(y=>y.id===a.ref);if(!x)return skip("السلفة اتمسحت");if(x.pid!==a.pid)return skip("السلفة مش بتاعته");if(x.ok)return;if(+a.amt!==x.a)return skip(`المبلغ اتغير من ${f(+a.amt)} لـ${f(x.a)}، لازم يأكد تاني`);x.ok=true;log(`أكّد استلام سلفة ${f(x.a)}`,P,nm)}
  else if(a.kind==="ntfok"){const n=(P.ntf||[]).find(y=>y.id===a.ref);if(!n)return skip("التنبيه مش موجود");n.seen=n.seen||{};if(!n.seen[a.pid]){n.seen[a.pid]=DB.tsAs.slice(0,10);log("شاف تنبيه تعديل النسب",P,nm)}}
  else if(a.kind==="ap"||a.kind==="rj"){const d=P.dists.find(y=>y.id===a.ref);if(!d)return skip("التوزيع اتمسح");if(d.done)return skip("التوزيع كان اتنفذ");if(d.wd)return skip("التوزيع اتسحب");
   if(a.kind==="ap"){if(+a.amt!==d.amt)return skip(`مبلغ التوزيع اتغير لـ${f(d.amt)}`);const net=d.psh?.[a.pid]?.net;if(String(a.note??"")!==String(net??""))return skip("تقسيمة التوزيع اتغيرت");if(d.ap[a.pid])return;d.ap[a.pid]=1;if(d.rj)delete d.rj[a.pid];log(`وافق على توزيع ${f(d.amt)}`,P,nm);if(allAp(P,d))execDist(d,"كل الشركاء وافقوا")}
   else{d.rj=d.rj||{};if(d.rj[a.pid]===a.note)return;d.rj[a.pid]=a.note||"";delete d.ap[a.pid];log(`رفض توزيع ${f(d.amt)}: ${a.note||""}`,P,nm)}}}
 function applyActs(P,acts){P.acts=P.acts||[];const done=new Set(P.acts),cur=DB.cur;DB.cur=DB.projects.indexOf(P);
  try{for(const a of acts||[]){if(done.has(a.id))continue;DB.actAs=pName(P,a.pid);DB.tsAs=cairoTs(a.at);try{applyAct(P,a)}catch(e){console.error(e)}P.acts.push(a.id)}}finally{DB.actAs=null;DB.tsAs=null;DB.cur=cur}}
 /* ---- التحميل ---- */
 const cacheK=()=>"lebna.cache."+(S.user?.id||"");
 function fix(P){["items","partners","caps","payees","units","exps","kpays","mpays","loans","shh","ntf","counts","cancels","outs","advs","dists","log","boq","mats"].forEach(k=>{if(!Array.isArray(P[k]))P[k]=k==="mats"?defMats():[]})}
 function useData(r,keepId){S.admin=!!r.admin;S.ids=new Map();const list=[];
  for(const x of r.projects){if(x.data.deleted)continue;const P=x.data;fix(P);
   let saved=JSON.stringify(P),data=P;
   if(x.role==="mgr"){const pd=JSON.parse(localStorage.getItem(pendK(x.id))||"null");
    if(pd&&pd.v===x.version&&pd.js!==saved){try{data=JSON.parse(pd.js)}catch(e){}}
    else if(pd&&pd.js!==saved){try{const loc=JSON.parse(pd.js),base=pd.base?JSON.parse(pd.base):null;const lines=addedLines(base,loc);if(base){const M=merge(base,loc,P);data=M.data;if(M.lost)keepRej(x.id,pd.js,"اتعدل من جهاز تاني قبل ما يتحفظ",[])}else keepRej(x.id,pd.js,"اتعدل من جهاز تاني قبل ما يتحفظ",lines)}catch(e){}localStorage.removeItem(pendK(x.id))}
    else if(pd)localStorage.removeItem(pendK(x.id))}
   meta.set(data,{id:x.id,v:x.version,saved,role:x.role,pid:x.partner_id,nacts:(x.acts||[]).length});S.ids.set(x.id,data);list.push({P:data,acts:x.acts})}
  DB.projects=list.map(x=>x.P);list.forEach(x=>applyActs(x.P,x.acts));
  const want=keepId||localStorage.getItem("lebna.cur");const i=DB.projects.findIndex(P=>meta.get(P).id===want);DB.cur=i>=0?i:0;
  S.loaded=true;S.members={};S.audit={}}
 async function load(keepId){status("load");let r=await rpc("lebna_load");
  if(!r.projects.length&&!r.admin){const adm=await rpc("lebna_bootstrap");if(adm)r=await rpc("lebna_load")}
  try{localStorage.setItem(cacheK(),JSON.stringify(r))}catch(e){}
  S.offline=false;useData(r,keepId);status(DB.projects.some(P=>meta.get(P).role==="mgr")?"ok":"view")}
 /* ---- دمج: لو المشروع اتعدل من جهاز تاني، الحاجات الجديدة اللي هنا بتتضاف فوق نسخة السيرفر ---- */
 function merge(base,local,srv){const M=clone(srv);let lost=false;
  for(const k of DK){const bi=new Map((base[k]||[]).map(x=>[x.id||x.n,x])),si=new Set((M[k]||[]).map(x=>x.id||x.n)),li=new Set();
   for(const x of local[k]||[]){const id=x.id||x.n;li.add(id);if(!bi.has(id)){if(!si.has(id))(M[k]||(M[k]=[])).push(clone(x))}else if(canon(bi.get(id))!==canon(x))lost=true}
   for(const id of bi.keys())if(!li.has(id))lost=true}
  const top=o=>canon(Object.fromEntries(Object.entries(o).filter(([k,v])=>!Array.isArray(v)&&k!=="acts")));if(top(base)!==top(local))lost=true;
  const nNew=(local.log||[]).length-(base.log||[]).length;if(nNew>0)M.log=[...local.log.slice(0,nNew),...(M.log||[])];
  return{data:M,lost}}
 async function resolveConflict(P,m,js){const srv=await rpc("lebna_get",{p_id:m.id});if(!srv)throw new Error("LEBNA_DENIED");
  if(canon(srv.data)===canon(JSON.parse(js))){m.v=srv.version;m.saved=js;localStorage.removeItem(pendK(m.id));return}
  const base=JSON.parse(m.saved),loc=JSON.parse(js),R=merge(base,loc,srv.data);
  if(R.lost)keepRej(m.id,js,"المشروع اتعدل من جهاز تاني في نفس الوقت، والتعديلات على حاجات موجودة ما اتحفظتش",[]);
  const idx=DB.projects.indexOf(P);fix(R.data);const nm={...m,v:srv.version,saved:JSON.stringify(srv.data),nacts:(srv.acts||[]).length};
  meta.set(R.data,nm);S.ids.set(m.id,R.data);if(idx>=0)DB.projects[idx]=R.data;applyActs(R.data,srv.acts);localStorage.removeItem(pendK(m.id));
  render();toast(R.lost?"المشروع اتعدل من جهاز تاني. الحاجات الجديدة اللي سجلتها اتضافت، بس فيه تعديلات محتاج تعيدها (فوق)":"المشروع اتعدل من جهاز تاني، واللي سجلته اتضاف فوقه ✓")}
 /* ---- الحفظ: المدير بس، بعد أي تعديل ---- */
 function writePend(P){const m=meta.get(P);if(!m||m.role!=="mgr")return;const js=JSON.stringify(P);if(js===m.saved)return;try{localStorage.setItem(pendK(m.id),JSON.stringify({v:m.v,js,base:m.saved}))}catch(e){}}
 async function saveOne(P){let m=meta.get(P);
  if(!m){if(!S.admin)return false;status("save");ensureIds(P);if(!newIds.has(P))newIds.set(P,uuid());const js=JSON.stringify(P),r=await rpc("lebna_create_project",{p_data:JSON.parse(js),p_id:newIds.get(P)});
   meta.set(P,{id:r.id,v:r.version,saved:r.existed?"":js,role:"mgr",pid:null,nacts:0});S.ids.set(r.id,P);return true}
  if(m.role!=="mgr")return false;if(JSON.stringify(P)===m.saved){localStorage.removeItem(pendK(m.id));return false}
  ensureIds(P);autoNtf(P,JSON.parse(m.saved||"null"));
  const js=JSON.stringify(P);status("save");writePend(P);
  try{const v=await rpc("lebna_save",{p_id:m.id,p_data:JSON.parse(js),p_base:m.v});m.v=v;m.saved=js;localStorage.removeItem(pendK(m.id));return true}
  catch(e){const c=code(e);if(c==="NET")throw e;
   if(c==="LEBNA_CONFLICT"){if(sheetOpen()){S.later=1;return false}await resolveConflict(P,m,js);return true}
   if(["LEBNA_LOG","LEBNA_DENIED","LEBNA_TERMS","LEBNA_BAD_DATA"].includes(c)){keepRej(m.id,js,msg(e),addedLines(JSON.parse(m.saved||"{}"),JSON.parse(js)));localStorage.removeItem(pendK(m.id));S.needReload=msg(e);return true}
   throw e}}
 async function sync(){if(S.busy||!S.user||!S.loaded||S.offline&&!navigator.onLine)return;if(Date.now()<S.backoff)return;S.busy=true;let any=false,err=null;
  try{if(S.offline){await reload();return}
   if(S.needReload){if(sheetOpen())return;const w=S.needReload;S.needReload=null;status("err");toast(w+". رجعت لآخر نسخة محفوظة، واللي ما اتحفظش مكتوب فوق");await reload();return}
   for(const P of [...DB.projects]){try{if(await saveOne(P))any=true}catch(e){if(code(e)==="NET"){status("off");return}err=e;console.error(e)}}
   for(const[id,P]of[...S.ids]){if(DB.projects.includes(P))continue;const m=meta.get(P);S.ids.delete(id);if(m.role!=="mgr")continue;any=true;
    const d=JSON.parse(m.saved);d.deleted=true;d.log.unshift([nowTs(),mgrP(d)?.n||"المدير","مسح المشروع"]);try{await rpc("lebna_save",{p_id:id,p_data:d,p_base:m.v})}catch(e){S.needReload=msg(e)}}
   if(S.needReload&&!sheetOpen()){const w=S.needReload;S.needReload=null;status("err");toast(w+". رجعت لآخر نسخة محفوظة، واللي ما اتحفظش مكتوب فوق");await reload();return}
   if(err){S.fails++;S.backoff=Date.now()+Math.min(120000,4000*2**S.fails);status("err");toast(msg(err))}else{S.fails=0;if(any||["off","err","save"].includes(S.st))status(dirty()?"save":"ok")}}
  finally{S.busy=false}}
 async function reload(){const P=pr(),id=P&&meta.get(P)?.id;try{await load(id);render()}catch(e){status(code(e)==="NET"?"off":"err")}}
 /* ---- متابعة التغييرات (شريك وافق، أو المدير عدّل من جهاز تاني) ---- */
 async function poll(){if(!S.user||!S.loaded||S.busy||document.hidden)return;if(sheetOpen()||dirty())return;S.lastPoll=Date.now();
  try{if(S.offline)return void await reload();const r=await rpc("lebna_peek");let ch=false;
   for(const x of r){const P=S.ids.get(x.id),m=P&&meta.get(P);if(!m){ch=true;break}if(x.version!==m.v||x.acts!==m.nacts)ch=true}
   if(r.length!==S.ids.size)ch=true;if(ch)await reload();else if(S.st==="off")status(DB.projects.some(P=>meta.get(P)?.role==="mgr")?"ok":"view")}catch(e){if(code(e)==="NET")status("off")}}
 /* ---- الشريك بيبعت تأكيد/موافقة/رفض، بالمبلغ اللي قدامه ---- */
 function act(kind,ref,note,amt){const P=pr(),m=meta.get(P);if(!m||m.role!=="view")return;
  rpc("lebna_act",{p_id:m.id,p_kind:kind,p_ref:ref,p_note:note||null,p_amt:amt??null}).then(id=>{(P.acts=P.acts||[]).push(id);m.nacts++}).catch(e=>{toast(msg(e)+"، ما اتبعتش. جرب تاني");reload()})}
 /* ---- قبل وبعد كل رسم للشاشة ---- */
 function pre(){const P=pr(),m=P&&meta.get(P);DB.role=m?m.role:(S.admin?"mgr":"view");if(m&&m.pid)DB.who=m.pid;document.body.classList.toggle("view",DB.role==="view");const id=m?.id;if(id)localStorage.setItem("lebna.cur",id)}
 function post(){acctBox();srvBox();emptyBox();const P=pr();if(P&&meta.get(P)?.role==="mgr"&&isDirty(P)){writePend(P);if(S.st!=="off")status("save")}clearTimeout(S.t);S.t=setTimeout(sync,600)}
 function renderErr(e){console.error(e);toast("في مشكلة في عرض جزء من البيانات. البيانات نفسها محفوظة")}
 /* ---- أول مرة: مفيش مشاريع ---- */
 function emptyBox(){if(DB.projects.length)return;const el=$("#projects");if(!el||!S.loaded)return;
  el.innerHTML=S.admin?`<div class="card"><h3>أهلاً بيك في لبنة</h3><p class="s">مفيش مشاريع لسه. اعمل مشروع جديد، أو استورد مشروع من ملف (زي ملف قطعة 1 اللي اتبعتلك، أو نسخة احتياطية).</p><div class="btns"><button class="btn" id="newProj">+ مشروع جديد</button><button class="btn ghost" id="impProj">⬆ استورد من ملف</button></div></div>`:"";
  if(location.hash&&location.hash!=="#projects")location.hash="projects"}
 /* ---- استيراد مشروع من ملف ---- */
 document.addEventListener("click",ev=>{if(!ev.target.closest("#impProj"))return;if(!S.admin){toast("ده لصاحب التطبيق بس");return}
  const inp=document.createElement("input");inp.type="file";inp.accept=".json,application/json";inp.onchange=async()=>{const fl=inp.files[0];if(!fl)return;
   try{const j=JSON.parse(await fl.text());let L=[];
    if(j.kind==="project"&&j.project)L=[{data:j.project,imp:false}];
    else if(Array.isArray(j.projects))L=j.projects.map(x=>({data:x.project?.data||x,imp:true})).filter(x=>x.data&&x.data.name);
    if(!L.length)throw new Error("الملف ده مش ملف مشروع من لبنة");
    for(const x of L){const d=clone(x.data);delete d.deleted;d.acts=[];if(x.imp)d.imported={at:nowTs(),file:fl.name};fix(d);ensureIds(d);
     const r=await rpc("lebna_create_project",{p_data:d,p_id:uuid()});meta.set(d,{id:r.id,v:r.version,saved:JSON.stringify(d),role:"mgr",pid:null,nacts:0});S.ids.set(r.id,d);DB.projects.push(d)}
    DB.cur=DB.projects.length-1;toast(`اتستورد ${L.length===1?"المشروع":L.length+" مشاريع"} ✓`);location.hash="home";render();route()}
   catch(e){toast(e.message&&!/LEBNA/.test(e.message)?e.message:msg(e))}};inp.click()});
 /* ---- سجل السيرفر المقفول (للكل) ---- */
 function srvBox(){const el=$("#srvLog");if(!el)return;const P=pr(),m=P&&meta.get(P);if(!m){el.innerHTML="";return}
  const L=S.audit[m.id],line=r=>{const t=r.entry?.[2]||"",parts=t.split("، "),long=parts.length>3;return`<div class="it"><div><div class="t" style="font-weight:500">${esc(long?parts.slice(0,3).join("، "):t)}${long?`<details class="more"><summary>+ كمان ${parts.length-3}</summary>${esc(parts.slice(3).join("، "))}</details>`:""}</div><div class="s">${r.source==="log"?esc((r.entry?.[1]||r.who)+" · اتسجل من حساب "+r.who):esc(r.who)} · ${esc(cairoTs(r.at))}</div></div></div>`};
  el.innerHTML=`<div class="flex"><h3 style="margin:0">سجل السيرفر المقفول</h3><button class="lnk" id="srvLoad">${L?"حدّث":"اعرضه"}</button></div><p class="s" style="margin:4px 0 8px">كل تعديل في الفلوس (قبل ← بعد)، وكل موافقة شريك من حسابه. محدش يقدر يعدله أو يمسحه، ولا المدير.</p>`+(L?(L.length?`<div class="list">${L.map(line).join("")}</div>`:'<p class="s">فاضي.</p>'):"")}
 document.addEventListener("click",ev=>{if(!ev.target.closest("#srvLoad"))return;const m=meta.get(pr());if(!m)return;rpc("lebna_audit",{p_id:m.id,p_limit:300}).then(r=>{S.audit[m.id]=r||[];srvBox()}).catch(e=>toast(msg(e)))});
 /* ---- تصدير كامل من السيرفر (المدير والشركاء) ---- */
 document.addEventListener("click",ev=>{if(!ev.target.closest("#expAll"))return;ev.stopImmediatePropagation();ev.preventDefault();
  (async()=>{try{toast("بيجهز الملف…");const out=[];for(const P of DB.projects){const m=meta.get(P);if(m)out.push(await rpc("lebna_export",{p_id:m.id}))}
   dl(`lebna-${today()}.json`,{app:"لبنة",exported:nowTs(),by:S.user.email,projects:out});toast("اتنزل ملف بكل البيانات ✓ احفظه في مكان آمن")}catch(e){toast(msg(e))}})()},true);
 /* ---- حسابات دخول الشركاء (المدير) ---- */
 /* اسم دخول من غير إيميل: ahmed = ahmed@lebna.app */
 const UD="@lebna.app",toEm=x=>{x=x.trim();return x.includes("@")?x:x.toLowerCase()+UD},unm=e=>(e||"").toLowerCase().endsWith(UD)?e.slice(0,-UD.length):(e||"");
 const tmpPw=()=>{const a="abcdefghjkmnpqrstuvwxyz23456789";return Array.from(crypto.getRandomValues(new Uint8Array(10)),b=>a[b%a.length]).join("")};
 function acctBox(){const el=$("#acctBox");if(!el)return;const P=pr(),m=P&&meta.get(P);if(!m||m.role!=="mgr"){el.innerHTML="";el.hidden=true;return}el.hidden=false;
  const L=S.members[m.id];if(!L){el.innerHTML='<h3>دخول الشركاء على التطبيق</h3><p class="s">بيحمّل…</p>';if(!S.mload){S.mload=1;rpc("lebna_members",{p_id:m.id}).then(r=>{S.members[m.id]=r||[]}).catch(e=>{S.members[m.id]=[];toast(msg(e))}).finally(()=>{S.mload=0;acctBox()})}return}
  const rows=L.filter(x=>x.role==="view");
  el.innerHTML=`<h3>دخول الشركاء على التطبيق</h3><p class="s" style="margin:2px 0 6px">كل شريك بيدخل بحسابه ويشوف المشروع، ويأكد السلف ويوافق على التوزيعات. عشان تضيف شريك:</p>
  <ol class="s steps"><li>في Supabase افتح <bdi dir="ltr">Authentication › Users › Add user › Create new user</bdi></li><li>في خانة الإيميل اكتب اسم دخول بالإنجليزي وبعده <bdi dir="ltr">@lebna.app</bdi>، زي <bdi dir="ltr">ahmed@lebna.app</bdi>. اكتب كلمة سر مؤقتة، وعلّم على <bdi dir="ltr">Auto Confirm User</bdi></li><li>دوس "+ ربط حساب شريك" هنا، وابعتله اسم الدخول (<bdi dir="ltr">ahmed</bdi> بس) وكلمة السر المؤقتة. أول ما يدخل هيختار كلمة سر بتاعته</li></ol>
  ${rows.length?`<div class="list">${rows.map(x=>`<div class="it"><div><div class="t">${esc(pName(P,x.partner_id))}</div><div class="s"><bdi dir="ltr">${esc(unm(x.email))}</bdi></div></div><div class="btns" style="margin:0"><button class="lnk" data-tmppw="${esc(x.user_id)}">كلمة سر مؤقتة</button><button class="lnk del" data-unlink="${esc(x.user_id)}">شيل الدخول</button></div></div>`).join("")}</div>`:'<p class="s">لسه مفيش شريك مربوط بحساب.</p>'}
  <button class="btn ghost" id="linkAcc" style="margin-top:8px">+ ربط حساب شريك</button>`}
 document.addEventListener("click",ev=>{const P=pr(),m=P&&meta.get(P);
  if(ev.target.closest("#linkAcc")){if(!m||m.role!=="mgr")return;const taken=new Set((S.members[m.id]||[]).map(x=>x.partner_id)),opts=P.partners.filter(p=>!p.m&&!taken.has(p.id));if(!opts.length){toast("كل الشركاء مربوطين بحسابات");return}
   form("ربط حساب شريك",`<label for="g1">اسم دخول الشريك (أو إيميله)</label><input id="g1" type="text" dir="ltr" autocomplete="off" autocapitalize="none" spellcheck="false" placeholder="ahmed"><label for="g2">الشريك</label><select id="g2">${opts.map(p=>`<option value="${esc(p.id)}">${esc(p.n)}</option>`).join("")}</select><div class="hint">راجع الاسم واسم الدخول كويس: الشريك ده هيقدر يوافق على التوزيعات باسمه.</div>`,()=>{const raw=$("#g1").value.trim();if(!raw.includes("@")&&!/^[A-Za-z0-9._-]{2,}$/.test(raw))return bad("g1","اسم الدخول بالحروف الإنجليزي والأرقام بس، من غير مسافات");const em=toEm(raw);if(!/^\S+@\S+\.\S+$/.test(em))return bad("g1","اكتب اسم دخول أو إيميل صحيح");const pid=$("#g2").value;
    rpc("lebna_link",{p_id:m.id,p_email:em,p_partner:pid}).then(()=>{$("#sForm").classList.remove("on");delete S.members[m.id];toast(`اتربط ${pName(P,pid)} ✓ يقدر يدخل دلوقتي`);acctBox()}).catch(e=>bad(code(e)==="LEBNA_NO_PARTNER"?"g2":"g1",msg(e)));return false},"ربط");return}
  const tp=ev.target.closest("[data-tmppw]");if(tp){if(!m||m.role!=="mgr")return;const uid=tp.dataset.tmppw,row=(S.members[m.id]||[]).find(x=>x.user_id===uid),pw=tmpPw();
   form("كلمة سر مؤقتة لـ"+pName(P,row?.partner_id),`<p style="margin:0">لو ${esc(pName(P,row?.partner_id))} نسي كلمة السر. هتتغير لـ:</p><p style="font-size:22px;font-weight:700;margin:10px 0" dir="ltr">${pw}</p><p class="s">ابعتهاله، وأول ما يدخل بيها هيختار كلمة سر جديدة. ده بيتسجل في سجل السيرفر.</p>`,()=>{rpc("lebna_reset_password",{p_id:m.id,p_user:uid,p_temp:pw}).then(()=>{$("#sForm").classList.remove("on");toast("اتغيرت ✓ ابعتهاله دلوقتي: "+pw)}).catch(e=>toast(msg(e)));return false},"غيّرها");return}
  const u=ev.target.closest("[data-unlink]");if(u){if(!m||m.role!=="mgr")return;const uid=u.dataset.unlink;if(!u.dataset.armed){u.dataset.armed=1;u.textContent="متأكد؟ دوس تاني";u.style.fontWeight="700";return}rpc("lebna_unlink",{p_id:m.id,p_user:uid}).then(()=>{delete S.members[m.id];toast("اتشال الدخول ✓");acctBox()}).catch(e=>toast(msg(e)))}});
 /* ---- الدخول وكلمة السر ---- */
 function showLogin(err){document.body.classList.add("noauth");$("#pwBox").hidden=true;$("#login").hidden=false;$("#lgErr").textContent=err||"";setTimeout(()=>$("#lgEmail")?.focus(),50)}
 function showPw(first){document.body.classList.add("noauth");$("#login").hidden=true;$("#pwBox").hidden=false;$("#pwTitle").textContent=first?"اختار كلمة سر بتاعتك":"غيّر كلمة السر";$("#pwCancel").hidden=!!first;$("#pwErr").textContent="";setTimeout(()=>$("#pwNew")?.focus(),50)}
 $("#lgForm").onsubmit=async ev=>{ev.preventDefault();const em=toEm($("#lgEmail").value),pw=$("#lgPass").value;if(!$("#lgEmail").value.trim()||!pw){$("#lgErr").textContent="اكتب اسم الدخول وكلمة السر";return}
  const b=$("#lgBtn");b.disabled=true;b.textContent="بيدخل…";$("#lgErr").textContent="";
  try{const{data,error}=await SB.auth.signInWithPassword({email:em,password:pw});if(error)throw error;S.user=data.user;await afterAuth()}
  catch(e){$("#lgErr").textContent=/Invalid login/i.test(e.message)?"اسم الدخول أو كلمة السر غلط":(code(e)==="NET"?"مفيش نت":"ما عرفناش ندخل: "+e.message)}
  finally{b.disabled=false;b.textContent="دخول"}};
 $("#pwForm").onsubmit=async ev=>{ev.preventDefault();const a=$("#pwNew").value,b=$("#pwNew2").value;if(a.length<8){$("#pwErr").textContent="كلمة السر لازم 8 حروف أو أكتر";return}if(a!==b){$("#pwErr").textContent="الكلمتين مش زي بعض";return}
  const bt=$("#pwBtn");bt.disabled=true;try{const{data,error}=await SB.auth.updateUser({password:a,data:{pw_set:true}});if(error)throw error;S.user=data.user;$("#pwNew").value=$("#pwNew2").value="";toast("اتغيرت كلمة السر ✓");await afterAuth(true)}
  catch(e){$("#pwErr").textContent=/same/i.test(e.message)?"اختار كلمة سر غير القديمة":(code(e)==="NET"?"مفيش نت":"ما اتغيرتش: "+e.message)}finally{bt.disabled=false}};
 $("#pwCancel").onclick=()=>{$("#pwBox").hidden=true;document.body.classList.remove("noauth")};
 $("#pwLink").onclick=()=>showPw(false);
 $("#outBtn").onclick=async()=>{if(dirty()&&navigator.onLine){toast("استنى لحد ما يتحفظ");sync();return}await SB.auth.signOut();localStorage.removeItem("lebna.cur");location.reload()};
 async function afterAuth(skipPw){if(!skipPw&&S.user&&!S.user.user_metadata?.pw_set){showPw(true);return}if(S.loaded){$("#pwBox").hidden=true;document.body.classList.remove("noauth");return}await start()}
 async function start(){document.body.classList.remove("noauth");$("#login").hidden=true;$("#pwBox").hidden=true;$("#uMail").textContent=unm(S.user.email);
  try{await load()}catch(e){
   if(code(e)==="NET"){const c=localStorage.getItem(cacheK());if(c){useData(JSON.parse(c));S.offline=true;status("off");toast("مفيش نت: بتشوف آخر نسخة اتحملت، واللي هتسجله هيتبعت لما النت يرجع")}else{showLogin("مفيش نت. أول مرة لازم يبقى فيه نت");return}}
   else{showLogin(msg(e));return}}
  if(!DB.projects.length&&!S.admin){document.body.classList.add("empty");$("#emptyMsg").hidden=false;status("");return}
  render();route();rejBar();
  if(!S.timers.length){S.timers.push(setInterval(sync,4000),setInterval(poll,60000));
   addEventListener("online",()=>{S.backoff=0;sync();setTimeout(poll,1500)});addEventListener("offline",()=>status("off"));
   document.addEventListener("visibilitychange",()=>{if(document.hidden){DB.projects.forEach(writePend)}else if(Date.now()-S.lastPoll>20000)poll()});
   addEventListener("pagehide",()=>DB.projects.forEach(writePend));
   addEventListener("beforeunload",e=>{DB.projects.forEach(writePend);if(dirty()&&navigator.onLine){e.preventDefault();e.returnValue=""}})}}
 async function boot(){const th=localStorage.getItem("lebna.theme");if(th&&["auto","light","dark"].includes(th))DB.theme=th;applyTheme();DB.projects=[];
  if("serviceWorker"in navigator)navigator.serviceWorker.register("sw.js").catch(()=>{});
  const{data:{session}}=await SB.auth.getSession();if(!session){showLogin();return}S.user=session.user;await afterAuth()}
 SB.auth.onAuthStateChange((ev,session)=>{if(ev==="SIGNED_OUT"&&S.loaded)location.reload();if(ev==="PASSWORD_RECOVERY"&&session){S.user=session.user;showPw(true)}});
 return{boot,pre,post,act,sync,renderErr,meta,S,rpc}})();
