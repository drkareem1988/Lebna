-- =====================================================================
-- لبنة: قاعدة البيانات، النسخة 1
-- الصق الملف ده كله مرة واحدة في Supabase > SQL Editor ودوس Run.
-- آمن لو اتشغل أكتر من مرة (مش بيمسح أي بيانات).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- الجداول ----------

-- مين صاحب التطبيق (أول واحد يدخل بعد التركيب بيبقى هو)
create table if not exists public.app_admins (
  user_id    uuid primary key references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

-- كل مشروع: بياناته كلها في مستند واحد + رقم نسخة بيزيد مع كل حفظ
create table if not exists public.projects (
  id         uuid primary key default gen_random_uuid(),
  data       jsonb not null check (jsonb_typeof(data) = 'object'),
  version    integer not null default 1 check (version >= 1),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

-- مين يدخل على أنهي مشروع: mgr = المدير، view = شريك (عرض + تأكيد/موافقة)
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

-- نسخ قديمة من كل مشروع (نسخة على الأقل كل 30 دقيقة شغل). إضافة بس.
create table if not exists public.project_revisions (
  id         bigserial primary key,
  project_id uuid not null references public.projects(id) on delete restrict,
  version    integer not null,
  data       jsonb not null,
  saved_at   timestamptz not null default now(),
  saved_by   uuid
);
create index if not exists project_revisions_ix on public.project_revisions(project_id, saved_at desc);

-- سجل التعديلات المقفول: كل سطر في سجل المشروع بيتنسخ هنا ومينفعش يتعدل أو يتمسح
create table if not exists public.audit_log (
  id         bigserial primary key,
  project_id uuid not null references public.projects(id) on delete restrict,
  at         timestamptz not null default now(),
  user_id    uuid,
  version    integer,
  entry      jsonb not null
);
create index if not exists audit_log_ix on public.audit_log(project_id, id desc);

-- حاجات الشريك بيعملها من حسابه: تأكيد سلفة، موافقة/رفض توزيع، شاف تنبيه
create table if not exists public.partner_actions (
  id         uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete restrict,
  user_id    uuid not null references auth.users(id) on delete restrict,
  partner_id text not null,
  kind       text not null check (kind in ('conf','ap','rj','ntfok')),
  ref        text not null check (length(ref) between 1 and 100),
  note       text check (note is null or length(note) <= 500),
  created_at timestamptz not null default now()
);
create index if not exists partner_actions_ix on public.partner_actions(project_id, created_at);

-- ---------- منع المسح والتعديل ----------

create or replace function public.lebna_no_change() returns trigger
language plpgsql set search_path = public as $$
begin
  raise exception 'LEBNA_LOCKED: % مقفول، مينفعش يتعدل أو يتمسح', tg_table_name;
end $$;

drop trigger if exists lock_audit on public.audit_log;
create trigger lock_audit before update or delete on public.audit_log
  for each row execute function public.lebna_no_change();
drop trigger if exists lock_revisions on public.project_revisions;
create trigger lock_revisions before update or delete on public.project_revisions
  for each row execute function public.lebna_no_change();
drop trigger if exists lock_actions on public.partner_actions;
create trigger lock_actions before update or delete on public.partner_actions
  for each row execute function public.lebna_no_change();
drop trigger if exists lock_projects_del on public.projects;
create trigger lock_projects_del before delete on public.projects
  for each row execute function public.lebna_no_change();
drop trigger if exists lock_admins on public.app_admins;
create trigger lock_admins before update or delete on public.app_admins
  for each row execute function public.lebna_no_change();
-- منع truncate كمان
drop trigger if exists lock_audit_tr on public.audit_log;
create trigger lock_audit_tr before truncate on public.audit_log
  for each statement execute function public.lebna_no_change();
drop trigger if exists lock_revisions_tr on public.project_revisions;
create trigger lock_revisions_tr before truncate on public.project_revisions
  for each statement execute function public.lebna_no_change();

-- ---------- مع كل حفظ: نسخة قديمة + نسخ سطور السجل الجديدة ----------

create or replace function public.lebna_on_project_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  n_old int := coalesce(jsonb_array_length(old.data->'log'), 0);
  n_new int := coalesce(jsonb_array_length(new.data->'log'), 0);
  i int; summary text; s_old numeric; s_new numeric;
begin
  -- نسخة احتياطية من الحالة القديمة لو آخر نسخة أقدم من 30 دقيقة
  if not exists (select 1 from project_revisions
                 where project_id = old.id and saved_at > now() - interval '30 minutes') then
    insert into project_revisions(project_id, version, data, saved_by)
    values (old.id, old.version, old.data, auth.uid());
  end if;
  -- ملخص الحفظ: أنهي قوايم زادت أو قلّت، ومجموع المصروفات قبل وبعد (حتى لو التطبيق مكتبش سطر في السجل)
  select string_agg(format('%s %s←%s', k.lbl, coalesce(jsonb_array_length(old.data->k.key),0), coalesce(jsonb_array_length(new.data->k.key),0)), '، ')
    into summary
    from (values ('exps','مصروفات'),('caps','دفعات رأس مال'),('advs','سلف'),('dists','توزيعات'),('units','وحدات'),
                 ('partners','شركاء'),('kpays','سداد موردين'),('mpays','سداد للمدير'),('loans','قروض'),('counts','جرد خزنة'),
                 ('cancels','إلغاء بيع'),('outs','خروج شركاء'),('items','بنود'),('payees','جهات')) as k(key, lbl)
   where coalesce(jsonb_array_length(old.data->k.key),0) <> coalesce(jsonb_array_length(new.data->k.key),0);
  select coalesce(sum((e->>'amt')::numeric),0) into s_old from jsonb_array_elements(coalesce(old.data->'exps','[]')) e;
  select coalesce(sum((e->>'amt')::numeric),0) into s_new from jsonb_array_elements(coalesce(new.data->'exps','[]')) e;
  if s_old <> s_new then
    summary := concat_ws('، ', summary, format('مجموع المصروفات %s←%s', s_old, s_new));
  end if;
  insert into audit_log(project_id, user_id, version, entry)
  values (new.id, auth.uid(), new.version,
          jsonb_build_array(to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI'), 'السيرفر',
                            format('حفظ نسخة %s%s', new.version, coalesce(': ' || nullif(summary, ''), ''))));
  -- السطور الجديدة في السجل بتتضاف في أول الليستة، فبننسخها من الأقدم للأحدث
  if n_new > n_old then
    for i in reverse (n_new - n_old - 1)..0 loop
      insert into audit_log(project_id, user_id, version, entry)
      values (new.id, auth.uid(), new.version, new.data->'log'->i);
    end loop;
  end if;
  return new;
end $$;

drop trigger if exists on_project_update on public.projects;
create trigger on_project_update after update on public.projects
  for each row execute function public.lebna_on_project_update();

-- ---------- دوال مساعدة ----------

create or replace function public.lebna_role(p_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select role from project_members where project_id = p_id and user_id = auth.uid()
$$;

create or replace function public.lebna_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from app_admins where user_id = auth.uid())
$$;

-- التأكد إن السجل اتضافله بس (محدش مسح أو غيّر سطر قديم)
create or replace function public.lebna_log_ok(p_old jsonb, p_new jsonb) returns boolean
language plpgsql immutable set search_path = public as $$
declare
  o jsonb := coalesce(p_old->'log', '[]'::jsonb);
  n jsonb := coalesce(p_new->'log', '[]'::jsonb);
  lo int; ln int; tail jsonb;
begin
  if jsonb_typeof(n) <> 'array' then return false; end if;
  lo := jsonb_array_length(o); ln := jsonb_array_length(n);
  if ln < lo then return false; end if;
  if lo = 0 then return true; end if;
  select coalesce(jsonb_agg(e order by k), '[]'::jsonb) into tail
    from jsonb_array_elements(n) with ordinality as t(e, k)
   where k > ln - lo;
  return tail = o;
end $$;

-- ---------- الدوال اللي التطبيق بيكلمها ----------

-- للتأكد إن السيرفر صاحي (بتستخدمه مهمة أسبوعية عشان Supabase ميناموش)
create or replace function public.lebna_ping() returns text
language sql stable as $$ select 'ok'::text $$;

-- أول دخول: لو مفيش صاحب للتطبيق، اللي داخل بيبقى هو المدير
create or replace function public.lebna_bootstrap() returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'LEBNA_AUTH'; end if;
  lock table app_admins in exclusive mode;
  if not exists (select 1 from app_admins) then
    insert into app_admins(user_id) values (auth.uid());
  end if;
  return exists (select 1 from app_admins where user_id = auth.uid());
end $$;

-- كل المشاريع اللي المستخدم ليه حق يشوفها + حاجات الشركاء عليها
create or replace function public.lebna_load() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'admin', exists (select 1 from app_admins where user_id = auth.uid()),
    'projects', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'version', p.version, 'data', p.data,
        'role', m.role, 'partner_id', m.partner_id,
        'acts', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', a.id, 'pid', a.partner_id, 'kind', a.kind,
                    'ref', a.ref, 'note', a.note, 'at', a.created_at) order by a.created_at)
                  from partner_actions a where a.project_id = p.id), '[]'::jsonb)
      ) order by p.created_at)
      from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
    ), '[]'::jsonb))
