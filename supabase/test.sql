-- اختبارات الصلاحيات والقواعد (نسخة 3). بتتشغل على قاعدة تجريبية فيها auth.users وهمي، مش على Supabase الحقيقي.
-- كل سطر بيطبع ok أو FAIL، وفي الآخر العدد.
\set ON_ERROR_STOP 1
\set QUIET 1
\set K '00000000-0000-0000-0000-00000000000a'
\set A '00000000-0000-0000-0000-00000000000b'
\set E '00000000-0000-0000-0000-00000000000c'

create table public.t_res(n serial, label text, ok boolean, got text);
grant all on public.t_res, public.t_res_n_seq to authenticated;
-- ينفذ q ويتوقع إنه ينجح (pat فاضي) أو يقع بغلطة فيها pat
create function public.t_x(label text, q text, pat text default null) returns void language plpgsql as $$
declare g text;
begin
  begin execute q; g := 'ok';
  exception when others then g := sqlerrm; end;
  insert into t_res(label, ok, got) values (label, case when pat is null then g = 'ok' else g like '%' || pat || '%' end, g);
end $$;
-- يحفظ نسخة المشروع الحالية بعد ما يغيّر فيها patch (مفاتيح فوق) ويضيف سطر سجل
create function public.t_s(label text, pid uuid, patch jsonb, pat text default null) returns void language plpgsql as $$
declare g jsonb := lebna_get(pid); d jsonb := g->'data';
begin
  d := d || patch;
  d := d || jsonb_build_object('log', jsonb_build_array(jsonb_build_array('t' || clock_timestamp(), 'كريم', label)) || coalesce(d->'log','[]'::jsonb));
  perform t_x(label, format('select lebna_save(%L, %L, %s)', pid, d, g->>'version'), pat);
end $$;
grant execute on function public.t_x(text,text,text), public.t_s(text,uuid,jsonb,text) to authenticated;

\o /dev/null
set role authenticated;
select set_config('request.jwt.claim.sub', :'A', false) \gset
select t_x('مش أول حساب = مش أدمن', $$ do $b$ begin if lebna_bootstrap() then raise exception 'admin!'; end if; end $b$ $$);
select set_config('request.jwt.claim.sub', :'K', false) \gset
select t_x('أول حساب = أدمن', $$ do $b$ begin if not lebna_bootstrap() then raise exception 'no'; end if; end $b$ $$);

\set P '[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}]'
select lebna_create_project(jsonb_build_object('name','P','partners',:'P'::jsonb,'exps','[{"id":"e1","amt":100,"d":"2026-12-01"}]'::jsonb,'advs','[]'::jsonb,'dists','[]'::jsonb,'ntf','[]'::jsonb,'log','[["t","كريم","a"]]'::jsonb)) ->> 'id' as pid \gset

-- بيانات غلط
select t_x('من غير نسخة أساس', format('select lebna_save(%L, %L, null)', :'pid', '{"log":[]}'), 'version');
select t_s('مبلغ نص', :'pid', '{"exps":[{"id":"e1","amt":"1,000","d":"2026-12-01"}]}', 'لازم رقم');
select t_s('id مكرر', :'pid', '{"exps":[{"id":"e1","amt":1,"d":"x"},{"id":"e1","amt":2,"d":"x"}]}', 'BAD_DATA');
select t_s('من غير id', :'pid', '{"exps":[{"amt":1,"d":"x"}]}', 'من غير id');
select t_s('ok كنص', :'pid', '{"advs":[{"id":"a9","pid":"p1","a":5,"ok":"true"}]}', 'true/false');
select t_s('سجل اتمسح', :'pid', '{"log":[]}', 'LEBNA_LOG');

-- قواعد
select t_s('سلفة للمدير', :'pid', '{"advs":[{"id":"a8","pid":"p2","a":5}]}', 'سلفة للمدير');
select t_s('تأكيد سلفة مزور', :'pid', '{"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}]}', 'تأكيد سلفة');
select t_s('توزيع من غير تقسيمة', :'pid', '{"dists":[{"id":"d1","amt":1000,"ap":{},"rj":{}}]}', 'نصيب كل شريك');
select t_s('موافقة مزورة', :'pid', '{"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":600},"p2":{"net":400}}}]}', 'موافقة على توزيع');
select t_s('تغيير نسب من غير تنبيه', :'pid', '{"partners":[{"id":"p1","n":"أحمد","pct":55},{"id":"p2","n":"كريم","m":1,"pct":45}]}', 'تنبيه');
select t_s('تغيير مين المدير من غير تنبيه', :'pid', '{"partners":[{"id":"p1","n":"أحمد","pct":60,"m":1},{"id":"p2","n":"كريم","pct":40}]}', 'تنبيه');
select t_s('تغيير نسب مع تنبيه', :'pid', '{"partners":[{"id":"p1","n":"أحمد","pct":55},{"id":"p2","n":"كريم","m":1,"pct":45}],"shh":[{"id":"h1","old":{"p1":60,"p2":40},"nw":{"p1":55,"p2":45}}],"ntf":[{"id":"n1","sh":"h1","d":"2026-12-05","seen":{}}]}');
select t_s('تنبيه "شافه" مزور', :'pid', '{"ntf":[{"id":"n1","sh":"h1","d":"2026-12-05","seen":{"p1":"2026-12-05"}}]}', 'شاف التنبيه');
select t_s('سلفة + توزيع صح', :'pid', '{"advs":[{"id":"a1","pid":"p1","a":500,"ok":false}],"dists":[{"id":"d1","amt":1000,"ap":{},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}}}]}');
select t_x('ربط أحمد', format($$select lebna_link(%L,'ahmed@x.com','p1')$$, :'pid'));

