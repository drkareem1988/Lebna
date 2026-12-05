/* ===== لبنة: الربط بالسيرفر (Supabase) ===== */
const LB=(()=>{
 const CFG=window.LEBNA_CFG,SB=supabase.createClient(CFG.url,CFG.key,{auth:{persistSession:true,autoRefreshToken:true,storageKey:"lebna.auth"}});
 const meta=new WeakMap(),S={admin:false,user:null,busy:false,st:"",ids:new Map(),members:{},timers:[],loaded:false,lastPoll:0};
 const ERR={LEBNA_DENIED:"مش مسموحلك تعمل ده",LEBNA_CONFLICT:"المشروع اتعدل من جهاز تاني",LEBNA_LOG:"سجل التعديلات مينفعش يتغير",LEBNA_NO_USER:"مفيش حساب بالإيميل ده. اعمله الأول من Supabase",LEBNA_NO_PARTNER:"اختار شريك من المشروع",LEBNA_TAKEN:"الشريك ده مربوط بحساب تاني. شيله الأول",LEBNA_SELF:"ده حسابك انت (المدير)",LEBNA_NOTE:"اكتب السبب",LEBNA_RATE:"كتير قوي في ساعة. استنى شوية",LEBNA_BAD_DATA:"البيانات كبيرة أو فيها مشكلة",LEBNA_AUTH:"لازم تسجل دخول"};
 const code=e=>{const m=String(e?.message||e||"");const k=Object.keys(ERR).find(x=>m.includes(x));return k||(/fetch|network|Failed|timeout|offline/i.test(m)?"NET":"X")};
 const msg=e=>ERR[code(e)]||(code(e)==="NET"?"مفيش نت":"حصلت مشكلة: "+String(e?.message||e).slice(0,80));
 async function rpc(fn,args){if(!navigator.onLine)throw new Error("offline");const{data,error}=await SB.rpc(fn,args||{});if(error)throw new Error(error.message||error.code);return data}
 const cairoTs=iso=>{const x=new Intl.DateTimeFormat("en-CA",{timeZone:"Africa/Cairo",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"}).formatToParts(new Date(iso)).reduce((a,p)=>(a[p.type]=p.value,a),{});return`${x.year}-${x.month}-${x.day} ${x.hour}:${x.minute}`};
 const pendK=id=>"lebna.pend."+id;
 function status(s){S.st=s;const el=$("#syncSt");if(!el)return;el.textContent={ok:"✓ محفوظ",save:"بيحفظ…",load:"بيحمّل…",off:"⚠ مفيش نت، هيتحفظ لما يرجع",err:"⚠ ما اتحفظش",view:"عرض بس"}[s]||"";el.className="sst "+s}
 /* ---- حاجات الشركاء (تأكيد/موافقة/رفض/شاف) بتتطبق على نسخة المشروع ---- */
 function applyAct(P,a){const nm=pName(P,a.pid),isP=P.partners.some(p=>p.id===a.pid&&!p.m);if(!isP)return;
  if(a.kind==="conf"){const x=P.advs.find(y=>y.id===a.ref);if(x&&x.pid===a.pid&&!x.ok){x.ok=true;log(`أكّد استلام سلفة ${f(x.a)}`,P,nm)}}
  else if(a.kind==="ntfok"){const n=(P.ntf||[]).find(y=>y.id===a.ref);if(n){n.seen=n.seen||{};if(!n.seen[a.pid]){n.seen[a.pid]=DB.tsAs.slice(0,10);log("شاف تنبيه تعديل النسب",P,nm)}}}
  else if(a.kind==="ap"||a.kind==="rj"){const d=P.dists.find(y=>y.id===a.ref);if(!d||d.done||d.wd)return;
   if(a.kind==="ap"){if(d.ap[a.pid])return;d.ap[a.pid]=1;if(d.rj)delete d.rj[a.pid];log(`وافق على توزيع ${f(d.amt)}`,P,nm);if(allAp(P,d))execDist(d,"كل الشركاء وافقوا")}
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
   if(x.role==="mgr"){const pd=JSON.parse(localStorage.getItem(pendK(x.id))||"null");if(pd&&pd.v===x.version&&pd.js!==saved){try{data=JSON.parse(pd.js)}catch(e){}}else if(pd)localStorage.removeItem(pendK(x.id))}
   meta.set(data,{id:x.id,v:x.version,saved,role:x.role,pid:x.partner_id,nacts:x.acts.length});S.ids.set(x.id,data);list.push({P:data,acts:x.acts})}
  DB.projects=list.map(x=>x.P);list.forEach(x=>applyActs(x.P,x.acts));
  const want=keepId||localStorage.getItem("lebna.cur");const i=DB.projects.findIndex(P=>meta.get(P).id===want);DB.cur=i>=0?i:0;
  S.loaded=true;S.members={};status(DB.projects.some(P=>meta.get(P).role==="mgr")?"ok":"view")}
 /* ---- الحفظ: المدير بس، بعد أي تعديل ---- */
 async function sync(){if(S.busy||!S.user||!S.loaded)return;S.busy=true;let any=false;
  try{for(const P of [...DB.projects]){let m=meta.get(P);
    if(!m){if(!S.admin)continue;any=true;status("save");const js=JSON.stringify(P),r=await rpc("lebna_create_project",{p_data:JSON.parse(js)});meta.set(P,{id:r.id,v:r.version,saved:js,role:"mgr",pid:null,nacts:0});S.ids.set(r.id,P);continue}
    if(m.role!=="mgr")continue;const js=JSON.stringify(P);if(js===m.saved){localStorage.removeItem(pendK(m.id));continue}
    any=true;status("save");try{localStorage.setItem(pendK(m.id),JSON.stringify({v:m.v,js}))}catch(e){}
    const v=await rpc("lebna_save",{p_id:m.id,p_data:JSON.parse(js),p_base:m.v});m.v=v;m.saved=js;localStorage.removeItem(pendK(m.id))}
   for(const[id,P]of[...S.ids]){if(DB.projects.includes(P))continue;const m=meta.get(P);S.ids.delete(id);if(m.role!=="mgr")continue;any=true;
    const d=JSON.parse(m.saved);d.deleted=true;d.log.unshift([nowTs(),mgrP(d)?.n||"المدير","مسح المشروع"]);await rpc("lebna_save",{p_id:id,p_data:d,p_base:m.v})}
   if(any||S.st==="off"||S.st==="err")status("ok")}
  catch(e){const c=code(e);if(c==="NET")status("off");else{status("err");console.error(e);
    if(c==="LEBNA_CONFLICT"||c==="LEBNA_LOG"||c==="LEBNA_DENIED"){const P=pr(),m=P&&meta.get(P);try{localStorage.setItem("lebna.rejected",JSON.stringify({at:new Date().toISOString(),why:c,data:P}))}catch(_){}if(m)localStorage.removeItem(pendK(m.id));toast(msg(e)+"، هحمّل آخر نسخة");await reload()}
    else toast(msg(e))}}
  finally{S.busy=false}}
 async function reload(){const P=pr(),id=P&&meta.get(P)?.id;try{await load(id);render()}catch(e){status(code(e)==="NET"?"off":"err")}}
 /* ---- متابعة التغييرات (شريك وافق، أو المدير عدّل من جهاز تاني) ---- */
 async function poll(){if(!S.user||!S.loaded||S.busy||document.hidden)return;if($$(".sheet.on").length)return;S.lastPoll=Date.now();
  try{const r=await rpc("lebna_peek");let ch=false;
   for(const x of r){const P=S.ids.get(x.id),m=P&&meta.get(P);if(!m){ch=true;break}if(x.version!==m.v||x.acts!==m.nacts){if(m.role==="mgr"&&JSON.stringify(P)!==m.saved)continue;ch=true}}
   if(r.length!==S.ids.size)ch=true;if(ch)await reload();else if(S.st==="off")status("ok")}catch(e){if(code(e)==="NET")status("off")}}
 /* ---- الشريك بيبعت تأكيد/موافقة/رفض ---- */
 function act(kind,ref,note){const P=pr(),m=meta.get(P);if(!m||m.role!=="view")return;
  rpc("lebna_act",{p_id:m.id,p_kind:kind,p_ref:ref,p_note:note||null}).then(id=>{(P.acts=P.acts||[]).push(id);m.nacts++}).catch(e=>{toast(msg(e)+"، ما اتبعتش. جرب تاني");reload()})}
 /* ---- قبل وبعد كل رسم للشاشة ---- */
 function pre(){const P=pr(),m=P&&meta.get(P);DB.role=m?m.role:(S.admin?"mgr":"view");if(m&&m.pid)DB.who=m.pid;document.body.classList.toggle("view",DB.role==="view");const id=m?.id;if(id)localStorage.setItem("lebna.cur",id)}
 function post(){acctBox();clearTimeout(S.t);S.t=setTimeout(sync,700)}
 /* ---- حسابات دخول الشركاء (المدير) ---- */
 function acctBox(){const el=$("#acctBox");if(!el)return;const P=pr(),m=P&&meta.get(P);if(!m||m.role!=="mgr"){el.innerHTML="";el.hidden=true;return}el.hidden=false;
  const L=S.members[m.id];if(!L){el.innerHTML='<h3>دخول الشركاء على التطبيق</h3><p class="s">بيحمّل…</p>';if(!S.mload){S.mload=1;rpc("lebna_members",{p_id:m.id}).then(r=>{S.members[m.id]=r||[]}).catch(e=>{S.members[m.id]=[];toast(msg(e))}).finally(()=>{S.mload=0;acctBox()})}return}
  const rows=L.filter(x=>x.role==="view");
  el.innerHTML=`<h3>دخول الشركاء على التطبيق</h3><p class="s" style="margin:2px 0 8px">كل شريك بيدخل بحسابه ويشوف المشروع بس، ويأكد السلف ويوافق على التوزيعات. اعمل الحساب الأول من Supabase (Authentication ← Users ← Add user) وبعدين اربطه هنا.</p>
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
  render();route();
  if(!S.timers.length){S.timers.push(setInterval(sync,4000),setInterval(poll,60000));
   addEventListener("online",()=>{sync();poll()});document.addEventListener("visibilitychange",()=>{if(!document.hidden&&Date.now()-S.lastPoll>20000)poll()});
   addEventListener("beforeunload",e=>{if(DB.projects.some(P=>{const m=meta.get(P);return m&&m.role==="mgr"&&JSON.stringify(P)!==m.saved})){e.preventDefault();e.returnValue=""}})}}
 async function boot(){const th=localStorage.getItem("lebna.theme");if(th&&["auto","light","dark"].includes(th))DB.theme=th;applyTheme();
  if("serviceWorker"in navigator)navigator.serviceWorker.register("sw.js").catch(()=>{});
  const{data:{session}}=await SB.auth.getSession();if(!session){showLogin();return}S.user=session.user;await start()}
 SB.auth.onAuthStateChange((ev)=>{if(ev==="SIGNED_OUT"&&S.loaded)location.reload()});
 return{boot,pre,post,act,sync,meta,S,rpc}})();
