-- =====================================================================
-- لبنة: قاعدة البيانات، النسخة 3
-- الصق الملف ده كله مرة واحدة في Supabase > SQL Editor ودوس Run.
-- آمن لو اتشغل أكتر من مرة (مش بيمسح أي بيانات).
--
-- الفكرة:
-- - كل مشروع مستند واحد (data) والمدير بس اللي يحفظه، وكل حفظ رقم نسخة جديد.
-- - موافقات الشركاء وتأكيداتهم بتيجي من حساباتهم بس (partner_actions)،
--   والسيرفر بيرفض أي حفظ فيه موافقة أو تأكيد مالهوش أصل من حساب الشريك.
-- - سجل السيرفر (audit_log) مقفول: كل تعديل في أي فلوس بيتسجل فيه قبل وبعد.
-- - مفيش مسح نهائي لأي حاجة.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- الجداول ----------

create table if not exists public.app_admins (
  user_id    uuid primary key references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.projects (
  id         uuid primary key default gen_random_uuid(),
  data       jsonb not null check (jsonb_typeof(data) = 'object'),
  version    integer not null default 1 check (version >= 1),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

-- mgr = المدير، view = شريك (عرض + تأكيد/موافقة)
create table if not exists public.project_members (
  project_id uuid not null references public.projects(id) on delete restrict,
  user_id    uuid not null references auth.users(id) on delete restrict,
  role       text not null check (role in ('mgr','view')),
  partner_id text,
  created_at timestamptz not null default now(),
  primary key (project_id, user_id),
  check (role = 'mgr' or partner_id is not null)
);
create unique index if not exists project_members_partner_uq
  on public.project_members(project_id, partner_id) where partner_id is not null;
create index if not exists project_members_user_ix on public.project_members(user_id);

-- نسخة كاملة من المشروع مرة في اليوم (التفاصيل بينهم في audit_log)
create table if not exists public.project_revisions (
  id         bigserial primary key,
  project_id uuid not null references public.projects(id) on delete restrict,
  version    integer not null,
  data       jsonb not null,
  saved_at   timestamptz not null default now(),
  saved_by   uuid
);
create index if not exists project_revisions_ix on public.project_revisions(project_id, saved_at desc);

-- سجل السيرفر المقفول. source: save = حفظ المدير، log = سطر من سجل التطبيق،
-- partner = حاجة عملها شريك من حسابه، system = ربط حسابات وغيره
create table if not exists public.audit_log (
  id         bigserial primary key,
  project_id uuid not null references public.projects(id) on delete restrict,
  at         timestamptz not null default now(),
  user_id    uuid,
  version    integer,
  source     text not null default 'save',
  entry      jsonb not null,
  diff       jsonb
);
alter table public.audit_log add column if not exists source text not null default 'save';
alter table public.audit_log add column if not exists diff jsonb;
create index if not exists audit_log_ix on public.audit_log(project_id, id desc);

-- حاجات الشريك من حسابه. amt = المبلغ وقت ما وافق/أكد (لو المبلغ اتغير الموافقة متتحسبش)
create table if not exists public.partner_actions (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete restrict,
  user_id    uuid not null references auth.users(id) on delete restrict,
  partner_id text not null,
  kind       text not null check (kind in ('conf','ap','rj','ntfok')),
  ref        text not null check (length(ref) between 1 and 100),
  note       text check (note is null or length(note) <= 500),
  amt        numeric,
  created_at timestamptz not null default now()
);
alter table public.partner_actions add column if not exists amt numeric;
create index if not exists partner_actions_ix on public.partner_actions(project_id, created_at);

-- (قديم من النسخة 2، مبقاش بيستخدم)
create table if not exists public.dist_seen (
  project_id uuid not null references public.projects(id) on delete restrict,
  dist_id    text not null,
  seen_at    timestamptz not null default now(),
  primary key (project_id, dist_id)
);

-- ساعة كل توزيع بمبلغه وتقسيمته: مهلة الـ 7 أيام بتبدأ من جديد لو المبلغ أو التقسيمة اتغيروا
create table if not exists public.dist_clock (
  project_id uuid not null references public.projects(id) on delete restrict,
  dist_id    text not null,
  amt        numeric,
  psh        jsonb,
  seen_at    timestamptz not null default now(),
  unique nulls not distinct (project_id, dist_id, amt, psh)
);

-- ---------- منع المسح والتعديل ----------

create or replace function public.lebna_no_change() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  raise exception 'LEBNA_LOCKED: % مقفول، مينفعش يتعدل أو يتمسح', tg_table_name;
end $$;

do $$
declare t text;
begin
  foreach t in array array['audit_log','project_revisions','partner_actions','dist_seen','dist_clock','app_admins'] loop
    execute format('drop trigger if exists lock_%1$s on public.%1$I', t);
    execute format('create trigger lock_%1$s before update or delete on public.%1$I for each row execute function public.lebna_no_change()', t);
    execute format('drop trigger if exists lock_%1$s_tr on public.%1$I', t);
    execute format('create trigger lock_%1$s_tr before truncate on public.%1$I for each statement execute function public.lebna_no_change()', t);
  end loop;
end $$;
drop trigger if exists lock_projects_del on public.projects;
create trigger lock_projects_del before delete on public.projects
  for each row execute function public.lebna_no_change();
drop trigger if exists lock_projects_tr on public.projects;
create trigger lock_projects_tr before truncate on public.projects
  for each statement execute function public.lebna_no_change();

-- ---------- دوال مساعدة ----------

create or replace function public.lebna_now_txt() returns text
language sql stable set search_path = public, pg_temp as $$
  select to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI')
$$;

create or replace function public.lebna_role(p_id uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select role from project_members where project_id = p_id and user_id = auth.uid()
$$;

create or replace function public.lebna_is_admin() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from app_admins where user_id = auth.uid())
$$;

-- قوايم الفلوس والبيانات المهمة: كل عنصر فيها لازم يبقى ليه رقم تعريف (id)
create or replace function public.lebna_keys() returns text[]
language sql immutable set search_path = public, pg_temp as $$
  select array['exps','caps','advs','dists','units','partners','kpays','mpays','loans','counts',
               'cancels','outs','items','payees','ntf','shh']
$$;

-- قوايم بتدخل في سجل الفرق كمان (من غير إلزام بالـ id)
create or replace function public.lebna_dkeys() returns text[]
language sql immutable set search_path = public, pg_temp as $$
  select lebna_keys() || array['boq','mats']
$$;

create or replace function public.lebna_arr(j jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(j) = 'array' then j else '[]'::jsonb end
$$;

create or replace function public.lebna_obj(j jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(j) = 'object' then j else '{}'::jsonb end
$$;

create or replace function public.lebna_num(j jsonb) returns numeric
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(j) = 'number' then (j #>> '{}')::numeric end
$$;

create or replace function public.lebna_true(j jsonb) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(j = 'true'::jsonb or j = '1'::jsonb, false)
$$;

-- رقم بشكل مقروء: 2,000,000 أو 15,500.5
create or replace function public.lebna_fmt(v numeric) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case when v is null then '-'
              else rtrim(rtrim(to_char(round(v, 2), 'FM999,999,999,999,990.99'), '0'), '.') end
$$;

-- فحص شكل البيانات قبل أي حفظ
create or replace function public.lebna_validate(d jsonb) returns void
language plpgsql immutable set search_path = public, pg_temp as $$
declare k text; e jsonb; f text; t text;
begin
  if d is null or jsonb_typeof(d) <> 'object' then raise exception 'LEBNA_BAD_DATA: المشروع'; end if;
  if octet_length(d::text) > 5000000 then raise exception 'LEBNA_BAD_DATA: حجم كبير'; end if;
  if jsonb_typeof(d->'log') is distinct from 'array' then raise exception 'LEBNA_BAD_DATA: log'; end if;
  foreach f in array array['capT','bonus','margin','dr'] loop
    if d ? f and jsonb_typeof(d->f) not in ('number','null') then raise exception 'LEBNA_BAD_DATA: % لازم رقم', f; end if;
  end loop;
  foreach k in array lebna_keys() || array['boq','mats','acts'] loop
    if d ? k and jsonb_typeof(d->k) <> 'array' then raise exception 'LEBNA_BAD_DATA: %', k; end if;
  end loop;
  foreach k in array lebna_keys() loop
    for e in select x from jsonb_array_elements(lebna_arr(d->k)) x loop
      if jsonb_typeof(e) <> 'object' then raise exception 'LEBNA_BAD_DATA: % فيه عنصر مش object', k; end if;
      if jsonb_typeof(e->'id') is distinct from 'string' or e->>'id' = '' then raise exception 'LEBNA_BAD_DATA: % من غير id', k; end if;
      foreach f in array array['amt','a','p','pct','b','price','down','refund','bank','cash','paid'] loop
        if e ? f and jsonb_typeof(e->f) not in ('number','null') then raise exception 'LEBNA_BAD_DATA: %.% لازم رقم', k, f; end if;
      end loop;
      foreach f in array array['ok','done','wd','blk','set','chg'] loop
        if e ? f and jsonb_typeof(e->f) not in ('boolean','null') then raise exception 'LEBNA_BAD_DATA: %.% لازم true/false', k, f; end if;
      end loop;
      foreach f in array array['ap','rj','seen','sh','psh','al','w','old','nw'] loop
        if e ? f and not (k = 'ntf' and f = 'sh') and jsonb_typeof(e->f) not in ('object','null') then raise exception 'LEBNA_BAD_DATA: %.% لازم object', k, f; end if;
      end loop;
      if k = 'ntf' and jsonb_typeof(e->'sh') is distinct from 'string' then raise exception 'LEBNA_BAD_DATA: تنبيه من غير تعديل نسب'; end if;
      if k = 'partners' and e ? 'm' and e->'m' not in ('true','false','1','0','null') then raise exception 'LEBNA_BAD_DATA: %.m', k; end if;
      -- أرقام جوه: دفعات البيع وسداد القروض والمرتجعات
      for t in select jsonb_typeof(x->'a') from jsonb_array_elements(lebna_arr(e->'sale'->'pays') || lebna_arr(e->'rp') || lebna_arr(e->'pays')) x loop
        if t is distinct from 'number' then raise exception 'LEBNA_BAD_DATA: %: مبلغ دفعة لازم رقم', k; end if;
      end loop;
      if k = 'exps' and (jsonb_typeof(e->'amt') <> 'number' or jsonb_typeof(e->'d') <> 'string') then raise exception 'LEBNA_BAD_DATA: مصروف ناقص مبلغ أو تاريخ'; end if;
      if k in ('caps','advs') and (jsonb_typeof(e->'a') <> 'number' or jsonb_typeof(e->'pid') <> 'string') then raise exception 'LEBNA_BAD_DATA: % ناقص مبلغ أو شريك', k; end if;
      if k = 'dists' and jsonb_typeof(e->'amt') <> 'number' then raise exception 'LEBNA_BAD_DATA: توزيع من غير مبلغ'; end if;
      if k = 'partners' and jsonb_typeof(e->'pct') not in ('number') then raise exception 'LEBNA_BAD_DATA: نسبة شريك'; end if;
    end loop;
    if (select count(x->>'id') <> count(distinct x->>'id') from jsonb_array_elements(lebna_arr(d->k)) x) then
      raise exception 'LEBNA_BAD_DATA: % فيه رقم تعريف متكرر', k;
    end if;
  end loop;
end $$;

-- بيانات المشروع العامة (رأس المال المطلوب، نسبة المدير، الهامش، ...) كسجل واحد اسمه proj
create or replace function public.lebna_proj(d jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb)
    from jsonb_each(lebna_obj(d))
   where key <> 'log' and key <> 'acts' and jsonb_typeof(value) <> 'array'
$$;

-- الفرق بين نسختين: كل سجل اتضاف أو اتمسح أو اتغير، بقيمته قبل وبعد
create or replace function public.lebna_diff(o jsonb, n jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  with k(k) as (select unnest(lebna_dkeys())),
  a as (select k, coalesce(x->>'id', x->>'n', 'i' || i) id, x e
          from k, jsonb_array_elements(lebna_arr(o->k)) with ordinality t(x, i)
        union all select 'proj', 'proj', lebna_proj(o) where o is not null and o <> '{}'::jsonb),
  b as (select k, coalesce(x->>'id', x->>'n', 'i' || i) id, x e
          from k, jsonb_array_elements(lebna_arr(n->k)) with ordinality t(x, i)
        union all select 'proj', 'proj', lebna_proj(n) where n is not null and n <> '{}'::jsonb)
  select coalesce(jsonb_agg(jsonb_build_object('k', coalesce(a.k, b.k), 'id', coalesce(a.id, b.id), 'old', a.e, 'new', b.e)
                            order by coalesce(a.k, b.k), coalesce(a.id, b.id)), '[]'::jsonb)
    from a full join b on a.k = b.k and a.id = b.id
   where a.e is distinct from b.e
$$;

create or replace function public.lebna_sum(j jsonb) returns numeric
language sql immutable set search_path = public, pg_temp as $$
  select coalesce(sum(lebna_num(x->'a')), 0) from jsonb_array_elements(lebna_arr(j)) x
$$;

-- نفس الفرق بس كلام مقروء (doc = النسخة الجديدة عشان أسماء الشركاء والبنود)
create or replace function public.lebna_diff_text(df jsonb, doc jsonb default '{}') returns text
language sql immutable set search_path = public, pg_temp as $$
  with pn as (select p->>'id' id, p->>'n' n from jsonb_array_elements(lebna_arr(doc->'partners')) p),
  itn as (select p->>'id' id, p->>'n' n from jsonb_array_elements(lebna_arr(doc->'items')) p),
  x as (
    select r->>'k' k, r->>'id' id, nullif(r->'old', 'null'::jsonb) o, nullif(r->'new', 'null'::jsonb) n
      from jsonb_array_elements(df) r),
  y as (
    select x.*, coalesce(x.n, x.o) c,
           case when k = 'units' then lebna_num(x.o->'p') when k = 'counts' then lebna_num(x.o->'cash') + coalesce(lebna_num(x.o->'bank'), 0)
                else coalesce(lebna_num(x.o->'amt'), lebna_num(x.o->'a'), lebna_num(x.o->'price'), lebna_num(x.o->'p'), lebna_num(x.o->'pct'), lebna_num(x.o->'b')) end vo,
           case when k = 'units' then lebna_num(x.n->'p') when k = 'counts' then lebna_num(x.n->'cash') + coalesce(lebna_num(x.n->'bank'), 0)
                else coalesce(lebna_num(x.n->'amt'), lebna_num(x.n->'a'), lebna_num(x.n->'price'), lebna_num(x.n->'p'), lebna_num(x.n->'pct'), lebna_num(x.n->'b')) end vn
      from x),
  l(k, lbl) as (values ('exps','مصروف'),('caps','دفعة رأس مال'),('advs','سلفة'),('dists','توزيع'),('units','وحدة'),
                       ('partners','نسبة الشريك'),('kpays','سداد مورد'),('mpays','رد للمدير'),('loans','قرض'),('counts','جرد خزنة'),
                       ('cancels','إلغاء بيع'),('outs','خروج شريك'),('items','ميزانية بند'),('payees','جهة'),('ntf','تنبيه للشركاء'),
                       ('shh','تعديل نسب'),('boq','سطر مقايسة'),('mats','خامة'),('proj','بيانات المشروع')),
  z as (
    select y.k, y.id,
      case when y.k = 'proj' then
        'بيانات المشروع اتغيرت: ' || coalesce((
          select string_agg(format('%s %s←%s',
                   coalesce((select lb from (values ('capT','رأس المال المطلوب'),('bonus','نسبة إدارة المدير ٪'),('margin','هامش الربح ٪'),
                                                    ('dr','خصم التقسيط ٪'),('dl','ميعاد التسليم'),('name','الاسم'),('arch','الأرشفة'),
                                                    ('deleted','المسح'),('bld','المسطحات'),('base','الميزانية الأساسية'),('est','تاريخ التقدير')) v(kk, lb) where kk = key), key),
                   case when jsonb_typeof(y.o->key) = 'number' then lebna_fmt(lebna_num(y.o->key)) else left(coalesce(y.o->>key, '-'), 40) end,
                   case when jsonb_typeof(y.n->key) = 'number' then lebna_fmt(lebna_num(y.n->key)) else left(coalesce(y.n->>key, '-'), 40) end), '، ')
            from (select key from jsonb_object_keys(coalesce(y.o, '{}') || coalesce(y.n, '{}')) key
                   where (y.o->key) is distinct from (y.n->key)) ks), '')
      else
        format('%s %s %s', coalesce(l.lbl, y.k),
          coalesce(nullif(y.c->>'n',''), nullif(y.c->>'desc',''), nullif(y.c->>'buyer',''),
                   (select pn.n from pn where pn.id = y.c->>'pid'), (select itn.n from itn where itn.id = y.c->>'it'), '')
          || coalesce(' ' || nullif(y.c->>'d',''), ''),
          case when y.o is null then 'اتضاف' || coalesce(' ' || lebna_fmt(y.vn), '')
               when y.n is null then 'اتمسح' || coalesce(' ' || lebna_fmt(y.vo), '')
               else 'اتعدل'
                 || case when y.vo is distinct from y.vn then ' ' || lebna_fmt(y.vo) || '←' || lebna_fmt(y.vn) else '' end
                 || case when (y.o->>'d') is distinct from (y.n->>'d') then ' تاريخ ' || coalesce(y.o->>'d','-') || '←' || coalesce(y.n->>'d','-') else '' end
                 || case when (y.o->'sale') is distinct from (y.n->'sale') then
                      ' بيع: سعر ' || lebna_fmt(lebna_num(y.o->'sale'->'price')) || '←' || lebna_fmt(lebna_num(y.n->'sale'->'price'))
                      || '، مقدم ' || lebna_fmt(lebna_num(y.o->'sale'->'down')) || '←' || lebna_fmt(lebna_num(y.n->'sale'->'down'))
                      || '، اتحصّل ' || lebna_fmt(lebna_sum(y.o->'sale'->'pays')) || '←' || lebna_fmt(lebna_sum(y.n->'sale'->'pays')) else '' end
                 || case when lebna_sum(y.o->'rp') <> lebna_sum(y.n->'rp') then ' اترد ' || lebna_fmt(lebna_sum(y.o->'rp')) || '←' || lebna_fmt(lebna_sum(y.n->'rp')) else '' end
                 || case when (y.o->'ok') is distinct from (y.n->'ok') then ' (تأكيد ' || coalesce(y.o->>'ok','-') || '←' || coalesce(y.n->>'ok','-') || ')' else '' end
                 || case when (y.o->'done') is distinct from (y.n->'done') and lebna_true(y.n->'done') then ' (اتنفذ)' else '' end
                 || case when (y.o->'ap') is distinct from (y.n->'ap') then ' (موافقات ' || (select count(*) from jsonb_object_keys(lebna_obj(y.n->'ap'))) || ')' else '' end
          end)
      end t
    from y left join l on l.k = y.k)
  select string_agg(t, '، ' order by case when k in ('boq','mats') then 1 else 0 end, k, id) from z
$$;

-- حماية فلوس الشركاء: السيرفر بيرفض أي حفظ فيه موافقة/تأكيد مالهوش أصل من حساب الشريك،
-- أو توزيع اتنفذ من غير موافقة كفاية، أو تغيير في نسب الشركاء من غير تنبيه ليهم
create or replace function public.lebna_check(p_id uuid, o jsonb, n jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  x jsonb; ox jsonb; k text; v jsonb; seen timestamptz; missing int; yes_pct numeric;
  today_c text := to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD');
  yday_c  text := to_char((now() at time zone 'Africa/Cairo') - interval '1 day', 'YYYY-MM-DD');
  last_kind text; mgr_ids text[]; voters text[]; pct_changed boolean; new_ntf boolean;
begin
  -- المدير ثابت من النسخة القديمة (أو الجديدة لو مشروع جديد)
  select coalesce(array_agg(p->>'id'), '{}') into mgr_ids
    from jsonb_array_elements(lebna_arr(case when o = '{}'::jsonb then n else o end->'partners')) p where lebna_true(p->'m');
  -- اللي ليهم صوت: كل شريك مش مدير في القديم أو الجديد، وكل شريك مربوط بحساب
  select coalesce(array_agg(distinct id), '{}') into voters from (
    select p->>'id' id from jsonb_array_elements(lebna_arr(o->'partners') || lebna_arr(n->'partners')) p
    union select partner_id from project_members where project_id = p_id and role = 'view') s
   where id is not null and not (id = any(mgr_ids));

  -- نسب الشركاء أو مين المدير اتغيروا؟ لازم تنبيه جديد للشركاء في نفس الحفظ
  select exists (select 1 from jsonb_array_elements(lebna_arr(o->'partners')) op
                  join jsonb_array_elements(lebna_arr(n->'partners')) np on np->>'id' = op->>'id'
                 where (op->'pct') is distinct from (np->'pct') or lebna_true(op->'m') is distinct from lebna_true(np->'m'))
         into pct_changed;
  if pct_changed then
    select exists (select 1 from jsonb_array_elements(lebna_arr(n->'ntf')) e
                    where not exists (select 1 from jsonb_array_elements(lebna_arr(o->'ntf')) f where f->>'id' = e->>'id'))
      into new_ntf;
    if not new_ntf then raise exception 'LEBNA_TERMS: تغيير نسب الشركاء لازم يوصلهم تنبيه'; end if;
  end if;

  -- السلف
  for x in select e from jsonb_array_elements(lebna_arr(n->'advs')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'advs')) e where e->>'id' = x->>'id' limit 1);
    if ox is null and (x->>'pid') = any(mgr_ids) then
      raise exception 'LEBNA_TERMS: سلفة للمدير مش مسموحة، لأن مفيش حد يأكدها';
    end if;
    if lebna_true(x->'ok') then
      if ox is null or not lebna_true(ox->'ok') then
        if not exists (select 1 from partner_actions a join project_members m
                          on m.project_id = a.project_id and m.user_id = a.user_id and m.partner_id = a.partner_id
                        where a.project_id = p_id and a.kind = 'conf'
                          and a.ref = x->>'id' and a.partner_id = x->>'pid' and a.amt = lebna_num(x->'a')) then
          raise exception 'LEBNA_TERMS: تأكيد سلفة من غير حساب الشريك';
        end if;
      elsif (ox->'a') is distinct from (x->'a') or (ox->>'pid') is distinct from (x->>'pid') then
        raise exception 'LEBNA_TERMS: سلفة متأكدة مينفعش مبلغها أو صاحبها يتغير';
      end if;
    elsif ox is not null and lebna_true(ox->'ok') then
      raise exception 'LEBNA_TERMS: تأكيد السلفة مينفعش يتشال';
    end if;
  end loop;
  if exists (select 1 from jsonb_array_elements(lebna_arr(o->'advs')) e
              where (lebna_true(e->'ok') or coalesce(lebna_num(e->'rec'), 0) > 0)
                and not exists (select 1 from jsonb_array_elements(lebna_arr(n->'advs')) f where f->>'id' = e->>'id')) then
    raise exception 'LEBNA_TERMS: سلفة متأكدة أو اتخصم منها مينفعش تتمسح';
  end if;

  -- التوزيعات
  for x in select e from jsonb_array_elements(lebna_arr(n->'dists')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'dists')) e where e->>'id' = x->>'id' limit 1);
    if ox is not null and lebna_true(ox->'done') then
      if x is distinct from ox then raise exception 'LEBNA_TERMS: توزيع اتنفذ مينفعش يتغير'; end if;
      continue;
    end if;
    if jsonb_typeof(x->'psh') is distinct from 'object' then
      raise exception 'LEBNA_TERMS: التوزيع لازم يبقى فيه نصيب كل شريك قبل الموافقة';
    end if;
    insert into dist_clock(project_id, dist_id, amt, psh) values (p_id, x->>'id', lebna_num(x->'amt'), x->'psh')
      on conflict do nothing;
    if ox is not null and ((ox->'amt') is distinct from (x->'amt') or (ox->'psh') is distinct from (x->'psh'))
       and lebna_obj(ox->'ap') <> '{}'::jsonb then
      raise exception 'LEBNA_TERMS: توزيع عليه موافقات مينفعش مبلغه أو تقسيمته تتغير. اسحبه واعمل واحد جديد';
    end if;
    -- كل موافقة لازم ليها أصل من الحساب المربوط بالشريك دلوقتي، على نفس المبلغ ونفس نصيبه، وآخر حاجة عملها تبقى موافقة
    for k in select jsonb_object_keys(lebna_obj(x->'ap')) loop
      select a.kind into last_kind from partner_actions a join project_members m
          on m.project_id = a.project_id and m.user_id = a.user_id and m.partner_id = a.partner_id
       where a.project_id = p_id and a.ref = x->>'id' and a.partner_id = k and a.kind in ('ap','rj')
       order by a.created_at desc limit 1;
      if last_kind is distinct from 'ap' or not exists (
           select 1 from partner_actions a join project_members m
               on m.project_id = a.project_id and m.user_id = a.user_id and m.partner_id = a.partner_id
            where a.project_id = p_id and a.ref = x->>'id' and a.partner_id = k and a.kind = 'ap'
              and a.amt = lebna_num(x->'amt') and a.note is not distinct from (x->'psh'->k->>'net')) then
        raise exception 'LEBNA_TERMS: موافقة على توزيع من غير حساب الشريك';
      end if;
    end loop;
    -- الرفض: محدش يكتبه غير الشريك، ومحدش يشيله إلا لو الشريك وافق بعده
    for k, v in select * from jsonb_each(lebna_obj(x->'rj')) loop
      if ox is null or (ox->'rj'->k) is distinct from v then
        if not exists (select 1 from partner_actions a where a.project_id = p_id and a.ref = x->>'id'
                        and a.partner_id = k and a.kind = 'rj' and a.note = v #>> '{}') then
          raise exception 'LEBNA_TERMS: رفض توزيع من غير حساب الشريك';
        end if;
      end if;
    end loop;
    if ox is not null then
      for k in select jsonb_object_keys(lebna_obj(ox->'rj')) loop
        if not lebna_obj(x->'rj') ? k and not lebna_obj(x->'ap') ? k then
          raise exception 'LEBNA_TERMS: رفض الشريك مينفعش يتشال';
        end if;
      end loop;
    end if;
    -- التنفيذ
    if lebna_true(x->'done') then
      if (x->>'xd') is null or (x->>'xd') not in (today_c, yday_c) then
        raise exception 'LEBNA_TERMS: تاريخ تنفيذ التوزيع لازم يبقى النهارده';
      end if;
      if (x->'sh') is distinct from (x->'psh') then
        raise exception 'LEBNA_TERMS: التوزيع لازم يتنفذ بنفس التقسيمة اللي الشركاء شافوها';
      end if;
      select count(*) into missing from unnest(voters) vid where not lebna_obj(x->'ap') ? vid;
      if missing > 0 then
        select seen_at into seen from dist_clock where project_id = p_id and dist_id = x->>'id'
           and amt = lebna_num(x->'amt') and psh = x->'psh';
        select coalesce(sum(lebna_num(p->'pct')), 0) into yes_pct
          from jsonb_array_elements(lebna_arr(o->'partners')) p
         where (p->>'id') = any(mgr_ids) or lebna_obj(x->'ap') ? (p->>'id');
        if seen is null or seen > now() - interval '7 days' or yes_pct <= 50 then
          raise exception 'LEBNA_TERMS: التوزيع محتاج موافقة الكل، أو أكتر من 50٪ بعد 7 أيام';
        end if;
      end if;
    end if;
  end loop;
  if exists (select 1 from jsonb_array_elements(lebna_arr(o->'dists')) e
              where lebna_true(e->'done')
                and not exists (select 1 from jsonb_array_elements(lebna_arr(n->'dists')) f where f->>'id' = e->>'id')) then
    raise exception 'LEBNA_TERMS: توزيع اتنفذ مينفعش يتمسح';
  end if;

  -- "شفت التنبيه"
  for x in select e from jsonb_array_elements(lebna_arr(n->'ntf')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'ntf')) e where e->>'id' = x->>'id' limit 1);
    for k in select jsonb_object_keys(lebna_obj(x->'seen')) loop
      if (ox is null or not lebna_obj(ox->'seen') ? k)
         and not exists (select 1 from partner_actions a where a.project_id = p_id and a.kind = 'ntfok'
                          and a.ref = x->>'id' and a.partner_id = k) then
        raise exception 'LEBNA_TERMS: "شاف التنبيه" من غير حساب الشريك';
      end if;
    end loop;
  end loop;

  -- مسح مشروع: فاضي بس
  if lebna_true(n->'deleted') and not lebna_true(o->'deleted') then
    if jsonb_array_length(lebna_arr(o->'exps')) + jsonb_array_length(lebna_arr(o->'caps'))
       + jsonb_array_length(lebna_arr(o->'advs')) + jsonb_array_length(lebna_arr(o->'dists'))
       + jsonb_array_length(lebna_arr(o->'loans')) > 0 then
      raise exception 'LEBNA_TERMS: المشروع فيه حركات فلوس، اقفله وأرشفه بدل المسح';
    end if;
  end if;
end $$;

-- التأكد إن السجل اتضافله بس (محدش مسح أو غيّر سطر قديم)
create or replace function public.lebna_log_ok(p_old jsonb, p_new jsonb) returns boolean
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  o jsonb := lebna_arr(p_old->'log');
  n jsonb := p_new->'log';
  lo int; ln int; tail jsonb;
begin
  if jsonb_typeof(n) is distinct from 'array' then return false; end if;
  lo := jsonb_array_length(o); ln := jsonb_array_length(n);
  if ln < lo then return false; end if;
  if lo = 0 then return true; end if;
  select coalesce(jsonb_agg(e order by k), '[]'::jsonb) into tail
    from jsonb_array_elements(n) with ordinality as t(e, k)
   where k > ln - lo;
  return tail = o;
end $$;

-- ---------- مع كل حفظ: سجل السيرفر + نسخة كاملة مرة في اليوم ----------

create or replace function public.lebna_on_project_update() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n_old int := jsonb_array_length(lebna_arr(old.data->'log'));
  n_new int := jsonb_array_length(lebna_arr(new.data->'log'));
  i int; df jsonb; txt text;
begin
  if not exists (select 1 from project_revisions
                 where project_id = old.id and saved_at > now() - interval '24 hours') then
    insert into project_revisions(project_id, version, data, saved_by)
    values (old.id, old.version, old.data, old.updated_by);
  end if;
  df := lebna_diff(old.data, new.data);
  txt := lebna_diff_text(df, new.data);
  insert into audit_log(project_id, user_id, version, source, entry, diff)
  values (new.id, auth.uid(), new.version, 'save',
          jsonb_build_array(lebna_now_txt(), 'السيرفر',
                            coalesce(nullif(txt, ''), 'حفظ من غير تغيير في الفلوس')),
          case when df = '[]'::jsonb then null else df end);
  if n_new > n_old then
    for i in reverse (n_new - n_old - 1)..0 loop
      insert into audit_log(project_id, user_id, version, source, entry)
      values (new.id, auth.uid(), new.version, 'log', new.data->'log'->i);
    end loop;
  end if;
  return new;
end $$;

drop trigger if exists on_project_update on public.projects;
create trigger on_project_update after update on public.projects
  for each row execute function public.lebna_on_project_update();

-- ---------- الدوال اللي التطبيق بيكلمها ----------

create or replace function public.lebna_ping() returns text
language sql stable set search_path = public, pg_temp as $$ select 'ok'::text $$;

-- أول دخول: أول حساب اتعمل في Supabase هو صاحب التطبيق (المدير)
create or replace function public.lebna_bootstrap() returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'LEBNA_AUTH'; end if;
  lock table app_admins in exclusive mode;
  if not exists (select 1 from app_admins)
     and auth.uid() = (select id from auth.users order by created_at, id limit 1) then
    insert into app_admins(user_id) values (auth.uid());
  end if;
  return exists (select 1 from app_admins where user_id = auth.uid());
end $$;

-- حاجات الشركاء اللي بتتحسب: من الحساب المربوط بالشريك دلوقتي بس
create or replace function public.lebna_acts(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'pid', a.partner_id, 'kind', a.kind, 'ref', a.ref, 'note', a.note, 'amt', a.amt, 'at', a.created_at)
           order by a.created_at), '[]'::jsonb)
    from partner_actions a join project_members m
      on m.project_id = a.project_id and m.user_id = a.user_id and m.partner_id = a.partner_id
   where a.project_id = p_id