$$;

-- نسخة خفيفة للمتابعة كل دقيقة: رقم النسخة وعدد حاجات الشركاء بس
create or replace function public.lebna_peek() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', p.id, 'version', p.version,
    'acts', (select count(*) from partner_actions a where a.project_id = p.id))), '[]'::jsonb)
  from projects p join project_members m on m.project_id = p.id and m.user_id = auth.uid()
$$;

-- مشروع جديد (صاحب التطبيق بس)
create or replace function public.lebna_create_project(p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  if not lebna_is_admin() then raise exception 'LEBNA_DENIED'; end if;
  if jsonb_typeof(p_data) <> 'object' or octet_length(p_data::text) > 5000000 then
    raise exception 'LEBNA_BAD_DATA';
  end if;
  insert into projects(data, created_by, updated_by) values (p_data, auth.uid(), auth.uid())
    returning id into new_id;
  insert into project_members(project_id, user_id, role) values (new_id, auth.uid(), 'mgr');
  insert into audit_log(project_id, user_id, version, entry)
    values (new_id, auth.uid(), 1, jsonb_build_array(to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI'), 'النظام', 'المشروع اتعمل على السيرفر'));
  return jsonb_build_object('id', new_id, 'version', 1);
end $$;

-- حفظ المشروع (المدير بس). لو حد حفظ قبله من جهاز تاني بيرجع LEBNA_CONFLICT
create or replace function public.lebna_save(p_id uuid, p_data jsonb, p_base integer) returns integer
language plpgsql security definer set search_path = public as $$
declare cur projects%rowtype; v int;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  if jsonb_typeof(p_data) <> 'object' or octet_length(p_data::text) > 5000000 then
    raise exception 'LEBNA_BAD_DATA';
  end if;
  select * into cur from projects where id = p_id for update;
  if cur.version <> p_base then raise exception 'LEBNA_CONFLICT'; end if;
  if not lebna_log_ok(cur.data, p_data) then raise exception 'LEBNA_LOG'; end if;
  update projects set data = p_data, version = version + 1, updated_at = now(), updated_by = auth.uid()
   where id = p_id returning version into v;
  return v;
end $$;

-- الشريك: تأكيد سلفة / موافقة أو رفض توزيع / شاف تنبيه
create or replace function public.lebna_act(p_id uuid, p_kind text, p_ref text, p_note text default null)
returns uuid
language plpgsql security definer set search_path = public as $$
declare m project_members%rowtype; new_id uuid;
begin
  select * into m from project_members where project_id = p_id and user_id = auth.uid();
  if not found or m.role <> 'view' or m.partner_id is null then raise exception 'LEBNA_DENIED'; end if;
  if p_kind = 'rj' and coalesce(btrim(p_note), '') = '' then raise exception 'LEBNA_NOTE'; end if;
  if (select count(*) from partner_actions
       where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'LEBNA_RATE';
  end if;
  insert into partner_actions(project_id, user_id, partner_id, kind, ref, note)
    values (p_id, auth.uid(), m.partner_id, p_kind, p_ref, nullif(btrim(p_note), ''))
    returning id into new_id;
  return new_id;
end $$;

-- المدير: مين ليه دخول على المشروع
create or replace function public.lebna_members(p_id uuid)
returns table(user_id uuid, email text, role text, partner_id text)
language plpgsql stable security definer set search_path = public as $$
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  return query
    select m.user_id, u.email::text, m.role, m.partner_id
      from project_members m join auth.users u on u.id = m.user_id
     where m.project_id = p_id order by m.created_at;
end $$;

-- المدير: يربط حساب (اتعمل في Supabase) بشريك في المشروع
create or replace function public.lebna_link(p_id uuid, p_email text, p_partner text) returns text
language plpgsql security definer set search_path = public as $$
declare uid uuid; pdata jsonb;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  select id into uid from auth.users where lower(email) = lower(btrim(p_email));
  if uid is null then raise exception 'LEBNA_NO_USER'; end if;
  if uid = auth.uid() then raise exception 'LEBNA_SELF'; end if;
  select data into pdata from projects where id = p_id;
  if not exists (select 1 from jsonb_array_elements(pdata->'partners') x
                  where x->>'id' = p_partner and coalesce((x->>'m')::text, '0') in ('0','false','null')) then
    raise exception 'LEBNA_NO_PARTNER';
  end if;
  if exists (select 1 from project_members where project_id = p_id and partner_id = p_partner and user_id <> uid) then
    raise exception 'LEBNA_TAKEN';
  end if;
  if exists (select 1 from project_members where project_id = p_id and user_id = uid and role = 'mgr') then
    raise exception 'LEBNA_SELF';
  end if;
  insert into project_members(project_id, user_id, role, partner_id) values (p_id, uid, 'view', p_partner)
    on conflict (project_id, user_id) do update set partner_id = excluded.partner_id;
  insert into audit_log(project_id, user_id, entry)
    values (p_id, auth.uid(), jsonb_build_array(to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI'), 'النظام', 'ربط حساب ' || p_email || ' بالشريك ' || p_partner));
  return 'ok';
end $$;

-- المدير: يشيل دخول حساب من المشروع (الحساب نفسه بيفضل، بس ميشوفش المشروع)
create or replace function public.lebna_unlink(p_id uuid, p_user uuid) returns text
language plpgsql security definer set search_path = public as $$
declare em text;
begin
  if lebna_role(p_id) is distinct from 'mgr' then raise exception 'LEBNA_DENIED'; end if;
  if p_user = auth.uid() then raise exception 'LEBNA_SELF'; end if;
  select u.email into em from auth.users u where u.id = p_user;
  delete from project_members where project_id = p_id and user_id = p_user and role = 'view';
  insert into audit_log(project_id, user_id, entry)
    values (p_id, auth.uid(), jsonb_build_array(to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI'), 'النظام', 'شال دخول حساب ' || coalesce(em, p_user::text)));
  return 'ok';
end $$;

-- ---------- الصلاحيات ----------

alter table public.app_admins        enable row level security;
alter table public.projects          enable row level security;
alter table public.project_members   enable row level security;
alter table public.project_revisions enable row level security;
alter table public.audit_log         enable row level security;
alter table public.partner_actions   enable row level security;

-- القراءة المباشرة: كل واحد يشوف مشاريعه بس. الكتابة كلها عن طريق الدوال اللي فوق.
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

revoke all on public.app_admins, public.projects, public.project_members,
              public.project_revisions, public.audit_log, public.partner_actions from anon, authenticated, public;
grant select on public.app_admins, public.projects, public.project_members,
              public.project_revisions, public.audit_log, public.partner_actions to authenticated;
revoke all on all sequences in schema public from anon, authenticated, public;

revoke execute on all functions in schema public from anon, authenticated, public;
grant execute on function public.lebna_ping() to anon, authenticated;
-- الدالتين دول بيستخدمهم فحص الصلاحيات نفسه، فلازم يبقوا متاحين
grant execute on function public.lebna_role(uuid), public.lebna_is_admin() to authenticated;
grant execute on function public.lebna_bootstrap(), public.lebna_load(), public.lebna_peek(),
  public.lebna_create_project(jsonb), public.lebna_save(uuid, jsonb, integer),
  public.lebna_act(uuid, text, text, text), public.lebna_members(uuid),
  public.lebna_link(uuid, text, text), public.lebna_unlink(uuid, uuid) to authenticated;

-- خلّي أي دالة جديدة متتفتحش لوحدها للناس
alter default privileges in schema public revoke execute on functions from anon, authenticated, public;

select 'لبنة: قاعدة البيانات جاهزة ✓' as result;
