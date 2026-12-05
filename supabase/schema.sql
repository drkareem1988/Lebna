-- =====================================================================
-- لبنة: قاعدة البيانات، النسخة 2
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

-- نسخة كاملة من المشروع كل 6 ساعات شغل (التفاصيل بينهم في audit_log)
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

-- أول مرة السيرفر شاف كل توزيع (عشان مهلة الـ 7 أيام تتحسب بساعة السيرفر مش بتاريخ مكتوب)
create table if not exists public.dist_seen (
  project_id uuid not null references public.projects(id) on delete restrict,
  dist_id    text not null,
  seen_at    timestamptz not null default now(),
  primary key (project_id, dist_id)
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
  foreach t in array array['audit_log','project_revisions','partner_actions','dist_seen','app_admins'] loop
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

-- قوايم الفلوس والبيانات المهمة اللي بنراجعها في كل حفظ
create or replace function public.lebna_keys() returns text[]
language sql immutable set search_path = public, pg_temp as $$
  select array['exps','caps','advs','dists','units','partners','kpays','mpays','loans','counts',
               'cancels','outs','items','payees','ntf','shh']
$$;

create or replace function public.lebna_arr(j jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(j) = 'array' then j else '[]'::jsonb end
$$;

create or replace function public.lebna_num(j jsonb) returns numeric
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(j) = 'number' then (j #>> '{}')::numeric end
$$;

-- فحص شكل البيانات: القوايم قوايم، الأرقام أرقام، ومفيش رقم تعريف متكرر
create or replace function public.lebna_validate(d jsonb) returns void
language plpgsql immutable set search_path = public, pg_temp as $$
declare k text; e jsonb; f text;
begin
  if d is null or jsonb_typeof(d) <> 'object' then raise exception 'LEBNA_BAD_DATA: المشروع'; end if;
  if octet_length(d::text) > 5000000 then raise exception 'LEBNA_BAD_DATA: حجم كبير'; end if;
  if jsonb_typeof(d->'log') is distinct from 'array' then raise exception 'LEBNA_BAD_DATA: log'; end if;
  foreach k in array lebna_keys() || array['boq','mats','acts'] loop
    if d ? k and jsonb_typeof(d->k) <> 'array' then raise exception 'LEBNA_BAD_DATA: %', k; end if;
  end loop;
  foreach k in array lebna_keys() loop
    for e in select x from jsonb_array_elements(lebna_arr(d->k)) x loop
      if jsonb_typeof(e) <> 'object' then raise exception 'LEBNA_BAD_DATA: % فيه عنصر مش object', k; end if;
      if e ? 'id' and (jsonb_typeof(e->'id') <> 'string' or e->>'id' = '') then raise exception 'LEBNA_BAD_DATA: % id', k; end if;
      foreach f in array array['amt','a','p','pct','b'] loop
        if e ? f and jsonb_typeof(e->f) not in ('number','null') then
          raise exception 'LEBNA_BAD_DATA: %.% لازم رقم', k, f;
        end if;
      end loop;
    end loop;
    if (select count(x->>'id') <> count(distinct x->>'id') from jsonb_array_elements(lebna_arr(d->k)) x) then
      raise exception 'LEBNA_BAD_DATA: % فيه رقم تعريف متكرر', k;
    end if;
  end loop;
end $$;

-- الفرق بين نسختين: كل سجل اتضاف أو اتمسح أو اتغير، بقيمته قبل وبعد
create or replace function public.lebna_diff(o jsonb, n jsonb) returns jsonb
language sql immutable set search_path = public, pg_temp as $$
  with k(k) as (select unnest(lebna_keys())),
  a as (select k, coalesce(x->>'id', x->>'pid', 'i' || i) id, x e
          from k, jsonb_array_elements(lebna_arr(o->k)) with ordinality t(x, i)),
  b as (select k, coalesce(x->>'id', x->>'pid', 'i' || i) id, x e
          from k, jsonb_array_elements(lebna_arr(n->k)) with ordinality t(x, i))
  select coalesce(jsonb_agg(jsonb_build_object('k', coalesce(a.k, b.k), 'id', coalesce(a.id, b.id), 'old', a.e, 'new', b.e)
                            order by coalesce(a.k, b.k), coalesce(a.id, b.id)), '[]'::jsonb)
    from a full join b on a.k = b.k and a.id = b.id
   where a.e is distinct from b.e
$$;

-- نفس الفرق بس كلام مقروء
create or replace function public.lebna_diff_text(df jsonb) returns text
language sql immutable set search_path = public, pg_temp as $$
  with x as (
    select r->>'k' k, r->>'id' id, nullif(r->'old', 'null'::jsonb) o, nullif(r->'new', 'null'::jsonb) n,
           case when r->>'k' = 'units' then lebna_num(r->'old'->'p') else coalesce(lebna_num(r->'old'->'amt'), lebna_num(r->'old'->'a'), lebna_num(r->'old'->'p'), lebna_num(r->'old'->'pct'), lebna_num(r->'old'->'b')) end vo,
           case when r->>'k' = 'units' then lebna_num(r->'new'->'p') else coalesce(lebna_num(r->'new'->'amt'), lebna_num(r->'new'->'a'), lebna_num(r->'new'->'p'), lebna_num(r->'new'->'pct'), lebna_num(r->'new'->'b')) end vn
      from jsonb_array_elements(df) r),
  l(k, lbl) as (values ('exps','مصروف'),('caps','دفعة رأس مال'),('advs','سلفة'),('dists','توزيع'),('units','وحدة'),
                       ('partners','شريك'),('kpays','سداد مورد'),('mpays','رد للمدير'),('loans','قرض'),('counts','جرد خزنة'),
                       ('cancels','إلغاء بيع'),('outs','خروج شريك'),('items','بند'),('payees','جهة'),('ntf','تنبيه'),('shh','تعديل نسب'))
  select string_agg(
           format('%s %s %s', coalesce(l.lbl, x.k), coalesce(nullif(x.n->>'n',''), nullif(x.n->>'desc',''), nullif(x.o->>'n',''), nullif(x.o->>'desc',''), x.id),
             case when x.o is null then 'اتضاف' || coalesce(' ' || x.vn::text, '')
                  when x.n is null then 'اتمسح' || coalesce(' ' || x.vo::text, '')
                  when x.vo is distinct from x.vn then 'اتعدل ' || coalesce(x.vo::text, '-') || '←' || coalesce(x.vn::text, '-')
                  when (x.o->>'d') is distinct from (x.n->>'d') then 'اتغير تاريخه ' || coalesce(x.o->>'d', '-') || '←' || coalesce(x.n->>'d', '-')
                  else 'اتعدل' end), '، ' order by x.k, x.id)
    from x left join l on l.k = x.k
$$;

-- السيرفر بيتأكد إن أي تأكيد سلفة أو موافقة/رفض توزيع أو "شفت التنبيه" جاي من حساب الشريك نفسه،
-- وإن التوزيع اتنفذ بموافقة الكل أو بالأغلبية بعد 7 أيام فعلًا بساعة السيرفر
create or replace function public.lebna_check(p_id uuid, o jsonb, n jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  x jsonb; ox jsonb; k text; v jsonb; seen timestamptz; all_ok boolean; yes_pct numeric;
  today_c text := to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD');
  yday_c  text := to_char((now() at time zone 'Africa/Cairo') - interval '1 day', 'YYYY-MM-DD');
  last_kind text;
begin
  -- السلف
  for x in select e from jsonb_array_elements(lebna_arr(n->'advs')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'advs')) e where e->>'id' = x->>'id' limit 1);
    if x->'ok' = 'true'::jsonb then
      if ox is null or ox->'ok' is distinct from 'true'::jsonb then
        if not exists (select 1 from partner_actions a where a.project_id = p_id and a.kind = 'conf'
                        and a.ref = x->>'id' and a.partner_id = x->>'pid' and a.amt = lebna_num(x->'a')) then
          raise exception 'LEBNA_TERMS: تأكيد سلفة من غير حساب الشريك';
        end if;
      elsif (ox->'a') is distinct from (x->'a') or (ox->>'pid') is distinct from (x->>'pid') then
        raise exception 'LEBNA_TERMS: سلفة متأكدة مينفعش مبلغها أو صاحبها يتغير';
      end if;
    elsif ox is not null and ox->'ok' = 'true'::jsonb then
      raise exception 'LEBNA_TERMS: تأكيد السلفة مينفعش يتشال';
    end if;
  end loop;

  -- التوزيعات
  for x in select e from jsonb_array_elements(lebna_arr(n->'dists')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'dists')) e where e->>'id' = x->>'id' limit 1);
    insert into dist_seen(project_id, dist_id) values (p_id, x->>'id') on conflict do nothing;
    if ox is not null and (ox->'amt') is distinct from (x->'amt')
       and (coalesce(ox->'ap', '{}'::jsonb) <> '{}'::jsonb or ox->'done' = 'true'::jsonb) then
      raise exception 'LEBNA_TERMS: مبلغ توزيع عليه موافقات مينفعش يتغير. اسحبه واعمل واحد جديد';
    end if;
    -- كل موافقة جديدة لازم يكون ليها أصل من حساب الشريك بنفس المبلغ، وآخر حاجة عملها تبقى موافقة
    for k in select jsonb_object_keys(case when jsonb_typeof(x->'ap') = 'object' then x->'ap' else '{}'::jsonb end) loop
      if ox is null or not coalesce(ox->'ap', '{}'::jsonb) ? k then
        select a.kind into last_kind from partner_actions a
         where a.project_id = p_id and a.ref = x->>'id' and a.partner_id = k and a.kind in ('ap','rj')
         order by a.created_at desc limit 1;
        if last_kind is distinct from 'ap' or not exists (
             select 1 from partner_actions a where a.project_id = p_id and a.ref = x->>'id' and a.partner_id = k
                and a.kind = 'ap' and a.amt = lebna_num(x->'amt')) then
          raise exception 'LEBNA_TERMS: موافقة على توزيع من غير حساب الشريك';
        end if;
      end if;
    end loop;
    for k, v in select * from jsonb_each(case when jsonb_typeof(x->'rj') = 'object' then x->'rj' else '{}'::jsonb end) loop
      if ox is null or (ox->'rj'->k) is distinct from v then
        if not exists (select 1 from partner_actions a where a.project_id = p_id and a.ref = x->>'id'
                        and a.partner_id = k and a.kind = 'rj' and a.note = v #>> '{}') then
          raise exception 'LEBNA_TERMS: رفض توزيع من غير حساب الشريك';
        end if;
      end if;
    end loop;
    -- التنفيذ
    if x->'done' = 'true'::jsonb and (ox is null or ox->'done' is distinct from 'true'::jsonb) then
      if (x->>'xd') not in (today_c, yday_c) then
        raise exception 'LEBNA_TERMS: تاريخ تنفيذ التوزيع لازم يبقى النهارده';
      end if;
      select bool_and(coalesce(x->'ap', '{}'::jsonb) ? (p->>'id')) into all_ok
        from jsonb_array_elements(lebna_arr(n->'partners')) p
       where coalesce(p->>'m', '') not in ('1', 'true');
      if not coalesce(all_ok, true) then
        select seen_at into seen from dist_seen where project_id = p_id and dist_id = x->>'id';
        select coalesce(sum(lebna_num(p->'pct')), 0) into yes_pct
          from jsonb_array_elements(lebna_arr(n->'partners')) p
         where coalesce(p->>'m', '') in ('1', 'true') or coalesce(x->'ap', '{}'::jsonb) ? (p->>'id');
        if seen is null or seen > now() - interval '7 days' or yes_pct <= 50 then
          raise exception 'LEBNA_TERMS: التوزيع محتاج موافقة الكل، أو أكتر من 50٪ بعد 7 أيام';
        end if;
      end if;
    elsif ox is not null and ox->'done' = 'true'::jsonb and x->'done' is distinct from 'true'::jsonb then
      raise exception 'LEBNA_TERMS: توزيع اتنفذ مينفعش يرجع';
    end if;
  end loop;
  -- توزيع اتنفذ مينفعش يتمسح
  if exists (select 1 from jsonb_array_elements(lebna_arr(o->'dists')) e
              where e->'done' = 'true'::jsonb
                and not exists (select 1 from jsonb_array_elements(lebna_arr(n->'dists')) f where f->>'id' = e->>'id')) then
    raise exception 'LEBNA_TERMS: توزيع اتنفذ مينفعش يتمسح';
  end if;

  -- "شفت التنبيه"
  for x in select e from jsonb_array_elements(lebna_arr(n->'ntf')) e loop
    ox := (select e from jsonb_array_elements(lebna_arr(o->'ntf')) e where e->>'id' = x->>'id' limit 1);
    for k in select jsonb_object_keys(case when jsonb_typeof(x->'seen') = 'object' then x->'seen' else '{}'::jsonb end) loop
      if (ox is null or not coalesce(ox->'seen', '{}'::jsonb) ? k)
         and not exists (select 1 from partner_actions a where a.project_id = p_id and a.kind = 'ntfok'
                          and a.ref = x->>'id' and a.partner_id = k) then
        raise exception 'LEBNA_TERMS: "شاف التنبيه" من غير حساب الشريك';
      end if;
    end loop;
  end loop;

  -- مسح مشروع: فاضي بس
  if n->'deleted' = 'true'::jsonb and o->'deleted' is distinct from 'true'::jsonb then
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

-- ---------- مع كل حفظ: سجل السيرفر + نسخة كل 6 ساعات ----------

create or replace function public.lebna_on_project_update() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n_old int := jsonb_array_length(lebna_arr(old.data->'log'));
  n_new int := jsonb_array_length(lebna_arr(new.data->'log'));
  i int; df jsonb; txt text;
begin
  if not exists (select 1 from project_revisions
                 where project_id = old.id and saved_at > now() - interval '6 hours') then
    insert into project_revisions(project_id, version, data, saved_by)
    values (old.id, old.version, old.data, old.updated_by);
  end if;
  df := lebna_diff(old.data, new.data);
  txt := lebna_diff_text(df);
  insert into audit_log(project_id, user_id, version, source, entry, diff)
  values (new.id, auth.uid(), new.version, 'save',
          jsonb_build_array(lebna_now_txt(), 'السيرفر',
                            format('حفظ نسخة %s%s', new.version, coalesce(': ' || nullif(txt, ''), ''))),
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

create or replace function public.lebna_load() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'admin', exists (select 1 from app_admins where user_id = auth.uid()),
    'projects', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'version', p.version, 'data', p.data,
        'role', m.role, 'partner_id', m.partner_id,
        'acts', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', a.id, 'pid', a.partner_id, 'kind', a.kind,
                    'ref', a.ref, 'note', a.note, 'amt', a.amt, 'at', a.created_at) order by a.created_at)
                  from partner_actions a where a.project_id = p.id), '[]'::jsonb)
      ) order by p.created_at)
      from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
      where p.data->'deleted' is distinct from 'true'::jsonb
    ), '[]'::jsonb))
