\set ON_ERROR_STOP 0
\set K '00000000-0000-0000-0000-00000000000a'
\set A '00000000-0000-0000-0000-00000000000b'
\set E '00000000-0000-0000-0000-00000000000c'
set role authenticated;
select set_config('request.jwt.claim.sub', :'K', false);
select lebna_bootstrap() as kareem_admin;
select lebna_create_project('{"name":"P","partners":[{"id":"p1","n":"أحمد"},{"id":"p2","n":"كريم","m":1}],"advs":[],"log":[["t","كريم","a"]]}') ->> 'id' as pid \gset
select lebna_save(:'pid', '{"name":"P2","partners":[{"id":"p1","n":"أحمد"},{"id":"p2","n":"كريم","m":1}],"log":[["t2","كريم","b"],["t","كريم","a"]]}', 1) as v2;
select lebna_save(:'pid', '{"name":"bad","log":[]}', 2) as log_tamper_should_fail;
select lebna_save(:'pid', '{"name":"x","log":[["t","كريم","a"]]}', 1) as conflict_should_fail;
select lebna_link(:'pid','AHMED@x.com','p1') as link;
select lebna_link(:'pid','evil@x.com','p2') as link_mgr_partner_should_fail;
select * from lebna_members(:'pid');
-- partner
select set_config('request.jwt.claim.sub', :'A', false);
select lebna_bootstrap() as ahmed_admin_false;
select jsonb_array_length(lebna_load()->'projects') as ahmed_sees;
select lebna_save(:'pid','{"log":[["t2","كريم","b"],["t","كريم","a"]]}',2) as partner_save_should_fail;
select lebna_act(:'pid','conf','a1') is not null as act_ok;
select lebna_act(:'pid','rj','d1','') as rj_no_note_should_fail;
select lebna_act(:'pid','hack','d1') as bad_kind_should_fail;
insert into projects(data) values ('{}');
update projects set data='{}';
delete from audit_log;
select * from lebna_members(:'pid');
select lebna_create_project('{}');
-- outsider
select set_config('request.jwt.claim.sub', :'E', false);
select jsonb_array_length(lebna_load()->'projects') as evil_sees_0;
select count(*) as evil_rows_0 from projects;
select lebna_act(:'pid','conf','a1') as evil_act_should_fail;
reset role;
select count(*) as audit_rows from audit_log; select entry from audit_log order by id;
select count(*) revisions from project_revisions;
delete from audit_log;
