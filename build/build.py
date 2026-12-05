"""يبني index.html للتطبيق من نسخة الموكاب المعتمدة + الربط بالسيرفر.
الاستخدام: python3 build/build.py <mockup.html>"""
import sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
src = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
glue = (root / "build" / "glue.js").read_text(encoding="utf-8")
css = (root / "build" / "extra.css").read_text(encoding="utf-8")
login = (root / "build" / "login.html").read_text(encoding="utf-8")

def rep(old, new, count=1):
    global src
    n = src.count(old)
    if n != count:
        raise SystemExit(f"patch mismatch ({n}x): {old[:80]!r}")
    src = src.replace(old, new)

# 1) head: PWA + supabase
rep('<title>لبنة</title>', '''<title>لبنة</title>
<meta name="theme-color" content="#1c47c9">
<meta name="description" content="لبنة: الإدارة المالية لمشروعات البناء والشراكة">
<link rel="manifest" href="manifest.webmanifest">
<link rel="icon" href="icons/icon-192.png">
<link rel="apple-touch-icon" href="icons/apple-180.png">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="لبنة">
<meta name="apple-mobile-web-app-status-bar-style" content="default">''')
rep('</style>\n</head>', css + '\n</style>\n<script src="vendor/supabase.js"></script>\n<script src="config.js"></script>\n</head>')
# 2) شريط التجربة ← شريط الحساب (العناصر القديمة مخفية عشان الكود لسه بيكلمها)
i = src.index('<div class="demo">'); j = src.index('</div>\n', i) + len('</div>\n')
demo_old = src[i:j]
assert 'id="rMgr"' in demo_old and 'id="thBtn"' in demo_old
rep(demo_old, '<div class="demo acct"><span class="s" id="uMail" dir="ltr"></span><span class="sst" id="syncSt" role="status"></span><span style="flex:1"></span><button class="lnk" id="thBtn"></button><button class="lnk" id="pwLink">كلمة السر</button><button class="lnk" id="outBtn">خروج</button><span hidden><span id="rMgr"></span><span id="rView"></span><select id="whoSel"></select></span></div>\n')
i = src.index('<p class="sample">'); j = src.index('</p>', i) + 4
rep(src[i:j], login)
# 3) مكان حسابات الشركاء
rep('<div id="pList" class="mcol"></div>', '<div id="pList" class="mcol"></div>\n      <div class="card mgr" id="acctBox" hidden></div>')
rep('<div class="card list" id="log"></div>', '<div class="card list" id="log"></div>\n      <div class="card" id="srvLog"></div>')
# 4) أرقام تعريف مش بتتكرر بعد إعادة التحميل
rep('let seq=100;const nid=p=>p+(seq++);', 'let seq=0;const nid=p=>p+Date.now().toString(36)+(seq++).toString(36)+Math.random().toString(36).slice(2,5);')
# 5) السجل: الشريك اللي عمل الحاجة ووقتها الحقيقي
rep('const actor=()=>DB.role==="view"?', 'const actor=()=>DB.actAs||(DB.role==="view"?')
rep('(mgrP(pr())?.n||"المدير");', '(mgrP(pr())?.n||"المدير"));')
rep('const nowTs=()=>{const x=', 'const nowTs=()=>{if(typeof DB!=="undefined"&&DB.tsAs)return DB.tsAs;const x=')
# 6) قايمة المشاريع: السيرفر بيبعت بس اللي من حقك
rep('.filter(x=>DB.role!=="view"||x.p.partners.some(q=>q.id===DB.who))', '')
rep('''(DB.role==="view"?"":'<button class="btn ghost mgr" id="newProj">+ مشروع جديد</button>')''', '''(!LB.S.admin?"":'<button class="btn ghost" id="newProj">+ مشروع جديد</button>')''')
# 7) الشريك: التأكيد والموافقة والرفض بيتبعتوا للسيرفر
rep('n.seen[DB.who]=today();log("شاف تنبيه تعديل النسب");', 'n.seen[DB.who]=today();LB.act("ntfok",v);log("شاف تنبيه تعديل النسب");')
rep('a.ok=true;log(`أكّد استلام سلفة ${f(a.a)}`);', 'a.ok=true;LB.act("conf",v,null,a.a);log(`أكّد استلام سلفة ${f(a.a)}`);')
rep('d.ap[m.id]=1;if(d.rj)delete d.rj[m.id];log(`وافق على توزيع ${f(d.amt)}`);', 'd.ap[m.id]=1;LB.act("ap",v,null,d.amt);if(d.rj)delete d.rj[m.id];log(`وافق على توزيع ${f(d.amt)}`);')
rep('d.rj=d.rj||{};d.rj[m.id]=r;delete d.ap[m.id];', 'd.rj=d.rj||{};d.rj[m.id]=r;LB.act("rj",v,r,d.amt);delete d.ap[m.id];')
# التوزيع: التقسيمة بتتثبت وقت التسجيل والشركاء بيوافقوا عليها، والتنفيذ بنفس التقسيمة بالظبط
rep('const d={id:nid("d"),d:today(),amt:a,ap:{},rj:{}};', 'const d={id:nid("d"),d:today(),amt:a,ap:{},rj:{},psh:JSON.parse(JSON.stringify(distSplit(P,a).sh))};')
rep('const s=distSplit(P,d.amt);d.sh=s.sh;d.cap=s.cap;d.prof=s.prof;', 'const s=distSplit(P,d.amt);if(d.psh&&!shEq(s.sh,d.psh)){d.blk=true;d.chg=true;log(`توزيع ${f(d.amt)} اتوقف: الحسبة اتغيرت من وقت ما اتسجل (دفعات أو سلف جديدة). اسحبه واعمل واحد جديد`,P,"النظام");return false}d.sh=d.psh?JSON.parse(JSON.stringify(d.psh)):s.sh;d.cap=s.cap;d.prof=s.prof;')
rep('function execDist(d,why){', 'const shEq=(a,b)=>{const ks=new Set([...Object.keys(a||{}),...Object.keys(b||{})]);for(const k of ks){const x=a?.[k]||{},y=b?.[k]||{};for(const f of ["cap","prof","adv","net"])if(Math.abs((x[f]||0)-(y[f]||0))>0.5)return false}return true};\nfunction execDist(d,why){')
rep('${d.blk?"متوقف: الخزنة مش كفاية · ":""}', '${d.blk?(d.chg?"متوقف: الحسبة اتغيرت، اسحبه واعمل واحد جديد · ":"متوقف: الخزنة مش كفاية · "):""}${DB.role==="view"&&mine&&d.psh?.[mine.id]&&!d.done?`نصيبك ${f(d.psh[mine.id].net)} · `:""}')
rep('const s=distSplit(P,d.amt).sh[p.id]||{net:0,adv:0};', 'const s=(d.psh&&d.psh[p.id])||distSplit(P,d.amt).sh[p.id]||{net:0,adv:0};')
# مفيش سلفة للمدير (مفيش حد يأكدها)
rep('<button class="btn ghost" data-adv="${esc(p.id)}">سلفة</button>', '${p.m?"":`<button class="btn ghost" data-adv="${esc(p.id)}">سلفة</button>`}')
# التصدير متاح للشركاء كمان
rep('<button class="btn ghost mgr" id="expAll">', '<button class="btn ghost" id="expAll">')
# الإيصال
rep('"فيه صورة متسجلة ✓"', '"متعلّم إن فيه إيصال ✓ (الصورة نفسها مش بتتحفظ لسه)"')
rep('"اتختارت صورة ✓"', '"اتعلّم إن فيه إيصال ✓ (حفظ الصور جاي في تحديث قريب)"')
# بيانات المشروع الحقيقية مش بتتنشر في الكود: المشروع الأول بيتعمل من ملف أو من "+ مشروع جديد"
i=src.index('const P1={name:"'); j=src.index('P1.mats=defMats();')+len('P1.mats=defMats();')
src=src[:i]+'const P1=mkP("مشروعي",25,0);'+src[j:]
# 8) render: قبلها الصلاحية، بعدها الحفظ
rep('function render(){\n mSync(pr());', 'function render(){LB.pre();try{render0()}catch(e){LB.renderErr(e)}LB.post()}\nfunction render0(){if(!pr()){$("#projects").innerHTML="";return}\n mSync(pr());')
# 9) الشكل بيتحفظ على الجهاز
rep('const applyTheme=()=>{const r=document.documentElement;', 'const applyTheme=()=>{try{localStorage.setItem("lebna.theme",DB.theme)}catch(e){}const r=document.documentElement;')
# 10) نصوص النموذج
rep('<b>النسخ الاحتياطي:</b> في التطبيق الحقيقي هتتعمل نسخة كل أسبوع على Google Drive بتاعك، وتقدر تنزّل كل البيانات في أي وقت. في النموذج ده مفيش نسخ أوتوماتيك، بس زرار التصدير شغال وبينزّل ملف بكل بيانات النموذج.',
    '<b>النسخ الاحتياطي:</b> السيرفر بيحتفظ بنسخة كاملة من المشروع مرة في اليوم، وكل تعديل في الفلوس بيتسجل قبل وبعد في سجل السيرفر المقفول. نزّل نسخة كاملة على جهازك مرة في الأسبوع من الزرار ده، وأي شريك يقدر ينزّلها كمان. (النسخة الأوتوماتيك على Google Drive جاية في تحديث قريب.)')
rep('toast("في التطبيق الحقيقي هينزل ملف Excel فيه كل المصروفات والحركات. في النموذج استخدم \\"صدّر كل البيانات\\" من الإعدادات.")', 'toast("ملف Excel جاي في تحديث قريب. دلوقتي استخدم \\"صدّر كل البيانات\\" من الإعدادات.")')
rep('toast(v==="xls"?"في التطبيق الحقيقي هينزل ملف Excel بالجدول ده":"في التطبيق الحقيقي هينزل PDF بالتقرير ده عليه اسم لبنة")', 'toast(v==="xls"?"ملف Excel للتقرير ده جاي في تحديث قريب":"PDF للتقرير ده جاي في تحديث قريب")')
rep('معاينة للمرحلة 5: الردود هنا محسوبة من أرقام النموذج. في التطبيق الحقيقي هيفهم أي سؤال.', 'نسخة أولى: الردود محسوبة من أرقام مشروعك وبتفهم أسئلة معينة بس. المساعد الكامل جاي في مرحلة لاحقة.')
# 11) التشغيل
rep('applyTheme();render();route();\n}', glue + '\nLB.boot();\n}')
pathlib.Path(root / "index.html").write_text(src, encoding="utf-8")
print("ok", len(src))
