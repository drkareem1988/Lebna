-- اختبارات الصلاحيات والقواعد (على قاعدة تجريبية فيها auth.users وهمي)
\set ON_ERROR_STOP 0
\set K '00000000-0000-0000-0000-00000000000a'
\set A '00000000-0000-0000-0000-00000000000b'
\set E '00000000-0000-0000-0000-00000000000c'
set role authenticated;
select set_config('request.jwt.claim.sub', :'A', false);
select lebna_bootstrap() as ahmed_not_first_user_false;
select set_config('request.jwt.claim.sub', :'K', false);
select lebna_bootstrap() as kareem_admin;
select lebna_create_project('{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":100,"d":"2026-12-01"}],"advs":[],"dists":[],"log":[["t","كريم","a"]]}') ->> 'id' as pid \gset
select lebna_save(:'pid', '{"log":[]}', null) as null_base_fail;
select lebna_save(:'pid', '{"name":"P","exps":[{"id":"e1","amt":"1,000"}],"log":[["t","كريم","a"]]}', 1) as bad_amt_fail;
select lebna_save(:'pid', '{"name":"P","exps":[{"id":"e1","amt":1},{"id":"e1","amt":2}],"log":[["t","كريم","a"]]}', 1) as dup_id_fail;
-- مدير بيزوّر موافقة وتأكيد
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":100}],"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}],"dists":[],"log":[["t","كريم","a"]]}', 1) as forged_conf_fail;
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":150,"d":"2026-12-02"}],"advs":[{"id":"a1","pid":"p1","a":500,"ok":false}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{}}],"log":[["t","كريم","a"]]}', 1) as forged_ap_fail;
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":150,"d":"2026-12-02"}],"advs":[{"id":"a1","pid":"p1","a":500,"ok":false}],"dists":[{"id":"d1","amt":1000,"ap":{},"rj":{}}],"log":[["t2","كريم","b"],["t","كريم","a"]]}', 1) as v2;
select lebna_link(:'pid','ahmed@x.com','p1') as link;
-- الشريك
select set_config('request.jwt.claim.sub', :'A', false);
select lebna_act(:'pid','conf','a1') is not null as conf_ok;
select lebna_act(:'pid','ap','d1') is not null as ap_ok;
select lebna_act(:'pid','ap','nope') as missing_ref_fail;
select lebna_save(:'pid','{"log":[]}',2) as partner_save_fail;
select count(*) from projects;
-- المدير بيطبق: صح
select set_config('request.jwt.claim.sub', :'K', false);
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":150,"d":"2026-12-02"}],"advs":[{"id":"a1","pid":"p1","a":5000,"ok":true}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{}}],"log":[["t2","كريم","b"],["t","كريم","a"]]}', 2) as conf_wrong_amt_fail;
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":150,"d":"2026-12-02"}],"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"done":true,"xd":"2020-01-01"}],"log":[["t2","كريم","b"],["t","كريم","a"]]}', 2) as backdated_exec_fail;
select lebna_save(:'pid', ('{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[{"id":"e1","amt":150,"d":"2026-12-02"}],"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}],"dists":[{"id":"d1","amt":1000,"ap":{"p1":1},"rj":{},"done":true,"xd":"' || to_char(now() at time zone 'Africa/Cairo','YYYY-MM-DD') || '"}],"log":[["t2","كريم","b"],["t","كريم","a"]]}')::jsonb, 2) as v3_exec_ok;
select lebna_save(:'pid', '{"name":"P","partners":[{"id":"p1","n":"أحمد","pct":60},{"id":"p2","n":"كريم","m":1,"pct":40}],"exps":[],"advs":[{"id":"a1","pid":"p1","a":500,"ok":true}],"dists":[],"log":[["t2","كريم","b"],["t","كريم","a"]]}', 3) as delete_done_dist_fail;
-- منع قراءة الجداول مباشرة
select count(*) from audit_log;
select count(*) as audit_rows_via_rpc from lebna_audit(:'pid', 50);
reset role;
select source, entry->>1 who, entry->>2 txt from audit_log order by id;
