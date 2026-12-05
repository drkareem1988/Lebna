/* ===== لبنة: الربط بالسيرفر (Supabase) ===== */
const LB=(()=>{
 const CFG=window.LEBNA_CFG,SB=supabase.createClient(CFG.url,CFG.key,{auth:{persistSession:true,autoRefreshToken:true,storageKey:"lebna.auth"}});
 const meta=new WeakMap(),S={admin:false,user:null,busy:false,st:"",ids:new Map(),members:{},timers:[],loaded:false,lastPoll:0};
 const ERR={LEBNA_NO_REF:"الحاجة دي مبقتش موجودة أو اتنفذت",LEBNA_DENIED:"مش مسموحلك تعمل ده",LEBNA_CONFLICT:"المشروع اتعدل من جهاز تاني",LEBNA_LOG:"سجل التعديلات مينفعش يتغير",LEBNA_NO_USER:"مفيش حساب بالإيميل ده. اعمله الأول من Supabase",LEBNA_NO_PARTNER:"اختار شريك من المشروع",LEBNA_TAKEN:"الشريك ده مربوط بحساب تاني. شيله الأول",LEBNA_SELF:"ده حسابك انت (المدير)",LEBNA_NOTE:"اكتب السبب",LEBNA_RATE:"كتير قوي في ساعة. استنى شوية",LEBNA_BAD_DATA:"البيانات كبيرة أو فيها مشكلة",LEBNA_AUTH:"لازم تسجل دخول"};
 const code=e=>{const m=String(e?.message||e||"");if(m.includes("LEBNA_TERMS"))return"LEBNA_TERMS";if(m.includes("LEBNA_BAD_DATA"))return"LEBNA_BAD_DATA";const k=Object.keys(ERR).find(x=>m.includes(x));return k||(/fetch|network|Failed|timeout|offline/i.test(m)?"NET":"X")};
 const msg=e=>{const t=String(e?.message||e||""),m=t.match(/LEBNA_(TERMS|BAD_DATA): *(.+)/);if(m)return(m[1]==="TERMS"?"السيرفر رفض: ":"بيانات غلط: ")+m[2];return ERR[code(e)]||(code(e)==="NET"?"مفيش نت":"حصلت مشكلة: "+t.slice(0,80))};
 async function rpc(fn,args){if(!navigator.onLine)throw new Error("offline");const{data,error}=await SB.rpc(fn,args||{});if(error)throw new Error(error.message||error.code);return data}
 const cairoTs=iso=>{const x=new Intl.DateTimeFormat("en-CA",{timeZone:"Africa/Cairo",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).formatToParts(new Date(iso)).reduce((a,p)=>(a[p.type]=p.value,a),{});return`${x.year}-${x.month}-${x.day} ${x.hour}:${x.minute}`};
 const pendK=id=>"lebna.pend."+id;
 function keepRej(id,js,why){try{const k="lebna.rej."+id,L=JSON.parse(localStorage.getItem(k)||"[]");L.unshift({at:new Date().toISOString(),why,js});localStorage.setItem(k,JSON.stringify(L.slice(0,5)))}catch(e){}rejBar()}
 const rejKeys=()=>Object.keys(localStorage).filter(k=>k.startsWith("lebna.rej."));
 function dl(name,obj){const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([JSON.stringify(obj,null,1)],{type:"application/json"}));a.download=name;document.body.append(a);a.click();a.remove()}
 function rejBar(){let b=$("#rejBar");const ks=rejKeys();if(!ks.length){if(b)b.remove();return}if(!b){b=document.createElement("div");b.id="rejBar";b.className="rejbar";$(".demo").after(b)}
  const n=ks.reduce((s,k)=>s+JSON.parse(localStorage.getItem(k)||"[]").length,0);b.innerHTML=`⚠ فيه ${n} نسخة تعديلات ما اتحفظتش على السيرفر. <button class="lnk" id="rejDl">نزّلها</button> <button class="lnk" id="rejX">خلاص مش محتاجها</button>`}
 document.addEventListener("click",ev=>{if(ev.target.closest("#rejDl")){dl(`lebna-unsaved-${today()}.json`,rejKeys().map(k=>({project:k.slice(10),copies:JSON.parse(localStorage.getItem(k)||"[]").map(c=>({...c,js:undefined,data:JSON.parse(c.js)}))})));$("#rejX").dataset.ok=1;return}
  const x=ev.target.closest("#rejX");if(x){if(!x.dataset.ok&&!x.dataset.armed){x.dataset.armed=1;x.textContent="متأكد؟ هتتمسح من الجهاز. دوس تاني";return}rejKeys().forEach(k=>localStorage.removeItem(k));rejBar()}});
 function status(s){S.st=s;const el=$("#syncSt");if(!el)return;el.textContent={ok:"✓ محفوظ",save:"بيحفظ…",load:"بيحمّل…",off:"⚠ مفيش نت، هيتحفظ لما يرجع",err:"⚠ ما اتحفظش",view:"عرض بس"}[s]||"";el.className="sst "+s}
 /* ---- حاجات الشركاء (تأكيد/موافقة/رفض/شاف) بتتطبق على نسخة المشروع ---- */
 function applyAct(P,a){const nm=pName(P,a.pid),isP=P.partners.some(p=>p.id===a.pid&&!p.m),skip=why=>log(`اتجاهل ${({conf:"تأكيد سلفة",ap:"موافقة على توزيع",rj:"رفض توزيع",ntfok:"شاف تنبيه"})[a.kind]||a.kind} من حساب ${nm}: ${why}`,P,"النظام");
  if(!isP)return skip("مبقاش شريك في المشروع");
  if(a.kind==="conf"){const x=P.advs.find(y=>y.id===a.ref);if(!x)return skip("السلفة اتمسحت");if(x.pid!==a.pid)return skip("السلفة مش بتاعته");if(x.ok)return;if(+a.amt!==x.a)return skip(`المبلغ اتغير من ${f(+a.amt)} لـ${f(x.a)}، لازم يأكد تاني`);x.ok=true;log(`أكّد استلام سلفة ${f(x.a)}`,P,nm)}
  else if(a.kind==="ntfok"){const n=(P.ntf||[]).find(y=>y.id===a.ref);if(!n)return skip("التنبيه مش موجود");n.seen=n.seen||{};if(!n.seen[a.pid]){n.seen[a.pid]=DB.tsAs.slice(0,10);log("شاف تنبيه تعديل النسب",P,nm)}}
  else if(a.kind==="ap"||a.kind==="rj"){const d=P.dists.find(y=>y.id===a.ref);if(!d)return skip("التوزيع اتمسح");if(d.done)return skip("التوزيع كان اتنفذ");if(d.wd)return skip("التوزيع اتسحب");
   if(a.kind==="ap"){if(+a.amt!==d.amt)return skip(`مبلغ التوزيع اتغير لـ${f(d.amt)}`);if(d.ap[a.pid])return;d.ap[a.pid]=1;if(d.rj)delete d.rj[a.pid];log(`وافق على توزيع ${f(d.amt)}`,P,nm);if(allAp(P,d))execDist(d,"كل الشركاء وافقوا")}
   else{d.rj=d.rj||{};if(d.rj[a.pid]===a.note)return;d.rj[a.pid]=a.note||"";delete d.ap[a.pid];log(`رفض توزيع ${f(d.amt)}: ${a.note||""}`,P,nm)}}}
 function applyActs(P,acts){P.acts=P.acts||[];const done=new Set(P.acts),cur=DB.cur;DB.cur=DB.projects.indexOf(P);
  try{for(const a of acts){if(done.has(a.id))continue;DB.actAs=pName(P,a.pid);DB.tsAs=cairoTs(a.at);try{applyAct(P,a)}catch(e){console.error(e)}P.acts.push(a.id)}}finally{DB.actAs=null;DB.tsAs=null;DB.cur=cur}}
 /* ---- التحميل ---- */
 async function load(keepId){status("load");let r=await rpc("lebna_load");
  if(!r.projects.length&&!S.loaded){const adm=await rpc("lebna_bootstrap");if(adm){const seed=JSON.parse(JSON.stringify(P1));seed.acts=[];await rpc("lebna_create_project",{p_data:seed});r=await rpc("lebna_load")}}
  S.admin=!!r.admin;S.ids=new Map();const list=[];
  for(const x of r.projects){if(x.data.deleted)continue;const P=x.data;
   ["items","partners","caps","payees","units","exps","kpays","mpays","loans","shh","ntf","counts","cancels","outs","advs","dists","log","boq","mats"].forEach(k=>{if(!Array.isArray(P[k]))P[k]=k==="mats"?defMats():[]});
   let saved=JSON.stringify(P),data=P;
   if(x.role==="mgr"){const pd=JSON.parse(localStorage.getItem(pendK(x.id))||"null");if(pd&&pd.v===x.version&&pd.js!==saved){try{data=JSON.parse(pd.js)}catch(e){}}else if(pd){if(pd.js!==saved)keepRej(x.id,pd.js,"اتعدل من جهاز تاني قبل ما يتحفظ");localStorage.removeItem(pendK(x.id))}}
   meta.set(data,{id:x.id,v:x.version,saved,role:x.role,pid:x.partner_id,nacts:x.acts.length});S.ids.set(x.id,data);list.push({P:data,acts:x.acts})}
  DB.projects=list.map(x=>x.P);list.forEach(x=>applyActs(x.P,x.acts));
  const want=keepId||localStorage.getItem("lebna.cur");const i=DB.projects.findIndex(P=>meta.get(P).id===want);DB.cur=i>=0?i:0;
  S.loaded=true;S.members={};status(DB.projects.some(P=>meta.get(P).role==="mgr")?"ok":"view")}
 /* ---- الحفظ: المدير بس، بعد أي تعديل ---- */
 async function saveOne(P){let m=meta.get(P);
  if(!m){if(!S.admin)return false;status("save");const js=JSON.stringify(P),r=await rpc("lebna_create_project",{p_data:JSON.parse(js)});meta.set(P,{id:r.id,v:r.version,saved:js,role:"mgr",pid:null,nacts:0});S.ids.set(r.id,P);return true}
  if(m.role!=="mgr")return false;const js=JSON.stringify(P);if(js===m.saved){localStorage.removeItem(pendK(m.id));return false}
  status("save");try{localStorage.setItem(pendK(m.id),JSON.stringify({v:m.v,js}))}catch(e){}
  try{const v=await rpc("lebna_save",{p_id:m.id,p_data:JSON.parse(js),p_base:m.v});m.v=v;m.saved=js;localStorage.removeItem(pendK(m.id));return true}
  catch(e){const c=code(e);if(c==="NET")throw e;
   if(["LEBNA_CONFLICT","LEBNA_LOG","LEBNA_DENIED","LEBNA_TERMS","LEBNA_BAD_DATA"].includes(c)){keepRej(m.id,js,msg(e));localStorage.removeItem(pendK(m.id));S.needReload=msg(e);return true}
   throw e}}
 async function sync(){if(S.busy||!S.user||!S.loaded)return;S.busy=true;let any=false,err=null;
  try{for(const P of [...DB.projects]){try{if(await saveOne(P))any=true}catch(e){if(code(e)==="NET"){status("off");return}err=e;console.error(e)}}
   for(const[id,P]of[...S.ids]){if(DB.projects.includes(P))continue;const m=meta.get(P);S.ids.delete(id);if(m.role!=="mgr")continue;any=true;
    const d=JSON.parse(m.saved);d.deleted=true;d.log.unshift([nowTs(),mgrP(d)?.n||"المدير","مسح المشروع"]);try{await rpc("lebna_save",{p_id:id,p_data:d,p_base:m.v})}catch(e){toast(msg(e));S.needReload=S.needReload||msg(e)}}
   if(S.needReload){const w=S.needReload;S.needReload=null;status("err");toast(w+". رجعت لآخر نسخة محفوظة، وتعديلاتك اتحفظت على الجهاز");await reload();return}
   if(err){status("err");toast(msg(err))}else if(any||S.st==="off"||S.st==="err")status("ok")}
  finally{S.busy=false}}
 async function reload(){const P=pr(),id=P&&meta.get(P)?.id;try{await load(id);render()}catch(e){status(code(e)==="NET"?"off":"err")}}
 /* ---- متابعة التغييرات (شريك وافق، أو المدير عدّل من جهاز تاني) ---- */
 const dirty=()=>DB.projects.some(P=>{const m=meta.get(P);return!m||(m.role==="mgr"&&JSON.stringify(P)!==m.saved)});
 async function poll(){if(!S.user||!S.loaded||S.busy||document.hidden)return;if($$(".sheet.on").length||dirty())return;S.lastPoll=Date.now();
  try{const r=await rpc("lebna_peek");let ch=false;
   for(const x of r){const P=S.ids.get(x.id),m=P&&meta.get(P);if(!m){ch=true;break}if(x.version!==m.v||x.acts!==m.nacts)ch=true}
   if(r.length!==S.ids.size)ch=true;if(ch)await reload();else if(S.st==="off")status("ok")}catch(e){if(code(e)==="NET")status("off")}}
 /* ---- الشريك بيبعت تأكيد/موافقة/رفض ---- */
 function act(kind,ref,note){const P=pr(),m=meta.get(P);if(!m||m.role!=="view")return;
  rpc("lebna_act",{p_id:m.id,p_kind:kind,p_ref:ref,p_note:note||null}).then(id=>{(P.acts=P.acts||[]).push(id);m.nacts++}).catch(e=>{toast(msg(e)+"، ما اتبعتش. جرب تاني");reload()})}
 /* ---- قبل وبعد كل رسم للشاشة ---- */
 function pre(){const P=pr(),m=P&&meta.get(P);DB.role=m?m.role:(S.admin?"mgr":"view");if(m&&m.pid)DB.who=m.pid;document.body.classList.toggle("view",DB.role==="view");const id=m?.id;if(id)localStorage.setItem("lebna.cur",id)}
 function post(){acctBox();srvBox();clearTimeout(S.t);S.t=setTimeout(sync,700)}
 /* ---- سجل السيرفر المقفول (للكل) ---- */
 function srvBox(){const el=$("#srvLog");if(!el)return;const P=pr(),m=P&&meta.get(P);if(!m){el.innerHTML="";return}
  const L=S.audit[m.id];el.innerHTML=`<div class="flex"><h3 style="margin:0">سجل السيرفر المقفول</h3><button class="lnk" id="srvLoad">${L?"حدّث":"اعرضه"}</button></div><p class="s" style="margin:4px 0 8px">كل حفظ وكل تعديل في الفلوس (قبل وبعد) وكل موافقة شريك من حسابه. محدش يقدر يعدله أو يمسحه، ولا المدير.</p>`+(L?(L.length?`<div class="list">${L.map(r=>`<div class="it"><div><div class="t" style="font-weight:500">${esc(r.entry?.[2]||"")}</div><div class="s">${esc(r.who)}${r.source==="partner"?" · من حسابه":r.source==="log"?" · سطر من سجل التطبيق":""} · ${esc(cairoTs(r.at))}</div></div></div>`).join("")}</div>`:'<p class="s">فاضي.</p>'):"")}
 S.audit={};
 document.addEventListener("click",ev=>{if(!ev.target.closest("#srvLoad"))return;const m=meta.get(pr());if(!m)return;rpc("lebna_audit",{p_id:m.id,p_limit:300}).then(r=>{S.audit[m.id]=r||[];srvBox()}).catch(e=>toast(msg(e)))});
 /* ---- تصدير كامل: من السيرفر (المشروع + السجل المقفول + موافقات الشركاء) ---- */
 document.addEventListener("click",ev=>{if(!ev.target.closest("#expAll"))return;ev.stopImmediatePropagation();ev.preventDefault();
  (async()=>{try{toast("بيجهز الملف…");const out=[];for(const P of DB.projects){const m=meta.get(P);if(m)out.push(await rpc("lebna_export",{p_id:m.id}))}
   dl(`lebna-${today()}.json`,{app:"لبنة",exported:nowTs(),by:S.user.email,projects:out});log("نزّل نسخة كاملة من السيرفر");render();toast("اتنزل ملف بكل البيانات ✓")}catch(e){toast(msg(e))}})()},true);
 /* ---- حسابات دخول الشركاء (المدير) ---- */
 function acctBox(){const el=$("#acctBox");if(!el)return;const P=pr(),m=P&&meta.get(P);if(!m||m.role!=="mgr"){el.innerHTML="";el.hidden=true;return}el.hidden=false;
  const L=S.members[m.id];if(!L){el.innerHTML='<h3>دخول الشركاء على التطبيق</h3><p class="s">بيحمّل…</p>';if(!S.mload){S.mload=1;rpc("lebna_members",{p_id:m.id}).then(r=>{S.members[m.id]=r||[]}).catch(e=>{S.members[m.id]=[];toast(msg(e))}).finally(()=>{S.mload=0;acctBox()})}return}
  const rows=L.filter(x=>x.role==="view");
  el.innerHTML=`<h3>دخول الشركاء على التطبيق</h3><p class="s" style="margin:2px 0 8px">كل شريك بيدخل بحسابه ويشوف المشروع بس، ويأكد السلف ويوافق على التوزيعات. اعمل الحساب من Supabase بـ <b>Invite user</b> (Authentication ← Users ← Add user ← Send invitation) عشان الشريك يختار كلمة السر بنفسه ومحدش غيره يعرفها، وبعدين اربطه هنا.</p>
  ${rows.length?`<div class="list">${rows.map(x=>`<div class="it"><div><div class="t">${esc(pName(P,x.partner_id))}</div><div class="s" dir="ltr" style="text-align:right">${esc(x.email)}</div></div><button class="lnk del" data-unlink="${esc(x.user_id)}">شيل الدخول</button></div>`).join("")}</div>`:'<p class="s">لسه مفيش شريك مربوط بحساب.</p>'}
  <button class="btn ghost" id="linkAcc" style="margin-top:8px">+ ربط حساب شريك</button>`}
 document.addEventListener("click",ev=>{const P=pr(),m=P&&meta.get(P);
  if(ev.target.closest("#linkAcc")){if(!m||m.role!=="mgr")return;const taken=new Set((S.members[m.id]||[]).map(x=>x.partner_id)),opts=P.partners.filter(p=>!p.m&&!taken.has(p.id));if(!opts.length){toast("كل الشركاء مربوطين بحسابات");return}
   form("ربط حساب شريك",`<label for="g1">إيميل الشريك (زي ما عملته في Supabase)</label><input id="g1" type="email" dir="ltr" autocomplete="off" placeholder="name@gmail.com"><label for="g2">الشريك</label><select id="g2">${opts.map(p=>`<option value="${esc(p.id)}">${esc(p.n)}</option>`).join("")}</select>`,()=>{const em=$("#g1").value.trim();if(!/^\S+@\S+\.\S+$/.test(em))return bad("g1","اكتب إيميل صحيح");const pid=$("#g2").value;
    rpc("lebna_link",{p_id:m.id,p_email:em,p_partner:pid}).then(()=>{$("#sForm").classList.remove("on");delete S.members[m.id];toast(`اتربط ${pName(P,pid)} ✓ يقدر يدخل دلوقتي`);acctBox()}).catch(e=>bad(code(e)==="LEBNA_NO_PARTNER"?"g2":"g1",msg(e)));return false},"ربط");return}
  const u=ev.target.closest("[data-unlink]");if(u){if(!m||m.role!=="mgr")return;const uid=u.dataset.unlink;if(!u.dataset.armed){u.dataset.armed=1;u.textContent="متأكد؟ دوس تاني";u.style.fontWeight="700";return}rpc("lebna_unlink",{p_id:m.id,p_user:uid}).then(()=>{delete S.members[m.id];toast("اتشال الدخول ✓");acctBox()}).catch(e=>toast(msg(e)))}});
 /* ---- الدخول ---- */
 function showLogin(err){document.body.classList.add("noauth");$("#login").hidden=false;$("#lgErr").textContent=err||"";setTimeout(()=>$("#lgEmail")?.focus(),50)}
 $("#lgForm").onsubmit=async ev=>{ev.preventDefault();const em=$("#lgEmail").value.trim(),pw=$("#lgPass").value;if(!em||!pw){$("#lgErr").textContent="اكتب الإيميل وكلمة السر";return}
  const b=$("#lgBtn");b.disabled=true;b.textContent="بيدخل…";$("#lgErr").textContent="";
  try{const{data,error}=await SB.auth.signInWithPassword({email:em,password:pw});if(error)throw error;S.user=data.user;await start()}
  catch(e){$("#lgErr").textContent=/Invalid login/i.test(e.message)?"الإيميل أو كلمة السر غلط":(code(e)==="NET"?"مفيش نت":"ما عرفناش ندخل: "+e.message)}
  finally{b.disabled=false;b.textContent="دخول"}};
 $("#outBtn").onclick=async()=>{if(DB.projects.some(P=>{const m=meta.get(P);return m&&m.role==="mgr"&&JSON.stringify(P)!==m.saved})){toast("استنى لحد ما يتحفظ");sync();return}await SB.auth.signOut();localStorage.removeItem("lebna.cur");location.reload()};
 async function start(){document.body.classList.remove("noauth");$("#login").hidden=true;$("#uMail").textContent=S.user.email||"";
  try{await load()}catch(e){showLogin(msg(e));return}
  if(!DB.projects.length&&!S.admin){$("#app").classList.add("empty");$("#emptyMsg").hidden=false;status("view");return}
  render();route();rejBar();
  if(!S.timers.length){S.timers.push(setInterval(sync,4000),setInterval(poll,60000));
   addEventListener("online",()=>{sync();poll()});document.addEventListener("visibilitychange",()=>{if(!document.hidden&&Date.now()-S.lastPoll>20000)poll()});
   addEventListener("beforeunload",e=>{if(DB.projects.some(P=>{const m=meta.get(P);return m&&m.role==="mgr"&&JSON.stringify(P)!==m.saved})){e.preventDefault();e.returnValue=""}})}}
 async function boot(){const th=localStorage.getItem("lebna.theme");if(th&&["auto","light","dark"].includes(th))DB.theme=th;applyTheme();
  if("serviceWorker"in navigator)navigator.serviceWorker.register("sw.js").catch(()=>{});
  const{data:{session}}=await SB.auth.getSession();if(!session){showLogin();return}S.user=session.user;await start()}
 SB.auth.onAuthStateChange((ev)=>{if(ev==="SIGNED_OUT"&&S.loaded)location.reload()});
 return{boot,pre,post,act,sync,meta,S,rpc}})();