$$;

create or replace function public.lebna_peek() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id, 'version', p.version,
    'acts', (select count(*) from partner_actions a where a.project_id = p.id))), '[]'::jsonb)
  from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
  where p.data->'deleted' is distinct from 'true'::jsonb
$$;

create or replace function public.lebna_create_project(p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare new_id uuid;
begin
  if not lebna_is_admin() then raise exception 'LEBNA_DENIED'; end if;
  perform lebna_validate(p_data);
  perform lebna_check(gen_random_uuid(), '{}'::jsonb, p_data);
  insert into projects(data, created_by, updated_by) values (p_data, auth.uid(), auth.uid())
    returning id into new_id;
  insert into project_members(project_id, user_id, role) values (new_id, auth.uid(), 'mgr');
  insert into audit_log(project_id, user_id, version, source, entry, diff)
    values (new_id, auth.uid(), 1, 'system',
            jsonb_build_array(lebna_now_txt(), 'السيرفر', 'المشروع اتعمل: ' || coalesce(lebna_diff_text(lebna_diff('{}', p_data)), '')),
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
  if cur.data->'deleted' = 'true'::jsonb then raise exception 'LEBNA_DENIED'; end if;
  if not lebna_log_ok(cur.data, p_data) then raise exception 'LEBNA_LOG'; end if;
  perform lebna_check(p_id, cur.data, p_data);
  update projects set data = p_data, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v;
  return v;
end $$;

-- الشريك: تأكيد سلفة / موافقة أو رفض توزيع / شاف تنبيه
create or replace function public.lebna_act(p_id uuid, p_kind text, p_ref text, p_note text default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare m project_members%rowtype; d jsonb; x jsonb; a numeric; new_id uuid; pname text; what text;
begin
  select * into m from project_members where project_id = p_id and user_id = auth.uid();
  if not found or m.role <> 'view' or m.partner_id is null then raise exception 'LEBNA_DENIED'; end if;
  select data into d from projects where id = p_id;
  if d->'deleted' = 'true'::jsonb then raise exception 'LEBNA_DENIED'; end if;
  if (select count(*) from partner_actions
       where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'LEBNA_RATE';
  end if;
  pname := coalesce((select p->>'n' from jsonb_array_elements(lebna_arr(d->'partners')) p where p->>'id' = m.partner_id limit 1), m.partner_id);
  if p_kind = 'conf' then
    x := (select e from jsonb_array_elements(lebna_arr(d->'advs')) e where e->>'id' = p_ref limit 1);
    if x is null or x->>'pid' <> m.partner_id then raise exception 'LEBNA_NO_REF'; end if;
    a := lebna_num(x->'a'); what := format('أكّد استلام سلفة %s', a);
  elsif p_kind in ('ap', 'rj') then
    x := (select e from jsonb_array_elements(lebna_arr(d->'dists')) e where e->>'id' = p_ref limit 1);
    if x is null or x->'done' = 'true'::jsonb or x->'wd' = 'true'::jsonb then raise exception 'LEBNA_NO_REF'; end if;
    if p_kind = 'rj' and coalesce(btrim(p_note), '') = '' then raise exception 'LEBNA_NOTE'; end if;
    a := lebna_num(x->'amt');
    what := case when p_kind = 'ap' then format('وافق على توزيع %s', a) else format('رفض توزيع %s: %s', a, btrim(p_note)) end;
  elsif p_kind = 'ntfok' then
    if not exists (select 1 from jsonb_array_elements(lebna_arr(d->'ntf')) e where e->>'id' = p_ref) then
      raise exception 'LEBNA_NO_REF';
    end if;
    what := 'شاف تنبيه تعديل النسب';
  else
    raise exception 'LEBNA_DENIED';
  end if;
  insert into partner_actions(project_id, user_id, partner_id, kind, ref, note, amt)
    values (p_id, auth.uid(), m.partner_id, p_kind, p_ref, nullif(btrim(p_note), ''), a)
    returning id into new_id;
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'partner', jsonb_build_array(lebna_now_txt(), pname || ' (من حسابه)', what));
  return new_id;
end $$;

-- سجل السيرفر المقفول (لكل الشركاء)، من الأحدث للأقدم
create or replace function public.lebna_audit(p_id uuid, p_limit integer default 300)
returns table(id bigint, at timestamptz, source text, who text, entry jsonb)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if lebna_role(p_id) is null then raise exception 'LEBNA_DENIED'; end if;
  return query
    select l.id, l.at, l.source,
           case when m.role = 'mgr' then 'المدير'
                when m.partner_id is not null then coalesce((select p->>'n' from projects pr, jsonb_array_elements(lebna_arr(pr.data->'partners')) p
                                                              where pr.id = p_id and p->>'id' = m.partner_id limit 1), 'شريك')
                when l.user_id is null then 'السيرفر'
                else 'حساب مش مربوط دلوقتي' end,
           l.entry
      from audit_log l
      left join project_members m on m.project_id = l.project_id and m.user_id = l.user_id
     where l.project_id = p_id
     order by l.id desc
     limit least(greatest(coalesce(p_limit, 300), 1), 2000);
end $$;

-- تصدير كامل لمشروع (للنسخ الاحتياطي): المشروع + حاجات الشركاء + السجل المقفول (+ النسخ القديمة للمدير)
create or replace function public.lebna_export(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r text := lebna_role(p_id);
begin
  if r is null then raise exception 'LEBNA_DENIED'; end if;
  return jsonb_build_object(
    'project', (select to_jsonb(p) from projects p where p.id = p_id),
    'partner_actions', coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at) from partner_actions a where a.project_id = p_id), '[]'),
    'audit_log', coalesce((select jsonb_agg(to_jsonb(l) order by l.id) from audit_log l where l.project_id = p_id), '[]'),
    'dist_seen', coalesce((select jsonb_agg(to_jsonb(s)) from dist_seen s where s.project_id = p_id), '[]'),
    'members', case when r = 'mgr' then coalesce((select jsonb_agg(jsonb_build_object('email', u.email, 'role', m.role, 'partner_id', m.partner_id))
                    from project_members m join auth.users u on u.id = m.user_id where m.project_id = p_id), '[]') end,
    'revisions', case when r = 'mgr' then coalesce((select jsonb_agg(to_jsonb(v) order by v.id) from project_revisions v where v.project_id = p_id), '[]') end);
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
   where p->>'id' = p_partner and coalesce(p->>'m', '') not in ('1', 'true') limit 1;
  if pname is null then raise exception 'LEBNA_NO_PARTNER'; end if;
  if exists (select 1 from project_members where project_id = p_id and partner_id = p_partner and user_id <> uid) then
    raise exception 'LEBNA_TAKEN';
  end if;
  if exists (select 1 from project_members where project_id = p_id and user_id = uid and role = 'mgr') then
    raise exception 'LEBNA_SELF';
  end if;
  -- لو الشريك ده كان مربوط قبل كده بحساب تاني، بنكتبها صريح في السجل عشان الكل يشوفها
  select string_agg(distinct u.email, ', ') into prev
    from partner_actions a join auth.users u on u.id = a.user_id
   where a.project_id = p_id and a.partner_id = p_partner and a.user_id <> uid;
  insert into project_members(project_id, user_id, role, partner_id) values (p_id, uid, 'view', p_partner)
    on conflict (project_id, user_id) do update set partner_id = excluded.partner_id;
  insert into audit_log(project_id, user_id, source, entry)
    values (p_id, auth.uid(), 'system', jsonb_build_array(lebna_now_txt(), 'السيرفر',
            format('ربط حساب %s بالشريك %s%s', lower(btrim(p_email)), pname,
                   coalesce(' (تنبيه: الشريك ده كان مربوط قبل كده بحساب تاني: ' || prev || ')', ''))));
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
            format('شال دخول حساب %s (كان مربوط بالشريك %s)', coalesce(em, p_user::text), pid)));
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
              public.audit_log, public.partner_actions, public.dist_seen from anon, authenticated, public;
revoke all on all sequences in schema public from anon, authenticated, public;

revoke execute on all functions in schema public from anon, authenticated, public;
grant execute on function public.lebna_ping() to anon, authenticated;
grant execute on function public.lebna_role(uuid), public.lebna_is_admin() to authenticated;
grant execute on function public.lebna_bootstrap(), public.lebna_load(), public.lebna_peek(),
  public.lebna_create_project(jsonb), public.lebna_save(uuid, jsonb, integer),
  public.lebna_act(uuid, text, text, text), public.lebna_members(uuid),
  public.lebna_link(uuid, text, text), public.lebna_unlink(uuid, uuid),
  public.lebna_audit(uuid, integer), public.lebna_export(uuid) to authenticated;

alter default privileges in schema public revoke execute on functions from anon, authenticated, public;
alter default privileges in schema public revoke all on tables from anon, authenticated, public;

select 'لبنة: قاعدة البيانات جاهزة ✓ (النسخة 2)' as result;
