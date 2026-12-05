-- لبنة: أوامر طوارئ. متتشغلش كلها مرة واحدة.
-- كل وصفة لوحدها: انسخها، غيّر اللي بين < >، والصقها في Supabase > SQL Editor > Run.
-- أي حاجة هنا بتتسجل في سجل السيرفر (audit_log) لو غيّرت المشروع.

-- ============ 1) أشوف الحسابات والمشروعات ============
-- select id, email, created_at from auth.users order by created_at;
-- select id, data->>'name' as name, version, updated_at from public.projects;
-- select * from public.app_admins;
-- select m.project_id, u.email, m.role, m.partner_id from public.project_members m join auth.users u on u.id = m.user_id;

-- ============ 2) الأدمن غلط، أو تسليم التطبيق لحساب تاني ============
-- (الأدمن = أول حساب اتعمل. هو بس اللي يعمل مشروعات جديدة ويربط الشركاء)
-- begin;
-- alter table public.app_admins disable trigger lock_app_admins;
-- delete from public.app_admins;
-- insert into public.app_admins(user_id) select id from auth.users where email = '<الإيميل الصح>';
-- alter table public.app_admins enable trigger lock_app_admins;
-- commit;

-- ============ 3) تغيير مدير مشروع (الحساب اللي بيكتب) ============
-- begin;
-- delete from public.project_members where project_id = '<id المشروع>' and role = 'mgr';
-- insert into public.project_members(project_id, user_id, role)
--   select '<id المشروع>', id, 'mgr' from auth.users where email = '<إيميل المدير الجديد>';
-- commit;

-- ============ 4) أرجّع المشروع لنسخة قديمة ============
-- النسخ المتاحة (نسخة كاملة كل يوم):
-- select id, version, saved_at, data->>'name' from public.project_revisions where project_id = '<id المشروع>' order by saved_at desc;
-- الرجوع (بيعمل نسخة جديدة فوق، والسجل القديم بيفضل زي ما هو):
-- update public.projects p set data = r.data || jsonb_build_object('log', p.data->'log'), version = p.version + 1, updated_at = now()
--   from public.project_revisions r where r.id = <رقم النسخة> and p.id = r.project_id;

-- ============ 5) أرجّع من ملف تصدير (لو Supabase اتمسح) ============
-- الأسهل من التطبيق نفسه: مشروع جديد > "استيراد من ملف" واختار ملف التصدير.

-- ============ 6) المشروع واقف (Paused) ============
-- مش SQL: افتح supabase.com > المشروع > Restore project. البيانات بتفضل موجودة.