$$;

create or replace function public.lebna_load() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'admin', exists (select 1 from app_admins where user_id = auth.uid()),
    'projects', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'version', p.version, 'data', p.data,
        'role', m.role, 'partner_id', m.partner_id, 'acts', lebna_acts(p.id)) order by p.created_at)
      from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
      where not lebna_true(p.data->'deleted')
    ), '[]'::jsonb))
$$;

create or replace function public.lebna_peek() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id, 'version', p.version, 'acts', jsonb_array_length(lebna_acts(p.id)))), '[]'::jsonb)
  from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
  where not lebna_true(p.data->'deleted')
$$;

-- مشروع جديد (صاحب التطبيق بس). p_id من التطبيق عشان لو الرد ضاع ومتكررش.
-- p_only_if_empty: للمشروع الأولاني، ميتعملش لو فيه مشاريع قبل كده
drop function if exists public.lebna_create_project(jsonb);
create or replace function public.lebna_create_project(p_data jsonb, p_id uuid default null, p_only_if_empty boolean default false)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare new_id uuid := coalesce(p_id, gen_random_uuid()); ex projects%rowtype;
begin
  if not lebna_is_admin() then raise exception 'LEBNA_DENIED'; end if;
  lock table projects in share row exclusive mode;
  select * into ex from projects where id = new_id;
  if found then
    if ex.created_by is distinct from auth.uid() then raise exception 'LEBNA_DENIED'; end if;
    return jsonb_build_object('id', ex.id, 'version', ex.version, 'existed', true);
  end if;
  if p_only_if_empty and exists (select 1 from projects) then
    return jsonb_build_object('skipped', true);
  end if;
  perform lebna_validate(p_data);
  insert into projects(id, data, created_by, updated_by) values (new_id, p_data, auth.uid(), auth.uid());
  insert into project_members(project_id, user_id, role) values (new_id, auth.uid(), 'mgr');
  -- مشروع مستورد من ملف (نسخة احتياطية): موافقاته القديمة جاية من الملف، فبنكتب ده صريح في السجل
  if not (p_data ? 'imported') then perform lebna_check(new_id, '{}'::jsonb, p_data); end if;
  insert into audit_log(project_id, user_id, version, source, entry, diff)
    values (new_id, auth.uid(), 1, 'system',
            jsonb_build_array(lebna_now_txt(), 'السيرفر',
              case when p_data ? 'imported' then 'المشروع اتعمل من ملف مستورد (الموافقات والتأكيدات اللي فيه جاية من الملف، مش من حسابات الشركاء على السيرفر ده): '
                   else 'المشروع اتعمل: ' end || coalesce(lebna_diff_text(lebna_diff('{}', p_data), p_data), '')),
            lebna_diff('{}', p_data));
  return jsonb_build_object('id', new_id, 'version', 1);