-- حساب مش مربوط
select set_config('request.jwt.claim.sub', :'E', false) \gset
select t_x('غريب يوافق', format($$select lebna_act(%L,'ap','d1',null,1000)$$, :'pid'), 'LEBNA_DENIED');
select t_x('غريب يقرا', format($$do $b$ begin if lebna_get(%L) is not null then raise exception 'leak'; end if; end $b$ $$, :'pid'));

-- الشريك
select set_config('request.jwt.claim.sub', :'A', false) \gset
select t_x('الشريك يحفظ', format($$select lebna_save(%L,'{"log":[]}',1)$$, :'pid'), 'LEBNA_DENIED');
select t_x('تأكيد بمبلغ تاني', format($$select lebna_act(%L,'conf','a1',null,600)$$, :'pid'), 'LEBNA_CHANGED');
select t_x('تأكيد السلفة', format($$select lebna_act(%L,'conf','a1',null,500)$$, :'pid'));
select t_x('موافقة بمبلغ تاني', format($$select lebna_act(%L,'ap','d1',null,999)$$, :'pid'), 'LEBNA_CHANGED');
select t_x('موافقة على التوزيع', format($$select lebna_act(%L,'ap','d1',null,1000)$$, :'pid'));
select t_x('رفض من غير سبب', format($$select lebna_act(%L,'rj','d1','',1000)$$, :'pid'), 'LEBNA_NOTE');
select t_x('حاجة مش موجودة', format($$select lebna_act(%L,'ap','nope',null,1)$$, :'pid'), 'LEBNA_NO_REF');
select t_x('شاف التنبيه', format($$select lebna_act(%L,'ntfok','n1')$$, :'pid'));

-- المدير بيطبق
select set_config('request.jwt.claim.sub', :'K', false) \gset
select t_s('تأكيد بمبلغ غير اللي أكّده', :'pid', '{"advs":[{"id":"a1","pid":"p1","a":5000,"ok":true}]}', 'تأكيد سلفة');
select t_s('تغيير تقسيمة بعد الموافقة', :'pid', '{"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":500},"p2":{"net":500}}}]}', 'موافقة على توزيع');
select t_s('تطبيق التأكيد والموافقة وشاف', :'pid', '{"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}}}],"ntf":[{"id":"n1","sh":"h1","d":"2026-12-05","seen":{"p1":"2026-12-05"}}]}');
select t_s('شيل تأكيد السلفة', :'pid', '{"advs":[{"id":"a1","pid":"p1","a":500,"ok":false}]}', 'مينفعش يتشال');
select t_s('مسح سلفة متأكدة', :'pid', '{"advs":[]}', 'مينفعش تتمسح');
select t_s('تنفيذ بتاريخ قديم', :'pid', '{"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}},"sh":{"p1":{"net":550},"p2":{"net":450}},"done":true,"xd":"2020-01-01"}]}', 'النهارده');
select t_s('تنفيذ بتقسيمة تانية', :'pid', format('{"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}},"sh":{"p1":{"net":900},"p2":{"net":100}},"done":true,"xd":"%s"}]}', to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD'))::jsonb, 'نفس التقسيمة');
select t_s('شريك جديد من غير موافقة', :'pid', format('{"partners":[{"id":"p1","n":"أحمد","pct":55},{"id":"p2","n":"كريم","m":1,"pct":45},{"id":"p3","n":"جديد","pct":0}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}},"sh":{"p1":{"net":550},"p2":{"net":450}},"done":true,"xd":"%s"}]}', to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD'))::jsonb, 'أكتر من 50');
select t_s('تنفيذ صح', :'pid', format('{"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"psh":{"p1":{"net":550},"p2":{"net":450}},"sh":{"p1":{"net":550},"p2":{"net":450}},"done":true,"xd":"%s"}]}', to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD'))::jsonb);
select t_s('تعديل توزيع متنفذ', :'pid', '{"dists":[{"id":"d1","amt":2000,"done":true}]}', 'اتنفذ');
select t_s('مسح توزيع متنفذ', :'pid', '{"dists":[]}', 'اتنفذ');
select t_s('مسح مشروع فيه فلوس', :'pid', '{"deleted":true}', 'اقفله');

-- السجل المقفول
reset role;
select t_x('مسح من السجل المقفول', $$ set local role authenticated; delete from audit_log $$, 'permission');
select t_x('تعديل في السجل حتى للمالك', $$ update audit_log set entry = '[]' $$, 'LEBNA');
select t_x('السجل فيه موافقة أحمد من حسابه', $$ do $b$ begin if not exists (select 1 from audit_log where source='partner' and entry->>1 like 'أحمد%') then raise exception 'missing'; end if; end $b$ $$);

\o
\set QUIET 0
select n, case when ok then 'ok' else 'FAIL' end as res, label, case when ok then '' else got end as got from t_res order by n;
select count(*) filter (where ok) as passed, count(*) filter (where not ok) as failed from t_res;
drop function public.t_s(text,uuid,jsonb,text); drop function public.t_x(text,text,text); drop table public.t_res;