end $$;

create or replace function public.lebna_save(p_id uuid, p_data jsonb, p_base integer) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare cur projects%rowtype; v int;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  if p_base is null then raise exception 'LEBNA_BAD_DATA: version'; end if;
  perform lebna_validate(p_data);
  select * into cur from projects where id = p_id for update;
  if cur.version is distinct from p_base then raise exception 'LEBNA_CONFLICT'; end if;
  if lebna_true(cur.data->'deleted') then raise exception 'LEBNA_DENIED'; end if;
  if not lebna_log_ok(cur.data, p_data) then raise exception 'LEBNA_LOG'; end if;
  perform lebna_check(p_id, cur.data, p_data);
  update projects set data = p_data, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v;
  return v;
end $$;

-- النسخة الحالية من مشروع واحد (لما يحصل تعارض بين جهازين)
create or replace function public.lebna_get(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', p.id, 'version', p.version, 'data', p.data, 'acts', lebna_acts(p.id))
    from projects p where p.id = p_id and lebna_role(p_id) is not null
$$;

-- الشريك: تأكيد سلفة / موافقة أو رفض توزيع / شاف تنبيه.
-- p_amt = المبلغ اللي كان قدامه على الشاشة. لو اتغير، الطلب بيترفض.
drop function if exists public.lebna_act(uuid, text, text, text);
create or replace function public.lebna_act(p_id uuid, p_kind text, p_ref text, p_note text default null, p_amt numeric default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare m project_members%rowtype; d jsonb; x jsonb; a numeric; nt text; new_id uuid; pname text; what text;
begin
  select * into m from project_members where project_id = p_id and user_id = auth.uid();
  if not found or m.role <> 'view' or m.partner_id is null then raise exception 'LEBNA_DENIED'; end if;
  select data into d from projects where id = p_id;
  if lebna_true(d->'deleted') then raise exception 'LEBNA_DENIED'; end if;
  if (select count(*) from partner_actions
       where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'LEBNA_RATE';
  end if;
  pname := coalesce((select p->>'n' from jsonb_array_elements(lebna_arr(d->'partners')) p where p->>'id' = m.partner_id limit 1), m.partner_id);
  nt := nullif(btrim(p_note), '');
  if p_kind = 'conf' then
    x := (select e from jsonb_array_elements(lebna_arr(d->'advs')) e where e->>'id' = p_ref limit 1);
    if x is null or x->>'pid' <> m.partner_id then raise exception 'LEBNA_NO_REF'; end if;
    a := lebna_num(x->'a'); what := format('أكّد استلام سلفة %s', lebna_fmt(a)); nt := null;
  elsif p_kind in ('ap', 'rj') then
    x := (select e from jsonb_array_elements(lebna_arr(d->'dists')) e where e->>'id' = p_ref limit 1);
    if x is null or lebna_true(x->'done') or lebna_true(x->'wd') then raise exception 'LEBNA_NO_REF'; end if;
    a := lebna_num(x->'amt');
    if p_kind = 'rj' then
      if nt is null then raise exception 'LEBNA_NOTE'; end if;
      what := format('رفض توزيع %s: %s', lebna_fmt(a), nt);
    else
      nt := x->'psh'->m.partner_id->>'net';
      what := format('وافق على توزيع %s (نصيبه %s)', lebna_fmt(a), lebna_fmt(nt::numeric));
    end if;
  elsif p_kind = 'ntfok' then
    if not exists (select 1 from jsonb_array_elements(lebna_arr(d->'ntf')) e where e->>'id' = p_ref) then
      raise exception 'LEBNA_NO_REF';
    end if;
    what := 'شاف تنبيه تعديل النسب'; nt := null;
  else
    raise exception 'LEBNA_DENIED';
  end if;
  if p_kind <> 'ntfok' and p_amt is distinct from a then raise exception 'LEBNA_CHANGED'; end if;
  insert into partner_actions(project_id, user_id, partner_id, kind, ref, note, amt)
    values (p_id, auth.uid(), m.partner_id, p_kind, p_ref, nt, a)
    returning id into new_id;
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'partner', jsonb_build_array(lebna_now_txt(), pname || ' (من حسابه)', what));
  return new_id;
end $$;

-- سجل السيرفر المقفول (لكل الشركاء)، من الأحدث للأقدم. الحفظ اللي مغيرش حاجة مش بيظهر.
create or replace function public.lebna_audit(p_id uuid, p_limit integer default 300)
returns table(id bigint, at timestamptz, source text, who text, entry jsonb)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if lebna_role(p_id) is null then raise exception 'LEBNA_DENIED'; end if;
  return query
    select l.id, l.at, l.source,
           case when l.source = 'partner' then l.entry->>1
                when exists (select 1 from app_admins a where a.user_id = l.user_id) then 'المدير'
                when l.user_id is null then 'السيرفر'
                else coalesce((select u.email::text from auth.users u where u.id = l.user_id), 'حساب') end,
           l.entry
      from audit_log l
     where l.project_id = p_id and not (l.source = 'save' and l.diff is null)
     order by l.id desc
     limit least(greatest(coalesce(p_limit, 300), 1), 2000);
end $$;

-- تصدير كامل لمشروع: المشروع + حاجات الشركاء + السجل المقفول (+ آخر 10 نسخ قديمة للمدير)
create or replace function public.lebna_export(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r text := lebna_role(p_id);
begin
  if r is null then raise exception 'LEBNA_DENIED'; end if;
  return jsonb_build_object(
    'project', (select to_jsonb(p) from projects p where p.id = p_id),
    'partner_actions', coalesce((select jsonb_agg(to_jsonb(a) || jsonb_build_object('email', (select u.email from auth.users u where u.id = a.user_id)) order by a.created_at)
                                 from partner_actions a where a.project_id = p_id), '[]'),
    'audit_log', coalesce((select jsonb_agg(to_jsonb(l) order by l.id) from audit_log l where l.project_id = p_id), '[]'),
    'dist_clock', coalesce((select jsonb_agg(to_jsonb(s)) from dist_clock s where s.project_id = p_id), '[]'),
    'members', coalesce((select jsonb_agg(jsonb_build_object('email', u.email, 'role', m.role, 'partner_id', m.partner_id))
                    from project_members m join auth.users u on u.id = m.user_id where m.project_id = p_id), '[]'),
    'revisions', case when r = 'mgr' then coalesce((select jsonb_agg(to_jsonb(v) order by v.id) from
                    (select * from project_revisions v where v.project_id = p_id order by v.id desc limit 10) v), '[]') end);
end $$;

create or replace function public.lebna_members(p_id uuid)
returns table(user_id uuid, email text, role text, partner_id text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  return query
    select m.user_id, u.email::text, m.role, m.partner_id
      from project_members m join auth.users u on u.id = m.user_id
     where m.project_id = p_id order by m.created_at;
end $$;

create or replace function public.lebna_link(p_id uuid, p_email text, p_partner text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid; pdata jsonb; pname text; prev text;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  select id into uid from auth.users where lower(email) = lower(btrim(p_email));
  if uid is null then raise exception 'LEBNA_NO_USER'; end if;
  if uid = auth.uid() or exists (select 1 from app_admins where user_id = uid) then raise exception 'LEBNA_SELF'; end if;
  select data into pdata from projects where id = p_id;
  select p->>'n' into pname from jsonb_array_elements(lebna_arr(pdata->'partners')) p
   where p->>'id' = p_partner and not lebna_true(p->'m') limit 1;
  if pname is null then raise exception 'LEBNA_NO_PARTNER'; end if;
  if exists (select 1 from project_members where project_id = p_id and partner_id = p_partner and user_id <> uid) then
    raise exception 'LEBNA_TAKEN';
  end if;
  if exists (select 1 from project_members where project_id = p_id and user_id = uid) then
    raise exception 'LEBNA_TAKEN';
  end if;
  select string_agg(distinct u.email, ', ') into prev
    from partner_actions a join auth.users u on u.id = a.user_id
   where a.project_id = p_id and a.partner_id = p_partner and a.user_id <> uid;
  insert into project_members(project_id, user_id, role, partner_id) values (p_id, uid, 'view', p_partner);
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'system', jsonb_build_array(lebna_now_txt(), 'السيرفر',
            format('ربط حساب %s بالشريك %s%s', lower(btrim(p_email)), pname,
                   coalesce(' (تنبيه: الشريك ده كان مربوط قبل كده بحساب تاني: ' || prev || '، وموافقاته القديمة مش بتتحسب)', ''))));
  return 'ok';
end $$;

create or replace function public.lebna_unlink(p_id uuid, p_user uuid) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare em text; pid text;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  if p_user = auth.uid() then raise exception 'LEBNA_SELF'; end if;
  select u.email into em from auth.users u where u.id = p_user;
  select partner_id into pid from project_members where project_id = p_id and user_id = p_user and role = 'view';
  if pid is null then raise exception 'LEBNA_NO_USER'; end if;
  delete from project_members where project_id = p_id and user_id = p_user and role = 'view';
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'system', jsonb_build_array(lebna_now_txt(), 'السيرفر',
            format('شال دخول حساب %s (كان مربوط بالشريك %s، وموافقاته اللي لسه ما اتطبقتش مش هتتحسب)', coalesce(em, p_user::text), pid)));
  return 'ok';
end $$;

-- المدير: كلمة سر مؤقتة لشريك نسي كلمة السر (الشريك هيتطلب منه يغيرها أول ما يدخل)
create or replace function public.lebna_reset_password(p_id uuid, p_user uuid, p_temp text) returns text
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare pid text; em text;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  select partner_id into pid from project_members where project_id = p_id and user_id = p_user and role = 'view';
  if pid is null then raise exception 'LEBNA_NO_USER'; end if;
  if length(coalesce(p_temp, '')) < 8 then raise exception 'LEBNA_SHORT'; end if;
  update auth.users set encrypted_password = crypt(p_temp, gen_salt('bf')),
         raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || '{"pw_set": false}'::jsonb
   where id = p_user returning email into em;
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'system', jsonb_build_array(lebna_now_txt(), 'السيرفر',
            format('المدير عمل كلمة سر مؤقتة لحساب %s (الشريك %s)', em, pid)));
  return 'ok';
end $$;

-- ---------- الصلاحيات ----------

alter table public.app_admins        enable row level security;
alter table public.projects          enable row level security;
alter table public.project_members   enable row level security;
alter table public.project_revisions enable row level security;
alter table public.audit_log         enable row level security;
alter table public.partner_actions   enable row level security;
alter table public.dist_seen         enable row level security;
alter table public.dist_clock        enable row level security;

-- مفيش أي قراءة أو كتابة مباشرة على الجداول. كله عن طريق الدوال اللي فوق.
-- (الـ policies دي احتياطي لو حد فتح صلاحية القراءة بعدين بالغلط)
drop policy if exists r_admins on public.app_admins;
create policy r_admins on public.app_admins for select to authenticated using (user_id = auth.uid());
drop policy if exists r_projects on public.projects;
create policy r_projects on public.projects for select to authenticated using (public.lebna_role(id) is not null);
drop policy if exists r_members on public.project_members;
create policy r_members on public.project_members for select to authenticated
  using (user_id = auth.uid() or public.lebna_role(project_id) = 'mgr');
drop policy if exists r_revisions on public.project_revisions;
create policy r_revisions on public.project_revisions for select to authenticated using (public.lebna_role(project_id) = 'mgr');
drop policy if exists r_audit on public.audit_log;
create policy r_audit on public.audit_log for select to authenticated using (public.lebna_role(project_id) is not null);
drop policy if exists r_actions on public.partner_actions;
create policy r_actions on public.partner_actions for select to authenticated using (public.lebna_role(project_id) is not null);

revoke all on public.app_admins, public.projects, public.project_members, public.project_revisions,
              public.audit_log, public.partner_actions, public.dist_seen, public.dist_clock from anon, authenticated, public;
revoke all on all sequences in schema public from anon, authenticated, public;

revoke execute on all functions in schema public from anon, authenticated, public;
grant execute on function public.lebna_ping() to anon, authenticated;
grant execute on function public.lebna_role(uuid), public.lebna_is_admin() to authenticated;
grant execute on function public.lebna_bootstrap(), public.lebna_load(), public.lebna_peek(),
  public.lebna_create_project(jsonb, uuid, boolean), public.lebna_save(uuid, jsonb, integer), public.lebna_get(uuid),
  public.lebna_act(uuid, text, text, text, numeric), public.lebna_members(uuid),
  public.lebna_link(uuid, text, text), public.lebna_unlink(uuid, uuid), public.lebna_reset_password(uuid, uuid, text),
  public.lebna_audit(uuid, integer), public.lebna_export(uuid) to authenticated;

alter default privileges in schema public revoke execute on functions from anon, authenticated, public;
alter default privileges in schema public revoke all on tables from anon, authenticated, public;

select 'لبنة: قاعدة البيانات جاهزة ✓ (النسخة 3)' as result;
