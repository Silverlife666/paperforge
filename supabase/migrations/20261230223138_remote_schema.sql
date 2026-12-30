


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA "pg_catalog";






CREATE SCHEMA IF NOT EXISTS "mes2_test";


ALTER SCHEMA "mes2_test" OWNER TO "postgres";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "mes2_test"."bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") RETURNS integer
    LANGUAGE "sql" STABLE
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
 select coalesce(max(case when array_length(parts,1)=4 and parts[2]=p_day::text and parts[3]=p_machine and parts[4] ~ '^[0-9]{1,8}$' then parts[4]::integer else 0 end),0)+1
 from (select string_to_array(e.bobbin,'|') parts from mes2_test.bobina_entries e where e.order_id=p_order) q;
$_$;


ALTER FUNCTION "mes2_test"."bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."bump_production_revision"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 perform nextval('mes2_test.production_revision'::regclass);
 return null;
end $$;


ALTER FUNCTION "mes2_test"."bump_production_revision"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."capture_production_backup"() RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare t text; v jsonb; body jsonb:='{}'; result uuid;
begin
 foreach t in array array['bobina_orders','bobina_entries','bobina_corrections','bobina_stock','bobina_shifts','bobina_settings','packing_entries','packing_corrections','packing_settings','glue_entries','glue_corrections','glue_settings'] loop
 execute format('select coalesce(jsonb_agg(to_jsonb(x)),''[]''::jsonb) from mes2_test.%I x',t) into v;
 body:=body||jsonb_build_object(t,v);
 end loop;
 insert into mes2_test.production_backups(payload) values(body) returning id into result;
 delete from mes2_test.production_backups where created_at<now()-interval '14 days';
 return result;
end $$;


ALTER FUNCTION "mes2_test"."capture_production_backup"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."check_bobina_packing_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare a uuid; b uuid; k uuid; made bigint; consumed bigint;
begin
 if TG_OP<>'INSERT' then a:=OLD.order_id;end if;
 if TG_OP<>'DELETE' then b:=NEW.order_id;end if;
 for k in select distinct x from unnest(array[a,b]) x where x is not null loop
  select coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=k),0)
   +coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=k),0) into made;
  select coalesce((select sum((data->>'packed')::bigint+(data->>'shortage')::bigint) from mes2_test.packing_entries where order_id=k),0)
   +coalesce((select sum((data->>'delta')::bigint) from mes2_test.packing_corrections where order_id=k and data->>'field' in ('packed','shortage')),0) into consumed;
  if made<0 or consumed>made then raise exception 'Stan Bobiny jest mniejszy niż ilość rozliczona w Pakowaniu';end if;
 end loop;
 return null;
end $$;


ALTER FUNCTION "mes2_test"."check_bobina_packing_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."check_correction_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare current_balance bigint;
begin
 perform pg_advisory_xact_lock(hashtextextended(new.order_id::text, 73459));
 select coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=new.order_id),0) + coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=new.order_id),0) into current_balance;
 if current_balance+new.delta<0 then raise exception 'Korekta spowodowałaby ujemny stan zlecenia' using errcode='23514';end if;
 return new;
end $$;


ALTER FUNCTION "mes2_test"."check_correction_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."check_packing_glue_balance"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare oid uuid; packed bigint; used bigint;
begin
 for oid in select distinct x from unnest(array[
  case when TG_OP <> 'INSERT' then OLD.order_id end,
  case when TG_OP <> 'DELETE' then NEW.order_id end
 ]) x where x is not null loop
  select coalesce((select sum((p.data->>'packed')::bigint) from mes2_test.packing_entries p where p.order_id=oid),0)
   +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.packing_corrections c where c.order_id=oid and c.data->>'field'='packed'),0) into packed;
  select coalesce((select sum((e.data->>'produced')::bigint) from mes2_test.glue_entries e where e.order_id=oid and coalesce((e.data->>'wip')::boolean,true)),0)
   +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=oid and c.data->>'field'='produced'),0) into used;
  if used>packed then raise exception 'Pakowanie nie może być mniejsze niż wykonanie Klejenia';end if;
 end loop;
 return null;
end $$;


ALTER FUNCTION "mes2_test"."check_packing_glue_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."guard_deleted_bobina_order"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if exists(select 1 from mes2_test.bobina_orders where id=new.order_id and deleted_at is not null) then
  raise exception 'Zlecenie zostało usunięte z listy aktywnych';
 end if;
 return new;
end $$;


ALTER FUNCTION "mes2_test"."guard_deleted_bobina_order"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."guard_downstream_order"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if old.deleted_at is null and new.deleted_at is not null then
  perform pg_advisory_xact_lock(hashtextextended(old.id::text,73459));
  if exists(select 1 from mes2_test.packing_entries where order_id=old.id)
   or exists(select 1 from mes2_test.packing_corrections where order_id=old.id)
   or exists(select 1 from mes2_test.glue_entries where order_id=old.id)
   or exists(select 1 from mes2_test.glue_corrections where order_id=old.id) then
   raise exception 'Zlecenie ma historię Pakowania lub Klejenia i nie może zostać usunięte';
  end if;
 end if;
 return new;
end $$;


ALTER FUNCTION "mes2_test"."guard_downstream_order"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."has_permission"("p_permission_key" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select coalesce((
  select case
   when p_permission_key='system.permissions.manage' then m.role='admin'
   else coalesce(mp.allowed,rp.allowed,false)
  end
  from mes2_test.members m
  left join mes2_test.member_permissions mp on mp.user_id=m.user_id and mp.permission_key=p_permission_key
  left join mes2_test.role_permissions rp on rp.role=m.role and rp.permission_key=p_permission_key
  where m.user_id=auth.uid() and m.active
 ),false)
$$;


ALTER FUNCTION "mes2_test"."has_permission"("p_permission_key" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."has_role"("allowed" "text"[]) RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$ select exists(select 1 from mes2_test.members m where m.user_id=auth.uid() and m.active and m.role=any(allowed)) $$;


ALTER FUNCTION "mes2_test"."has_role"("allowed" "text"[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."is_active_portal_account"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select auth.uid() is not null and exists(
  select 1 from mes2_test.portal_accounts a
  where a.user_id=auth.uid() and a.active
 )
$$;


ALTER FUNCTION "mes2_test"."is_active_portal_account"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."is_portal_manager"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select mes2_test.has_permission('module.client-portal.access') and mes2_test.has_permission('client-portal.manage')
$$;


ALTER FUNCTION "mes2_test"."is_portal_manager"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."lock_stage_order"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare a uuid; b uuid; k uuid;
begin
 if TG_OP<>'INSERT' then a:=OLD.order_id;end if;
 if TG_OP<>'DELETE' then b:=NEW.order_id;end if;
 for k in select distinct x from unnest(array[a,b]) x where x is not null order by x loop
  perform pg_advisory_xact_lock(hashtextextended(k::text,73459));
 end loop;
 if TG_TABLE_NAME in ('packing_entries','packing_corrections','glue_entries','glue_corrections') and b is not null then
  if not exists(select 1 from mes2_test.bobina_orders where id=b and deleted_at is null) then
   raise exception 'Zlecenie jest niedostępne dla kolejnego etapu';
  end if;
 end if;
 if TG_OP='DELETE' then return OLD;end if;return NEW;
end $$;


ALTER FUNCTION "mes2_test"."lock_stage_order"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."notify_schedule_changes"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare a jsonb; old_a jsonb; who text; recipient uuid; previous jsonb:='[]'; next_items jsonb;
begin
 if tg_op='UPDATE' then previous:=coalesce(old.payload->'assignments','[]');end if;
 next_items:=coalesce(new.payload->'assignments','[]');
 for a in select value from jsonb_array_elements(next_items) loop
 select value into old_a from jsonb_array_elements(previous) where value->>'id'=a->>'id' limit 1;
 if old_a is not distinct from a then continue;end if;
 foreach who in array array(select distinct v from unnest(array[a->>'employee',old_a->>'employee']) v where v is not null) loop
 select min(u.id::text)::uuid into recipient from auth.users u join mes2_test.members m on m.user_id=u.id and m.active
 where lower(u.email::text)=lower(who) or lower(coalesce(u.raw_user_meta_data->>'full_name',''))=lower(who);
 if recipient is not null and (select count(*) from auth.users u join mes2_test.members m on m.user_id=u.id and m.active where lower(u.email::text)=lower(who) or lower(coalesce(u.raw_user_meta_data->>'full_name',''))=lower(who))=1 then
 insert into mes2_test.schedule_inbox(recipient,message) values(recipient,'Zmieniono przypisanie: '||coalesce(a->>'task','Zadanie')||' · '||coalesce(a->>'date',''));
 end if;
 end loop;
 end loop;
 for a in select value from jsonb_array_elements(previous) loop
 if exists(select 1 from jsonb_array_elements(next_items) x where x->>'id'=a->>'id') then continue;end if;
 who:=a->>'employee';
 select min(u.id::text)::uuid into recipient from auth.users u join mes2_test.members m on m.user_id=u.id and m.active where lower(u.email::text)=lower(who) or lower(coalesce(u.raw_user_meta_data->>'full_name',''))=lower(who) having count(*)=1;
 if recipient is not null then insert into mes2_test.schedule_inbox(recipient,message) values(recipient,'Usunięto przypisanie: '||coalesce(a->>'task','Zadanie')||' · '||coalesce(a->>'date',''));end if;
 end loop;
 return new;
end $$;


ALTER FUNCTION "mes2_test"."notify_schedule_changes"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."packing_entry_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare account_email text;
begin
 if tg_op='UPDATE' then
  new.employee_id:=old.employee_id;
  new.data:=(new.data-'legacyImport')||jsonb_build_object('employees',coalesce(old.data->'employees','[]'::jsonb),'people',coalesce(old.data->'people','1'::jsonb));
  return new;
 end if;
 if coalesce(new.data->>'legacyImport','false')='true' and mes2_test.has_permission('pakowanie.data.import_export') then
  new.data:=new.data-'legacyImport';return new;
 end if;
 if auth.uid() is null then raise exception 'Wymagane zalogowane konto' using errcode='42501';end if;
 select email::text into account_email from auth.users where id=auth.uid();
 if account_email is null then raise exception 'Brak adresu konta' using errcode='42501';end if;
 new.employee_id:=auth.uid();
 new.data:=(new.data-'legacyImport')||jsonb_build_object('employees',jsonb_build_array(account_email),'people',1);
 return new;
end $$;


ALTER FUNCTION "mes2_test"."packing_entry_identity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."portal_can_read_object"("p_name" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select auth.uid() is not null and (
  mes2_test.is_portal_manager()
  or exists(select 1 from mes2_test.portal_documents d where d.storage_path=p_name and d.published and (d.company_id is null or d.company_id=mes2_test.portal_company_for_user()))
  or (split_part(p_name,'/',1)='projects' and split_part(p_name,'/',2)=auth.uid()::text and mes2_test.portal_company_for_user() is not null)
  or (split_part(p_name,'/',1)='projects' and mes2_test.is_portal_manager())
 )
$$;


ALTER FUNCTION "mes2_test"."portal_can_read_object"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."portal_company_for_user"() RETURNS "uuid"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select a.company_id from mes2_test.portal_accounts a join mes2_test.client_companies c on c.id=a.company_id and c.active
 where a.user_id=auth.uid() and a.active
$$;


ALTER FUNCTION "mes2_test"."portal_company_for_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."refresh_bobina_history"("p_order" "uuid", "p_bobbin" "text", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare r record; total bigint:=0; next_remaining numeric;
begin
 if coalesce(p_bobbin,'')='' then return; end if;
 for r in select * from mes2_test.bobina_entries where order_id=p_order and bobbin=p_bobbin order by created_at,id for update loop
  total:=total+r.produced;
  if r.capacity>0 and r.roll_length>0 then
   next_remaining:=case when r.done then 0 else greatest(floor(r.capacity/r.roll_length)-total,0)*r.roll_length end;
   if r.remaining is distinct from next_remaining then
    update mes2_test.bobina_entries set remaining=next_remaining where id=r.id;
    insert into mes2_test.entry_audit(actor,entry_id,action,reason,before_data,after_data)
    values(auth.uid(),r.id,'update',left(p_reason,500),to_jsonb(r),(select to_jsonb(e) from mes2_test.bobina_entries e where e.id=r.id));
   end if;
  end if;
 end loop;
end $$;


ALTER FUNCTION "mes2_test"."refresh_bobina_history"("p_order" "uuid", "p_bobbin" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "mes2_test"."remember_account_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin insert into mes2_test.account_identities values(new.id) on conflict do nothing; return new; end $$;


ALTER FUNCTION "mes2_test"."remember_account_identity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_add_bobina_entry"("p_entry" "jsonb", "p_resume" "text" DEFAULT NULL::"text") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare oid uuid:=(p_entry->>'order_id')::uuid; d date:=(p_entry->>'day')::date; m text:=trim(p_entry->>'machine'); o mes2_test.bobina_orders%rowtype; prior mes2_test.bobina_entries%rowtype; idx integer; ident text; cap numeric; len numeric; produced integer:=(p_entry->>'produced')::integer; waste integer:=(p_entry->>'waste')::integer; finished boolean:=(p_entry->>'done')::boolean; used integer:=0; remaining numeric;
begin
 if not mes2_test.has_permission('bobina.entry.add') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if d is null or nullif(m,'') is null or length(m)>100 or produced is null or produced<0 or waste is null or waste<0 or finished is null then raise exception 'Nieprawidłowe dane wpisu';end if;
 perform pg_advisory_xact_lock(hashtextextended(oid::text,73459));
 select * into o from mes2_test.bobina_orders where id=oid and not closed and deleted_at is null;
 if not found then raise exception 'Zlecenie jest niedostępne';end if;
 if nullif(p_resume,'') is not null then
  select * into prior from mes2_test.bobina_entries where order_id=oid and bobbin=p_resume order by created_at desc,id desc limit 1;
  if not found or prior.done or prior.machine<>m then raise exception 'Bobina nie jest dostępna do wznowienia na tej maszynie';end if;
  ident:=prior.bobbin;cap:=prior.capacity;len:=prior.roll_length;
  select coalesce(sum(e.produced+e.waste),0)::integer into used from mes2_test.bobina_entries e where e.order_id=oid and e.bobbin=ident;
 else
  idx:=mes2_test.bobina_next_index(oid,d,m);
  ident:=o.name||'|'||d::text||'|'||m||'|'||idx::text;
  cap:=(p_entry->>'capacity')::numeric;len:=(p_entry->>'roll_length')::numeric;
 end if;
 if cap is null or len is null or cap<=0 or len<=0 or used+produced+waste>floor(cap/len) then raise exception 'Produkcja przekracza pojemność bobiny';end if;
 if finished then waste:=greatest(waste,floor(cap/len)::integer-used-produced);end if;
 finished:=finished or used+produced+waste>=floor(cap/len);
 remaining:=case when finished then 0 else greatest(0,cap-(used+produced+waste)*len) end;
 insert into mes2_test.bobina_entries(order_id,employee_id,day,machine,shift,produced,downtime_minutes,paper,capacity,roll_length,bobbin,remaining,done,waste,waste_reason,down_reason,notes)
 values(oid,auth.uid(),d,m,(p_entry->>'shift')::smallint,produced,(p_entry->>'downtime_minutes')::integer,
 coalesce(prior.paper,p_entry->>'paper',''),cap,len,ident,remaining,finished,waste,coalesce(p_entry->>'waste_reason',''),coalesce(p_entry->>'down_reason',''),coalesce(p_entry->>'notes',''));
 return ident;
end $$;


ALTER FUNCTION "public"."mes2_test_add_bobina_entry"("p_entry" "jsonb", "p_resume" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_audit_log"() RETURNS TABLE("id" "text", "created_at" timestamp with time zone, "actor" "uuid", "action" "text", "subject" "text", "reason" "text", "before_data" "jsonb", "after_data" "jsonb")
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
  if not mes2_test.has_role(array['admin']) then
    raise exception 'Brak uprawnień' using errcode='42501';
  end if;
  return query
    with events as (
      select 'member:'||a.id::text as id,a.created_at,a.actor,
        'Zmiana uprawnień'::text as action,a.target::text as subject,
        ('Rola '||coalesce(a.old_role,'—')||' → '||coalesce(a.new_role,'—')||'; konto '||
          case when a.old_active then 'aktywne' else 'zablokowane' end||' → '||
          case when a.new_active then 'aktywne' else 'zablokowane' end)::text as reason,
        jsonb_build_object('role',a.old_role,'active',a.old_active) as before_data,
        jsonb_build_object('role',a.new_role,'active',a.new_active) as after_data
      from mes2_test.access_audit a
      union all
      select 'entry:'||a.id::text,a.created_at,a.actor,
        ('Wpis: '||a.action)::text,a.entry_id::text,a.reason,a.before_data,a.after_data
      from mes2_test.entry_audit a
      union all
      select 'order:'||a.id::text,a.created_at,a.actor,
        'Zmiana zlecenia'::text,a.order_id::text,a.reason,a.before_data,a.after_data
      from mes2_test.order_audit a
    )
    select e.id,e.created_at,e.actor,e.action,e.subject,e.reason,e.before_data,e.after_data
    from events e order by e.created_at desc limit 500;
end $$;


ALTER FUNCTION "public"."mes2_test_admin_audit_log"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_bulk_role"("p_users" "uuid"[], "p_role" "text") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare target uuid; previous mes2_test.members%rowtype; changed integer:=0; active_admins integer;
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień administratora' using errcode='42501';end if;
 if p_role not in ('operator','owner','admin') or p_users is null or cardinality(p_users)<1 or cardinality(p_users)>200 or (select count(distinct x) from unnest(p_users) x)<>cardinality(p_users) then raise exception 'Wybierz od 1 do 200 różnych kont i poprawną rolę';end if;
 if auth.uid()=any(p_users) then raise exception 'Zmień własną rolę osobno, poza operacją grupową';end if;
 perform pg_advisory_xact_lock(617268420);
 if exists(select 1 from unnest(p_users) x left join mes2_test.members m on m.user_id=x where m.user_id is null) then raise exception 'Co najmniej jedno zaznaczone konto nie istnieje';end if;
 if p_role<>'admin' then
   select count(*) into active_admins from mes2_test.members m where m.role='admin' and m.active and not (m.user_id=any(p_users));
   if active_admins=0 and exists(select 1 from mes2_test.members m where m.user_id=any(p_users) and m.role='admin' and m.active) then raise exception 'Nie można odebrać roli ostatniemu aktywnemu administratorowi';end if;
 end if;
 for target in select distinct x from unnest(p_users) x order by x loop
   select * into previous from mes2_test.members where user_id=target for update;
   if previous.role<>p_role then
     update mes2_test.members set role=p_role where user_id=target;
     delete from mes2_test.member_permissions where user_id=target;
     insert into mes2_test.permission_audit(actor,target,action,old_allowed,new_allowed) values(auth.uid(),target,'role_reset',true,false);
     insert into mes2_test.access_audit(actor,target,old_role,new_role,old_active,new_active) values(auth.uid(),target,previous.role,p_role,previous.active,previous.active);
     changed:=changed+1;
   end if;
 end loop;
 return changed;
end $$;


ALTER FUNCTION "public"."mes2_test_admin_bulk_role"("p_users" "uuid"[], "p_role" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_can_delete_member"("p_user" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare m mes2_test.members%rowtype;
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501'; end if;
 if p_user is null or p_user=auth.uid() then return jsonb_build_object('allowed',false,'reason','Nie można usunąć własnego konta.'); end if;
 select * into m from mes2_test.members where user_id=p_user;
 if not found then return jsonb_build_object('allowed',false,'reason','Konto nie istnieje.'); end if;
 if m.role='admin' and m.active and (select count(*) from mes2_test.members where role='admin' and active)<=1 then return jsonb_build_object('allowed',false,'reason','Nie można usunąć ostatniego administratora.'); end if;
 return jsonb_build_object('allowed',true,'reason','');
end $$;


ALTER FUNCTION "public"."mes2_test_admin_can_delete_member"("p_user" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_members"() RETURNS TABLE("user_id" "uuid", "role" "text", "active" boolean)
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$ begin if not mes2_test.has_role(array['admin']) then raise exception 'Brak uprawnień' using errcode='42501';end if;return query select m.user_id,m.role,m.active from mes2_test.members m;end $$;


ALTER FUNCTION "public"."mes2_test_admin_members"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_permissions"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 return jsonb_build_object(
  'catalog',(select coalesce(jsonb_agg(jsonb_build_object('key',c.permission_key,'module',c.module_key,'section',c.section,'title',c.title,'description',c.description,'sort',c.sort_order) order by c.sort_order),'[]'::jsonb) from mes2_test.permission_catalog c),
  'roles',(select coalesce(jsonb_agg(jsonb_build_object('role',r.role,'permissions',coalesce((select jsonb_object_agg(rp.permission_key,rp.allowed) from mes2_test.role_permissions rp where rp.role=r.role),'{}'::jsonb)) order by r.role),'[]'::jsonb) from (select distinct role from mes2_test.role_permissions) r),
  'users',(select coalesce(jsonb_agg(jsonb_build_object('user_id',m.user_id,'email',u.email,'email_confirmed',u.email_confirmed_at is not null,'role',m.role,'active',m.active,'overrides',coalesce((select jsonb_object_agg(mp.permission_key,mp.allowed) from mes2_test.member_permissions mp where mp.user_id=m.user_id),'{}'::jsonb)) order by m.role,u.email),'[]'::jsonb) from mes2_test.members m join auth.users u on u.id=m.user_id)
 );
end $$;


ALTER FUNCTION "public"."mes2_test_admin_permissions"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_register_invited_member"("p_user" "uuid", "p_role" "text", "p_actor" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.role() is distinct from 'service_role' then raise exception 'Operacja dostępna wyłącznie dla funkcji serwerowej' using errcode='42501';end if;
 if p_user is null or p_actor is null or p_role not in ('operator','owner','admin') then raise exception 'Nieprawidłowe konto lub rola';end if;
 insert into mes2_test.members(user_id,role,active) values(p_user,p_role,true);
 insert into mes2_test.access_audit(actor,target,old_role,new_role,old_active,new_active) values(p_actor,p_user,null,p_role,null,true);
end $$;


ALTER FUNCTION "public"."mes2_test_admin_register_invited_member"("p_user" "uuid", "p_role" "text", "p_actor" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_reset_permissions"("p_user" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_user is null or not exists(select 1 from mes2_test.members where user_id=p_user) then raise exception 'Nieznany użytkownik';end if;
 insert into mes2_test.permission_audit(actor,target,action,old_allowed,new_allowed) values(auth.uid(),p_user,'reset',true,false);
 delete from mes2_test.member_permissions where user_id=p_user;
end $$;


ALTER FUNCTION "public"."mes2_test_admin_reset_permissions"("p_user" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_set_member"("p_user" "uuid", "p_role" "text", "p_active" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare previous mes2_test.members%rowtype;
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_role is null or p_role not in ('operator','owner','admin') or p_active is null then raise exception 'Nieprawidłowa rola';end if;
 perform pg_advisory_xact_lock(617268420);select * into previous from mes2_test.members where user_id=p_user for update;
 if not found then raise exception 'Nieznany członek';end if;
 if previous.role='admin' and previous.active and (p_role<>'admin' or not p_active) and (select count(*) from mes2_test.members where role='admin' and active)<=1 then raise exception 'Nie można usunąć ostatniego administratora';end if;
 update mes2_test.members set role=p_role,active=p_active where user_id=p_user;
 if previous.role<>p_role then
   insert into mes2_test.permission_audit(actor,target,action,old_allowed,new_allowed) values(auth.uid(),p_user,'role_reset',true,false);
   delete from mes2_test.member_permissions where user_id=p_user;
 end if;
 insert into mes2_test.access_audit(actor,target,old_role,new_role,old_active,new_active) values(auth.uid(),p_user,previous.role,p_role,previous.active,p_active);
end $$;


ALTER FUNCTION "public"."mes2_test_admin_set_member"("p_user" "uuid", "p_role" "text", "p_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_set_permission"("p_user" "uuid", "p_permission_key" "text", "p_allowed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_allowed boolean; permission_exists boolean;
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_user is null or p_permission_key is null or p_allowed is null or p_permission_key='system.permissions.manage' then raise exception 'Nieprawidłowe uprawnienie';end if;
 select exists(select 1 from mes2_test.permission_catalog where permission_key=p_permission_key) into permission_exists;
 if not permission_exists or not exists(select 1 from mes2_test.members where user_id=p_user) then raise exception 'Nieznany użytkownik lub zakres uprawnienia';end if;
 select allowed into old_allowed from mes2_test.member_permissions where user_id=p_user and permission_key=p_permission_key;
 insert into mes2_test.member_permissions(user_id,permission_key,allowed,updated_by,updated_at) values(p_user,p_permission_key,p_allowed,auth.uid(),now())
 on conflict(user_id,permission_key) do update set allowed=excluded.allowed,updated_by=excluded.updated_by,updated_at=excluded.updated_at;
 insert into mes2_test.permission_audit(actor,target,permission_key,action,old_allowed,new_allowed) values(auth.uid(),p_user,p_permission_key,'set',old_allowed,p_allowed);
end $$;


ALTER FUNCTION "public"."mes2_test_admin_set_permission"("p_user" "uuid", "p_permission_key" "text", "p_allowed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_admin_set_role_permission"("p_role" "text", "p_permission_key" "text", "p_allowed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_value boolean;
begin
 if not mes2_test.has_permission('system.permissions.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_role not in ('operator','owner') or p_permission_key is null or p_allowed is null or p_permission_key='system.permissions.manage' then raise exception 'Nieprawidłowe ustawienie roli';end if;
 if not exists(select 1 from mes2_test.permission_catalog where permission_key=p_permission_key) then raise exception 'Nieznane uprawnienie';end if;
 select allowed into old_value from mes2_test.role_permissions where role=p_role and permission_key=p_permission_key;
 insert into mes2_test.role_permissions(role,permission_key,allowed) values(p_role,p_permission_key,p_allowed)
 on conflict(role,permission_key) do update set allowed=excluded.allowed;
 insert into mes2_test.role_permission_audit(actor,role,permission_key,old_allowed,new_allowed) values(auth.uid(),p_role,p_permission_key,old_value,p_allowed);
end $$;


ALTER FUNCTION "public"."mes2_test_admin_set_role_permission"("p_role" "text", "p_permission_key" "text", "p_allowed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_atm_apply"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
declare c jsonb;d jsonb;op text;k text;ident text;needed text;exists_row boolean;email text;
begin
 if not mes2_test.has_permission('module.atm.access') then raise exception 'Brak dostępu do ATM' using errcode='42501';end if;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>5000 then raise exception 'Nieprawidłowa lista zmian';end if;
 perform pg_advisory_xact_lock(73462003);
 select u.email::text into email from auth.users u where u.id=auth.uid();
 for c in select value from jsonb_array_elements(p_changes) loop
  op:=c->>'op';d:=c->'data';k:=c->>'kind';ident:=d->>'id';
  if op='config' then
   if not mes2_test.has_permission('atm.config.manage') then raise exception 'Brak uprawnienia konfiguracji' using errcode='42501';end if;
   if jsonb_typeof(d) is distinct from 'object' then raise exception 'Nieprawidłowa konfiguracja';end if;
   update mes2_test.atm_settings set config=d where id=1;
  else
   if k is null or k not in ('entry','co') or op is null or op not in ('insert','update','delete','import') or ident is null or length(ident)>160 then raise exception 'Nieprawidłowa operacja';end if;
   needed:=case when op='import' then 'atm.data.manage' else 'atm.'||case when k='co' then 'changeover' else 'entry' end||'.'||case op when 'insert' then 'add' when 'update' then 'edit' else 'delete' end end;
   if not mes2_test.has_permission(needed) then raise exception 'Brak uprawnienia %',needed using errcode='42501';end if;
   select exists(select 1 from mes2_test.atm_records where kind=k and id=ident) into exists_row;
   if op='import' and exists_row then continue;end if;
   if op='insert' and exists_row then raise exception 'Wpis już istnieje';end if;
   if op in ('update','delete') and not exists_row then raise exception 'Wpis nie istnieje';end if;
   if op='delete' then delete from mes2_test.atm_records where kind=k and id=ident;
   else
    if jsonb_typeof(d) is distinct from 'object' or coalesce(d->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce((d->>'duration_minutes')::numeric,-1)<0 then raise exception 'Nieprawidłowe dane wpisu';end if;
    perform (d->>'date')::date;
    if op='insert' then d:=jsonb_set(d,'{employee}',to_jsonb(coalesce(email,auth.uid()::text)));end if;
    if op='update' then update mes2_test.atm_records set data=d,updated_at=now() where kind=k and id=ident;
    else insert into mes2_test.atm_records(kind,id,actor,data) values(k,ident,auth.uid(),d);end if;
   end if;
  end if;
  insert into mes2_test.atm_audit(actor,action,info) values(auth.uid(),op||coalesce(' · '||k,''),coalesce(d->>'paper_name',d->>'machine',''));
 end loop;
end $_$;


ALTER FUNCTION "public"."mes2_test_atm_apply"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_atm_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.atm.access') then raise exception 'Brak dostępu do ATM' using errcode='42501';end if;
 return jsonb_build_object(
 'entries',coalesce((select jsonb_agg(data||jsonb_build_object('id',id) order by updated_at,id) from mes2_test.atm_records where kind='entry'),'[]'::jsonb),
 'changeovers',coalesce((select jsonb_agg(data||jsonb_build_object('id',id) order by updated_at,id) from mes2_test.atm_records where kind='co'),'[]'::jsonb),
 'config',coalesce((select config from mes2_test.atm_settings where id=1),'{}'::jsonb),
 'log',coalesce((select jsonb_agg(jsonb_build_object('at',extract(epoch from a.created_at)*1000,'role',coalesce(u.email::text,''),'action',a.action,'info',a.info) order by a.created_at desc)
 from (select * from mes2_test.atm_audit order by created_at desc limit 1000) a left join auth.users u on u.id=a.actor where mes2_test.has_permission('atm.log.view')),'[]'::jsonb));
end $$;


ALTER FUNCTION "public"."mes2_test_atm_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_backup_action"("p_action" "text", "p_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
declare b jsonb;t text; rows jsonb; cols integer; result jsonb:='{}'; n integer;
begin
 if not mes2_test.has_role(array['admin']) then raise exception 'Wymagany administrator' using errcode='42501';end if;
 if p_action='create' then return jsonb_build_object('id',mes2_test.capture_production_backup());end if;
 select payload into b from mes2_test.production_backups where id=p_id;
 if b is null then raise exception 'Nie znaleziono kopii';end if;
 if p_action='download' then return b;end if;
 if p_action is distinct from 'restore_missing' then raise exception 'Nieznana operacja';end if;
 perform pg_advisory_xact_lock(734052049);
 perform mes2_test.capture_production_backup();
 foreach t in array array['bobina_orders','bobina_entries','bobina_corrections','bobina_stock','bobina_shifts','bobina_settings','packing_entries','packing_corrections','packing_settings','glue_entries','glue_corrections','glue_settings'] loop
 rows:=b->t;
 if jsonb_typeof(rows) is distinct from 'array' then raise exception 'Niepełna kopia: %',t;end if;
 if t='packing_entries' then
 select coalesce(jsonb_agg(x||jsonb_build_object('data',coalesce(x->'data','{}')||'{"legacyImport":true}'::jsonb)),'[]') into rows from jsonb_array_elements(rows) x;
 end if;
 execute format('insert into mes2_test.%1$I select r.* from jsonb_populate_recordset(null::mes2_test.%1$I,$1) r where not exists(select 1 from mes2_test.%1$I old where old.id=r.id)',t) using rows;
 get diagnostics n=row_count;
 result:=result||jsonb_build_object(t,n);
 end loop;
 return result;
end $_$;


ALTER FUNCTION "public"."mes2_test_backup_action"("p_action" "text", "p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_backup_list"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_role(array['admin']) then raise exception 'Wymagany administrator' using errcode='42501';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'created_at',created_at) order by created_at desc) from mes2_test.production_backups),'[]');
end $$;


ALTER FUNCTION "public"."mes2_test_backup_list"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_bobina_employee_names"() RETURNS TABLE("user_id" "uuid", "name" "text")
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select distinct e.employee_id,coalesce(nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.raw_user_meta_data->>'name'),''),nullif(u.email::text,''),'Konto usunięte')
 from mes2_test.bobina_entries e left join auth.users u on u.id=e.employee_id
 where mes2_test.has_permission('module.bobina.access') and
 (mes2_test.has_permission('bobina.entry.read_all') or (e.employee_id=auth.uid() and mes2_test.has_permission('bobina.entry.read_own')));
$$;


ALTER FUNCTION "public"."mes2_test_bobina_employee_names"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_bobina_import_members"() RETURNS TABLE("user_id" "uuid", "email" "text")
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('bobina.data') then raise exception 'Brak uprawnienia do importu Bobiny' using errcode='42501';end if;
 return query select m.user_id,u.email::text from mes2_test.members m join auth.users u on u.id=m.user_id where m.active order by lower(u.email);
end $$;


ALTER FUNCTION "public"."mes2_test_bobina_import_members"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") RETURNS integer
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('bobina.entry.add') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_day is null or nullif(trim(p_machine),'') is null or not exists(select 1 from mes2_test.bobina_orders where id=p_order and not closed and deleted_at is null) then return null;end if;
 return mes2_test.bobina_next_index(p_order,p_day,trim(p_machine));
end $$;


ALTER FUNCTION "public"."mes2_test_bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_bobina_settings"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare settings mes2_test.bobina_settings%rowtype;
begin
 if not mes2_test.has_permission('module.bobina.access') then raise exception 'Brak dostępu do Bobiny' using errcode='42501';end if;
 select * into settings from mes2_test.bobina_settings where id=1;
 return jsonb_build_object(
 'config',case when mes2_test.has_permission('bobina.config') then coalesce(settings.config,'{}'::jsonb)
 else (select coalesce(jsonb_object_agg(k,settings.config->k),'{}'::jsonb) from unnest(array['papers','defaultPaper','machines','defaultMachine','capacities','defaultCapacity','lengths','defaultLength','reasons','downReasons','shift']) k where settings.config ? k) end,
 'plan',case when mes2_test.has_permission('bobina.plan.view') then coalesce(settings.plan,'{}'::jsonb) else '{}'::jsonb end,
 'employeeNames',coalesce((select jsonb_object_agg(t.employee_id::text,t.name) from (
 select distinct e.employee_id,coalesce(nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.raw_user_meta_data->>'name'),''),nullif(u.email::text,''),'Konto usunięte') name
 from mes2_test.bobina_entries e left join auth.users u on u.id=e.employee_id
 where mes2_test.has_permission('bobina.entry.read_all') or (e.employee_id=auth.uid() and mes2_test.has_permission('bobina.entry.read_own'))
 ) t),'{}'::jsonb),'updated_at',settings.updated_at);
end $$;


ALTER FUNCTION "public"."mes2_test_bobina_settings"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_card_apply"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
declare c jsonb;d jsonb;op text;ident text;old mes2_test.card_entries%rowtype;email text;
begin
 if not mes2_test.has_permission('module.karta.access') then raise exception 'Brak dostępu' using errcode='42501';end if;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>5000 then raise exception 'Nieprawidłowa lista zmian';end if;
 perform pg_advisory_xact_lock(73462002);
 select u.email::text into email from auth.users u where u.id=auth.uid();
 for c in select value from jsonb_array_elements(p_changes) loop
  op:=c->>'op';d:=c->'data';ident:=d->>'id';
  if op='config' then
   if not mes2_test.has_permission('karta.config.manage') then raise exception 'Brak uprawnienia konfiguracji' using errcode='42501';end if;
   if jsonb_typeof(d) is distinct from 'object' then raise exception 'Nieprawidłowa konfiguracja';end if;
   update mes2_test.card_settings set config=d-'permissions' where id=1;
  elsif op in ('insert','update','delete','import') then
   if ident is null or length(ident)>160 then raise exception 'Nieprawidłowy identyfikator';end if;
   select * into old from mes2_test.card_entries where id=ident;
   if op='import' then
    if not mes2_test.has_permission('karta.config.manage') then raise exception 'Brak uprawnienia importu' using errcode='42501';end if;
    if found then continue;end if;
   elsif op='insert' then
    if not mes2_test.has_permission('karta.entry.add') then raise exception 'Brak uprawnienia dodawania' using errcode='42501';end if;
    if found then raise exception 'Pozycja już istnieje';end if;
    d:=jsonb_set(d,'{userName}',to_jsonb(coalesce(email,auth.uid()::text)));
   else
    if not found then raise exception 'Pozycja nie istnieje';end if;
    if not mes2_test.has_permission('karta.entry.edit') and not (old.owner_id=auth.uid() and mes2_test.has_permission('karta.entry.add')) then raise exception 'Brak uprawnienia edycji' using errcode='42501';end if;
   end if;
   if op='delete' then delete from mes2_test.card_entries where id=ident;d:=old.data;
   else
    if jsonb_typeof(d) is distinct from 'object' or coalesce(d->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce((d->>'minutes')::numeric,-1)<0 or jsonb_typeof(d->'lines') is distinct from 'array' or jsonb_typeof(d->'team') is distinct from 'array' then raise exception 'Nieprawidłowa pozycja';end if;
    perform (d->>'date')::date;
    if op='update' then
     if not mes2_test.has_permission('karta.entry.edit') then d:=jsonb_set(d,'{userName}',coalesce(old.data->'userName',to_jsonb(coalesce(email,''))));end if;
     update mes2_test.card_entries set data=d,updated_at=now() where id=ident;
    else insert into mes2_test.card_entries(id,owner_id,data) values(ident,auth.uid(),d);end if;
   end if;
  else raise exception 'Nieznana operacja';end if;
  insert into mes2_test.card_audit(actor,action,entry) values(auth.uid(),op,d);
 end loop;
end $_$;


ALTER FUNCTION "public"."mes2_test_card_apply"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_card_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.karta.access') then raise exception 'Brak dostępu do Karty pracy' using errcode='42501';end if;
 return jsonb_build_object(
 'entries',coalesce((select jsonb_agg(e.data||jsonb_build_object('id',e.id) order by e.updated_at,e.id) from mes2_test.card_entries e
 where e.owner_id=auth.uid() or mes2_test.has_permission('karta.entry.edit') or mes2_test.has_permission('karta.summary.view')),'[]'::jsonb),
 'config',coalesce((select config from mes2_test.card_settings where id=1),'{}'::jsonb),
 'log',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'ts',extract(epoch from a.created_at)*1000,'user',coalesce(u.email::text,'Konto usunięte'),'action',a.action,'entry',a.entry) order by a.created_at desc) from
 (select * from mes2_test.card_audit order by created_at desc limit 1500) a left join auth.users u on u.id=a.actor
 where mes2_test.has_permission('karta.log.view')),'[]'::jsonb));
end $$;


ALTER FUNCTION "public"."mes2_test_card_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_add_document"("p_company" "uuid", "p_title" "text", "p_category" "text", "p_storage_path" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_id uuid;
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() or length(trim(coalesce(p_title,''))) not between 1 and 200
 or split_part(coalesce(p_storage_path,''),'/',1)<>'documents' then raise exception 'Brak dostępu lub nieprawidłowy dokument' using errcode='42501'; end if;
 if p_company is not null and not exists(select 1 from mes2_test.client_companies where id=p_company and active) then raise exception 'Nieznana lub nieaktywna firma' using errcode='22023'; end if;
 insert into mes2_test.portal_documents(company_id,title,category,storage_path,created_by)
 values(p_company,trim(p_title),left(trim(coalesce(p_category,'Dokument')),80),p_storage_path,auth.uid()) returning id into v_id;
 return v_id;
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_add_document"("p_company" "uuid", "p_title" "text", "p_category" "text", "p_storage_path" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_admin_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test', 'auth'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 return jsonb_build_object(
  'companies',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active) order by lower(name)),'[]'::jsonb) from mes2_test.client_companies),
  'accounts',(select coalesce(jsonb_agg(jsonb_build_object('user_id',a.user_id,'company_id',a.company_id,'company',c.name,'email',u.email,'contact_name',a.contact_name,'active',a.active) order by lower(u.email)),'[]'::jsonb) from mes2_test.portal_accounts a join mes2_test.client_companies c on c.id=a.company_id join auth.users u on u.id=a.user_id),
  'documents',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'company_id',company_id,'title',title,'category',category,'published',published,'created_at',created_at) order by created_at desc),'[]'::jsonb) from mes2_test.portal_documents),
  'projects',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'company',c.name,'email',u.email,'title',p.title,'notes',p.notes,'status',p.status,'admin_note',p.admin_note,'storage_path',p.storage_path,'created_at',p.created_at) order by p.created_at desc),'[]'::jsonb) from mes2_test.portal_projects p join mes2_test.client_companies c on c.id=p.company_id join auth.users u on u.id=p.user_id)
 );
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_admin_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_delete_document"("p_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_path text;
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then
  raise exception 'Brak dostępu' using errcode='42501';
 end if;
 delete from mes2_test.portal_documents where id=p_id and not published
  returning storage_path into v_path;
 if v_path is null then
  raise exception 'Dokument nie istnieje lub jest opublikowany' using errcode='22023';
 end if;
 return v_path;
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_delete_document"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_documents"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_company uuid;
begin
 v_company:=mes2_test.portal_company_for_user();
 if auth.uid() is null or v_company is null then raise exception 'Konto nie ma aktywnego dostępu do portalu' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'title',d.title,'category',d.category,'created_at',d.created_at,'storage_path',d.storage_path) order by d.created_at desc)
  from mes2_test.portal_documents d where d.published and (d.company_id is null or d.company_id=v_company)),'[]'::jsonb);
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_documents"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_projects"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_company uuid;
begin
 v_company:=mes2_test.portal_company_for_user();
 if auth.uid() is null or v_company is null then raise exception 'Konto nie ma aktywnego dostępu do portalu' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'notes',p.notes,'status',p.status,'admin_note',p.admin_note,'created_at',p.created_at) order by p.created_at desc)
  from mes2_test.portal_projects p where p.company_id=v_company and p.user_id=auth.uid()),'[]'::jsonb);
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_projects"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_register_client"("p_user" "uuid", "p_company" "text", "p_contact" "text" DEFAULT ''::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_company uuid;
begin
 if auth.role() is distinct from 'service_role' then raise exception 'Operacja wyłącznie serwerowa' using errcode='42501'; end if;
 if p_user is null or length(trim(coalesce(p_company,''))) not between 2 and 180 then raise exception 'Nieprawidłowe dane klienta' using errcode='22023'; end if;
 insert into mes2_test.client_companies(name) values(trim(p_company)) on conflict(name) do update set active=true returning id into v_company;
 insert into mes2_test.portal_accounts(user_id,company_id,contact_name,created_by) values(p_user,v_company,trim(coalesce(p_contact,'')),null)
 on conflict(user_id) do update set company_id=excluded.company_id,contact_name=excluded.contact_name,active=true;
 return jsonb_build_object('company_id',v_company,'user_id',p_user);
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_register_client"("p_user" "uuid", "p_company" "text", "p_contact" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_set_document"("p_id" "uuid", "p_published" boolean) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 update mes2_test.portal_documents set published=coalesce(p_published,false),updated_at=now() where id=p_id;
 return found;
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_set_document"("p_id" "uuid", "p_published" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_set_project_status"("p_id" "uuid", "p_status" "text", "p_note" "text" DEFAULT ''::"text") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() or p_status not in ('Nowy','W trakcie','Wymaga uwag','Zatwierdzony') then raise exception 'Brak dostępu lub nieprawidłowy status' using errcode='42501'; end if;
 update mes2_test.portal_projects set status=p_status,admin_note=left(coalesce(p_note,''),4000),updated_at=now() where id=p_id;
 return found;
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_set_project_status"("p_id" "uuid", "p_status" "text", "p_note" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_client_portal_submit_project"("p_title" "text", "p_notes" "text", "p_storage_path" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_company uuid; v_id uuid;
begin
 v_company:=mes2_test.portal_company_for_user();
 if auth.uid() is null or v_company is null or length(trim(coalesce(p_title,''))) not between 1 and 200
 or split_part(coalesce(p_storage_path,''),'/',1)<>'projects' or split_part(p_storage_path,'/',2)<>auth.uid()::text then
  raise exception 'Nieprawidłowe zgłoszenie projektu' using errcode='42501';
 end if;
 insert into mes2_test.portal_projects(company_id,user_id,title,notes,storage_path) values(v_company,auth.uid(),trim(p_title),left(coalesce(p_notes,''),4000),p_storage_path) returning id into v_id;
 return v_id;
end $$;


ALTER FUNCTION "public"."mes2_test_client_portal_submit_project"("p_title" "text", "p_notes" "text", "p_storage_path" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_correction_action"("p_action" "text", "p_order" "uuid", "p_to" "uuid", "p_quantity" bigint, "p_reason" "text", "p_note" "text", "p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare balance bigint; dest bigint; tid uuid; c mes2_test.bobina_corrections%rowtype; removed jsonb; k uuid;
begin
 if not mes2_test.has_permission('bobina.correct') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_reason is null or length(trim(p_reason)) not between 1 and 200 or length(coalesce(p_note,''))>500 then raise exception 'Sprawdź powód i uwagę';end if;
 if p_action='undo' then
  select * into c from mes2_test.bobina_corrections where id=p_id;
  if not found then raise exception 'Nie znaleziono korekty';end if;
  for k in select distinct order_id from mes2_test.bobina_corrections where id=p_id or (c.transfer_id is not null and transfer_id=c.transfer_id) order by order_id loop
   perform pg_advisory_xact_lock(hashtextextended(k::text,73459));
  end loop;
  if exists(select 1 from mes2_test.bobina_corrections x where (x.id=p_id or (c.transfer_id is not null and x.transfer_id=c.transfer_id)) and coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=x.order_id),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=x.order_id),0)-(select sum(y.delta) from mes2_test.bobina_corrections y where y.order_id=x.order_id and (y.id=p_id or (c.transfer_id is not null and y.transfer_id=c.transfer_id)))<0) then raise exception 'Cofnięcie spowodowałoby ujemny stan';end if;
  select jsonb_agg(to_jsonb(x)) into removed from mes2_test.bobina_corrections x where x.id=p_id or (c.transfer_id is not null and x.transfer_id=c.transfer_id);
  insert into mes2_test.correction_audit(actor,reason,details) values(auth.uid(),trim(p_reason),removed);
  delete from mes2_test.bobina_corrections where id=p_id or (c.transfer_id is not null and transfer_id=c.transfer_id);
  return;
 end if;
 if p_action not in ('count','transfer') or p_order is null or p_quantity is null or p_quantity<0 or p_quantity>2147483647 then raise exception 'Nieprawidłowe dane';end if;
 if p_action='transfer' and (p_to is null or p_to=p_order or p_quantity=0) then raise exception 'Wybierz dwa różne zlecenia i dodatnią ilość';end if;
 for k in select distinct v from unnest(array[p_order,case when p_action='transfer' then p_to else p_order end]) v order by v loop
  perform pg_advisory_xact_lock(hashtextextended(k::text,73459));
  if not exists(select 1 from mes2_test.bobina_orders where id=k and deleted_at is null) then raise exception 'Nie znaleziono aktywnego zlecenia';end if;
 end loop;
 select coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=p_order),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=p_order),0) into balance;
 if p_action='count' then
  if p_quantity=balance or abs(p_quantity-balance)>2147483647 then raise exception 'Stan jest niezmieniony lub poza zakresem';end if;
  insert into mes2_test.bobina_corrections(order_id,delta,reason,note,system_count,actual_count) values(p_order,(p_quantity-balance)::integer,trim(p_reason),p_note,balance,p_quantity);
 else
  if p_quantity>balance then raise exception 'Ilość przekracza stan źródłowy';end if;
  select coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=p_to),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=p_to),0) into dest;
  tid:=gen_random_uuid();
  insert into mes2_test.bobina_corrections(order_id,delta,reason,note,transfer_id,system_count,actual_count) values
   (p_order,-p_quantity::integer,'Transfer',p_note,tid,balance,balance-p_quantity),
   (p_to,p_quantity::integer,'Transfer',p_note,tid,dest,dest+p_quantity);
 end if;
end $$;


ALTER FUNCTION "public"."mes2_test_correction_action"("p_action" "text", "p_order" "uuid", "p_to" "uuid", "p_quantity" bigint, "p_reason" "text", "p_note" "text", "p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_create_order"("p_name" "text", "p_target" integer, "p_paper" "text", "p_capacity" numeric, "p_roll_length" numeric, "p_due" "date") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('bobina.order.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_name is null or length(trim(p_name)) not between 1 and 100 or p_target is null or p_target<1 or p_capacity is null or p_capacity<0 or p_roll_length is null or p_roll_length<0 then raise exception 'Sprawdź nazwę, cel i dane bobiny';end if;
 perform pg_advisory_xact_lock(617268421);
 if exists(select 1 from mes2_test.bobina_orders where deleted_at is null and lower(trim(name))=lower(trim(p_name))) then raise exception 'Zlecenie o tej nazwie już istnieje';end if;
 insert into mes2_test.bobina_orders(name,target,paper,capacity,roll_length,due,created_by) values(trim(p_name),p_target,coalesce(trim(p_paper),''),p_capacity,p_roll_length,p_due,auth.uid());
end $$;


ALTER FUNCTION "public"."mes2_test_create_order"("p_name" "text", "p_target" integer, "p_paper" "text", "p_capacity" numeric, "p_roll_length" numeric, "p_due" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_delete_entry"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_row mes2_test.bobina_entries%rowtype; remaining_total bigint;
begin
 if not mes2_test.has_permission('bobina.entry.delete') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_reason is null or length(trim(p_reason)) not between 1 and 500 then raise exception 'Podaj powód usunięcia wpisu';end if;
 select * into old_row from mes2_test.bobina_entries where id=p_id;
 if not found then raise exception 'Nie znaleziono wpisu';end if;
 perform pg_advisory_xact_lock(hashtextextended(old_row.order_id::text,73459));
 select * into old_row from mes2_test.bobina_entries where id=p_id for update;
 if not found then raise exception 'Nie znaleziono wpisu';end if;
 select coalesce(sum(produced),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=old_row.order_id),0)
 into remaining_total from mes2_test.bobina_entries where order_id=old_row.order_id and id<>p_id;
 if remaining_total<0 then raise exception 'Usunięcie spowodowałoby ujemny stan zlecenia';end if;
 insert into mes2_test.entry_audit(actor,entry_id,action,reason,before_data,after_data) values(auth.uid(),p_id,'delete',trim(p_reason),to_jsonb(old_row),null);
 delete from mes2_test.bobina_entries where id=p_id;
 perform mes2_test.refresh_bobina_history(old_row.order_id,old_row.bobbin,trim(p_reason));
end $$;


ALTER FUNCTION "public"."mes2_test_delete_entry"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_delete_entry_balanced"("p_id" "uuid", "p_reason" "text", "p_balance" boolean DEFAULT false) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare r mes2_test.bobina_entries%rowtype; remaining_total bigint;
begin
 if not mes2_test.has_permission('bobina.entry.delete') then raise exception 'Brak uprawnień' using errcode='42501'; end if;
 if p_reason is null or length(trim(p_reason)) not between 1 and 500 then raise exception 'Podaj powód usunięcia'; end if;
 select * into r from mes2_test.bobina_entries where id=p_id;
 if not found then raise exception 'Nie znaleziono wpisu'; end if;
 perform pg_advisory_xact_lock(hashtextextended(r.order_id::text,73459));
 select * into r from mes2_test.bobina_entries where id=p_id for update;
 if not found then raise exception 'Nie znaleziono wpisu'; end if;
 select coalesce(sum(produced),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=r.order_id),0)
 into remaining_total from mes2_test.bobina_entries where order_id=r.order_id and id<>p_id;
 if remaining_total<0 then
  if p_balance is distinct from true then raise exception 'Istniejące korekty spowodowałyby ujemny stan. Zaznacz rozliczenie korekt lub zmień korekty zlecenia.'; end if;
  if not mes2_test.has_permission('bobina.correct') then raise exception 'Rozliczenie wymaga uprawnienia do korekt' using errcode='42501'; end if;
  if -remaining_total>2147483647 then raise exception 'Przekroczony limit korekty'; end if;
  insert into mes2_test.bobina_corrections(order_id,delta,reason,created_by)
  values(r.order_id,(-remaining_total)::integer,left('Rozliczenie przy usunięciu wpisu '||p_id::text||': '||trim(p_reason),500),auth.uid());
 end if;
 perform public.mes2_test_delete_entry(p_id,p_reason);
end $$;


ALTER FUNCTION "public"."mes2_test_delete_entry_balanced"("p_id" "uuid", "p_reason" "text", "p_balance" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_delete_order"("p_id" "uuid", "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare previous mes2_test.bobina_orders%rowtype;
begin
 if not mes2_test.has_permission('bobina.order.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_reason is null or length(trim(p_reason)) not between 1 and 500 then raise exception 'Podaj powód usunięcia';end if;
 select * into previous from mes2_test.bobina_orders where id=p_id for update;
 if not found or previous.deleted_at is not null then raise exception 'Nie znaleziono aktywnego zlecenia';end if;
 update mes2_test.bobina_orders set deleted_at=now(),closed=true where id=p_id;
 insert into mes2_test.order_audit(actor,order_id,reason,before_data,after_data)
 values(auth.uid(),p_id,trim(p_reason),to_jsonb(previous),(select to_jsonb(o) from mes2_test.bobina_orders o where o.id=p_id));
end $$;


ALTER FUNCTION "public"."mes2_test_delete_order"("p_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_document_save"("p_module" "text", "p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_shared jsonb; sv timestamptz; dv timestamptz; uid uuid:=auth.uid();
begin
 if p_module is null or p_module not in ('zamowienia','tds') or uid is null or not mes2_test.has_permission('module.'||p_module||'.access') then raise exception 'Brak dostępu do dokumentów' using errcode='42501';end if;
 perform pg_advisory_xact_lock(734052021);
 select payload,updated_at into old_shared,sv from mes2_test.document_module_shared where module=p_module;
 select updated_at into dv from mes2_test.document_module_drafts where module=p_module and user_id=uid;
 old_shared:=coalesce(old_shared,'{"docs":[],"dict":{}}'::jsonb);
 if p_draft is not null then
  if not mes2_test.has_permission(p_module||'.document.edit') then raise exception 'Brak prawa edycji szkicu' using errcode='42501';end if;
  if jsonb_typeof(p_draft) is distinct from 'object' then raise exception 'Nieprawidłowy szkic' using errcode='22023';end if;
  if dv is distinct from p_draft_version then raise exception 'Szkic zmienił się w innej karcie. Pobierz kopię i odśwież dane.' using errcode='40001';end if;
  insert into mes2_test.document_module_drafts values(p_module,uid,p_draft,clock_timestamp()) on conflict(module,user_id) do update set payload=excluded.payload,updated_at=excluded.updated_at;
 end if;
 if p_shared is not null then
  if jsonb_typeof(p_shared->'docs') is distinct from 'array' or jsonb_typeof(p_shared->'dict') is distinct from 'object' then raise exception 'Nieprawidłowe archiwum' using errcode='22023';end if;
  if sv is distinct from p_shared_version then raise exception 'Archiwum zmieniło się w innej karcie. Pobierz kopię i odśwież dane.' using errcode='40001';end if;
  if p_shared->'docs' is distinct from old_shared->'docs' and not mes2_test.has_permission(p_module||'.archive.manage') then raise exception 'Brak prawa zarządzania archiwum' using errcode='42501';end if;
  if p_shared->'dict' is distinct from old_shared->'dict' and not mes2_test.has_permission(p_module||'.dictionary.manage') then raise exception 'Brak prawa zarządzania słownikiem' using errcode='42501';end if;
  insert into mes2_test.document_module_shared values(p_module,p_shared,clock_timestamp()) on conflict(module) do update set payload=excluded.payload,updated_at=excluded.updated_at;
 end if;
 return public.mes2_test_document_snapshot(p_module);
end $$;


ALTER FUNCTION "public"."mes2_test_document_save"("p_module" "text", "p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_document_snapshot"("p_module" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if p_module is null or p_module not in ('zamowienia','tds') or auth.uid() is null or not mes2_test.has_permission('module.'||p_module||'.access') then
  raise exception 'Brak dostępu do dokumentów' using errcode='42501';end if;
 return jsonb_build_object(
 'shared',coalesce((select payload from mes2_test.document_module_shared where module=p_module),'{"docs":[],"dict":{}}'::jsonb),
 'shared_version',(select updated_at from mes2_test.document_module_shared where module=p_module),
 'draft',(select payload from mes2_test.document_module_drafts where module=p_module and user_id=auth.uid()),
 'draft_version',(select updated_at from mes2_test.document_module_drafts where module=p_module and user_id=auth.uid()));
end $$;


ALTER FUNCTION "public"."mes2_test_document_snapshot"("p_module" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_glue_apply"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
declare change jsonb; d jsonb; op text; oid uuid; ident uuid; old mes2_test.glue_entries%rowtype;
 packed bigint; used bigint; shortage bigint; made bigint; f text; affected uuid[]:=array[]::uuid[];
begin
 if not mes2_test.has_permission('module.klejenie.access') then raise exception 'Brak dostępu' using errcode='42501';end if;
 if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>5000 then raise exception 'Nieprawidłowa lista zmian';end if;
 perform pg_advisory_xact_lock(73462001);
 -- Wspólna blokada z Pakowaniem chroni saldo.
 for oid in select distinct (value->'data'->>'orderId')::uuid from jsonb_array_elements(p_changes) where value->'data'->>'orderId' is not null order by 1 loop
  perform pg_advisory_xact_lock(hashtextextended(oid::text,73459)); affected:=array_append(affected,oid);
 end loop;
 for change in select value from jsonb_array_elements(p_changes) loop
  op:=change->>'op'; d:=change->'data'; oid:=(d->>'orderId')::uuid; ident:=(d->>'id')::uuid;
  if op in ('entry.insert','entry.update','entry.import') then
   if not mes2_test.has_permission(case op when 'entry.insert' then 'klejenie.entry.add' when 'entry.update' then 'klejenie.entry.edit' else 'klejenie.data.import_export' end) then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   if oid is null or ident is null or not exists(select 1 from mes2_test.bobina_orders where id=oid and deleted_at is null) then raise exception 'Nieznane zlecenie';end if;
   if coalesce(d->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or (d->>'date')::date is null or coalesce((d->>'shift')::int,0) not between 1 and 3
    or coalesce((d->>'people')::int,0) not between 1 and 2 or jsonb_typeof(d->'employees') is distinct from 'array'
    or jsonb_array_length(d->'employees')<>(d->>'people')::int
    or coalesce((d->>'hours')::numeric,0) not between 0 and 16 or coalesce((d->>'down')::numeric,0)<0
    or coalesce((d->>'down')::numeric,0)>coalesce((d->>'hours')::numeric,0)*60 then raise exception 'Nieprawidłowa data, zmiana lub czas';end if;
   foreach f in array array['produced','wasteWrappers','wasteCartons','wasteFilters','wasteDisplay'] loop
    if coalesce((d->>f)::numeric,0)<0 or coalesce((d->>f)::numeric,0)<>trunc(coalesce((d->>f)::numeric,0)) then raise exception 'Nieprawidłowa ilość';end if;
   end loop;
   if op='entry.import' and exists(select 1 from mes2_test.glue_entries where id=ident) then continue;end if;
   if op='entry.update' then
    select * into old from mes2_test.glue_entries where id=ident for update;
    if not found or old.order_id<>oid then raise exception 'Nie znaleziono wpisu';end if;
    d:=d||jsonb_build_object('wip',coalesce((old.data->>'wip')::boolean,true));
    update mes2_test.glue_entries set data=d,updated_at=now() where id=ident;
   else
    if op='entry.insert' then d:=d||'{"wip":true}'::jsonb;end if;
    insert into mes2_test.glue_entries(id,order_id,employee_id,data) values(ident,oid,auth.uid(),d);
   end if;
  elsif op='entry.delete' then
   if not mes2_test.has_permission('klejenie.entry.delete') then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   delete from mes2_test.glue_entries where id=ident and order_id=oid;
   if not found then raise exception 'Nie znaleziono wpisu';end if;
  elsif op in ('correction.insert','correction.import') then
   if not mes2_test.has_permission(case when op='correction.import' then 'klejenie.data.import_export' else 'klejenie.corrections.add' end) then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   if oid is null or ident is null or not exists(select 1 from mes2_test.bobina_orders where id=oid and deleted_at is null)
    or coalesce(d->>'field','') not in ('produced','wasteWrappers','wasteCartons','wasteFilters','wasteDisplay')
    or coalesce((d->>'delta')::numeric,0)=0 or (d->>'delta')::numeric<>trunc((d->>'delta')::numeric)
    or length(trim(coalesce(d->>'reason','')))=0 then raise exception 'Nieprawidłowa korekta';end if;
   insert into mes2_test.glue_corrections(id,order_id,employee_id,data) values(ident,oid,auth.uid(),d) on conflict(id) do nothing;
  elsif op='config.save' then
   if not mes2_test.has_permission('klejenie.config.manage') and not mes2_test.has_permission('klejenie.data.import_export') then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   if jsonb_typeof(d) is distinct from 'object' or octet_length(d::text)>32768 then raise exception 'Nieprawidłowa konfiguracja';end if;
   update mes2_test.glue_settings set config=d where id=1;
  else raise exception 'Nieznana operacja';end if;
  insert into mes2_test.glue_audit(actor,action) values(auth.uid(),op);
 end loop;
 foreach oid in array affected loop
  select coalesce((select sum((p.data->>'packed')::bigint) from mes2_test.packing_entries p where p.order_id=oid),0)
   +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.packing_corrections c where c.order_id=oid and c.data->>'field'='packed'),0) into packed;
  select coalesce((select sum((e.data->>'produced')::bigint) from mes2_test.glue_entries e where e.order_id=oid and coalesce((e.data->>'wip')::boolean,true)),0)
   +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=oid and c.data->>'field'='produced'),0) into used;
  if used<0 or used>packed then raise exception 'Przekroczono dostępne WIP 2';end if;
  foreach f in array array['wasteWrappers','wasteCartons','wasteFilters','wasteDisplay'] loop
   if coalesce((select sum((e.data->>f)::bigint) from mes2_test.glue_entries e where e.order_id=oid),0)
    +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=oid and c.data->>'field'=f),0)<0 then raise exception 'Ujemny stan odpadu';end if;
  end loop;
 end loop;
end $_$;


ALTER FUNCTION "public"."mes2_test_glue_apply"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_glue_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare upstream jsonb; result jsonb;
begin
 if not mes2_test.has_permission('module.klejenie.access') then raise exception 'Brak dostępu do Klejenia' using errcode='42501';end if;
 upstream:=public.mes2_test_glue_upstream();
 select jsonb_build_object(
 'plans',upstream->'plans',
 'orders',coalesce((select jsonb_agg(o || jsonb_build_object(
  'glued',coalesce((select sum((e.data->>'produced')::bigint) from mes2_test.glue_entries e where e.order_id=(o->>'id')::uuid and coalesce((e.data->>'wip')::boolean,true)),0)
   +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=(o->>'id')::uuid and c.data->>'field'='produced'),0),
  'wasteWrappers',coalesce((select sum((e.data->>'wasteWrappers')::bigint) from mes2_test.glue_entries e where e.order_id=(o->>'id')::uuid),0)+coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=(o->>'id')::uuid and c.data->>'field'='wasteWrappers'),0),
  'wasteCartons',coalesce((select sum((e.data->>'wasteCartons')::bigint) from mes2_test.glue_entries e where e.order_id=(o->>'id')::uuid),0)+coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=(o->>'id')::uuid and c.data->>'field'='wasteCartons'),0),
  'wasteFilters',coalesce((select sum((e.data->>'wasteFilters')::bigint) from mes2_test.glue_entries e where e.order_id=(o->>'id')::uuid),0)+coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=(o->>'id')::uuid and c.data->>'field'='wasteFilters'),0),
  'wasteDisplay',coalesce((select sum((e.data->>'wasteDisplay')::bigint) from mes2_test.glue_entries e where e.order_id=(o->>'id')::uuid),0)+coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.glue_corrections c where c.order_id=(o->>'id')::uuid and c.data->>'field'='wasteDisplay'),0)
 ) ) from jsonb_array_elements(upstream->'orders') o),'[]'::jsonb),
 'entries',coalesce((select jsonb_agg(e.data||jsonb_build_object('id',e.id,'orderId',e.order_id,'employeeId',e.employee_id) order by e.created_at,e.id) from mes2_test.glue_entries e where mes2_test.has_permission('klejenie.entry.read_all') or (mes2_test.has_permission('klejenie.entry.read_own') and e.employee_id=auth.uid())),'[]'::jsonb),
 'corrections',coalesce((select jsonb_agg(c.data||jsonb_build_object('id',c.id,'orderId',c.order_id) order by c.created_at,c.id) from mes2_test.glue_corrections c where mes2_test.has_permission('klejenie.corrections.view')),'[]'::jsonb),
 'config',coalesce((select config from mes2_test.glue_settings where id=1 and (mes2_test.has_permission('klejenie.config.view') or mes2_test.has_permission('klejenie.config.manage') or mes2_test.has_permission('klejenie.entry.add'))),'{}'::jsonb),
 'log',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'ts',extract(epoch from a.created_at)*1000,'role',a.actor,'action',a.action) order by a.created_at desc) from (select * from mes2_test.glue_audit order by created_at desc limit 1000) a where mes2_test.has_permission('klejenie.log.view')),'[]'::jsonb)
 ) into result;
 return result;
end $$;


ALTER FUNCTION "public"."mes2_test_glue_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_glue_upstream"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.klejenie.access') then
  raise exception 'Brak dostępu do Klejenia' using errcode='42501';
 end if;
 return jsonb_build_object('plans',case when mes2_test.has_permission('bobina.plan.view')
  then coalesce((select plan from mes2_test.bobina_settings where id=1),'{}'::jsonb) else '{}'::jsonb end,
  'orders',coalesce((
  select jsonb_agg(jsonb_build_object(
   'id',o.id,'name',o.name,'target',o.target,'paper',o.paper,'closed',o.closed,
   'produced',coalesce((select sum(e.produced) from mes2_test.bobina_entries e where e.order_id=o.id),0)
    +coalesce((select sum(c.delta) from mes2_test.bobina_corrections c where c.order_id=o.id),0),
   'packed',coalesce((select sum((p.data->>'packed')::bigint) from mes2_test.packing_entries p where p.order_id=o.id),0)
    +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.packing_corrections c where c.order_id=o.id and c.data->>'field'='packed'),0),
   'shortage',coalesce((select sum((p.data->>'shortage')::bigint) from mes2_test.packing_entries p where p.order_id=o.id),0)
    +coalesce((select sum((c.data->>'delta')::bigint) from mes2_test.packing_corrections c where c.order_id=o.id and c.data->>'field'='shortage'),0),
   'packWaste',coalesce((select sum((p.data->>'cartonWaste')::bigint) from mes2_test.packing_entries p where p.order_id=o.id),0)
  ) order by o.name)
  from mes2_test.bobina_orders o where o.deleted_at is null or exists(select 1 from mes2_test.packing_entries p where p.order_id=o.id)
 ),'[]'::jsonb));
end $$;


ALTER FUNCTION "public"."mes2_test_glue_upstream"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_hall_count"("p_order" "uuid", "p_stage" "text", "p_quantity" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.hala.access') then raise exception 'Brak dostępu do Hali' using errcode='42501';end if;
 if p_stage is null or p_stage not in ('wip1','wip2') or (p_quantity is not null and p_quantity<0) or not exists(select 1 from mes2_test.bobina_orders where id=p_order and not closed and deleted_at is null) then raise exception 'Nieprawidłowa pozycja liczenia';end if;
 if p_quantity is null then delete from mes2_test.hall_inventory where order_id=p_order and stage=p_stage;
 else insert into mes2_test.hall_inventory(order_id,stage,quantity,counted_by) values(p_order,p_stage,p_quantity,auth.uid())
 on conflict(order_id,stage) do update set quantity=excluded.quantity,counted_by=excluded.counted_by,updated_at=now();end if;
end $$;


ALTER FUNCTION "public"."mes2_test_hall_count"("p_order" "uuid", "p_stage" "text", "p_quantity" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_hall_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.hala.access') then raise exception 'Brak dostępu do Hali' using errcode='42501';end if;
 return jsonb_build_object(
 'orders',coalesce((select jsonb_agg(jsonb_build_object(
  'id',o.id,'name',o.name,'target',o.target,'closed',o.closed,'paper',o.paper,'capacity',o.capacity,'length',o.roll_length,
  'roll',coalesce((select sum(e.produced) from mes2_test.bobina_entries e where e.order_id=o.id),0)+coalesce((select sum(c.delta) from mes2_test.bobina_corrections c where c.order_id=o.id),0),
  'packed',coalesce((select sum((p.data->>'packed')::bigint) from mes2_test.packing_entries p where p.order_id=o.id),0)+coalesce((select sum((p.data->>'delta')::bigint) from mes2_test.packing_corrections p where p.order_id=o.id and p.data->>'field'='packed'),0),
  'shortage',coalesce((select sum((p.data->>'shortage')::bigint) from mes2_test.packing_entries p where p.order_id=o.id),0)+coalesce((select sum((p.data->>'delta')::bigint) from mes2_test.packing_corrections p where p.order_id=o.id and p.data->>'field'='shortage'),0),
  'glued',coalesce((select sum((g.data->>'produced')::bigint) from mes2_test.glue_entries g where g.order_id=o.id and coalesce((g.data->>'wip')::boolean,true)),0)+coalesce((select sum((g.data->>'delta')::bigint) from mes2_test.glue_corrections g where g.order_id=o.id and g.data->>'field'='produced'),0)
 ) order by o.name) from mes2_test.bobina_orders o where o.deleted_at is null or exists(select 1 from mes2_test.bobina_entries e where e.order_id=o.id) or exists(select 1 from mes2_test.packing_entries e where e.order_id=o.id) or exists(select 1 from mes2_test.glue_entries e where e.order_id=o.id)),'[]'::jsonb),
 'bobina',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'orderId',e.order_id,'date',e.day,'machine',e.machine,'shift',e.shift,'produced',e.produced,'waste',e.waste,'reason',e.waste_reason,'paper',e.paper,'capacity',e.capacity,'length',e.roll_length,'bobbin',e.bobbin,'remaining',e.remaining,'done',case when e.done then 'TAK' else 'NIE' end,'createdAt',e.created_at) order by e.created_at,e.id) from mes2_test.bobina_entries e),'[]'::jsonb),
 'packing',coalesce((select jsonb_agg(jsonb_build_object('date',p.data->>'date','packed',p.data->'packed','shortage',p.data->'shortage','cartonWaste',p.data->'cartonWaste','reason',p.data->>'reason')) from mes2_test.packing_entries p),'[]'::jsonb),
 'glue',coalesce((select jsonb_agg(jsonb_build_object('date',g.data->>'date','produced',case when coalesce((g.data->>'wip')::boolean,true) then g.data->'produced' else '0'::jsonb end,'wasteWrappers',g.data->'wasteWrappers','wasteCartons',g.data->'wasteCartons','wasteFilters',g.data->'wasteFilters','wasteDisplay',g.data->'wasteDisplay','reason',g.data->>'reason','componentReason',g.data->>'componentReason')) from mes2_test.glue_entries g),'[]'::jsonb),
 'stock',coalesce((select jsonb_agg(jsonb_build_object('paper',s.paper,'capacity',s.capacity,'quantity',s.quantity,'created_at',s.created_at,'id',s.id)) from mes2_test.bobina_stock s),'[]'::jsonb),
 'stockWastePct',coalesce((select config->'stockWastePct' from mes2_test.bobina_settings where id=1),'1'::jsonb),
 'inventory',coalesce((select jsonb_agg(jsonb_build_object('orderId',i.order_id,'stage',i.stage,'count',i.quantity,'at',i.updated_at)) from mes2_test.hall_inventory i),'[]'::jsonb)
 );
end $$;


ALTER FUNCTION "public"."mes2_test_hall_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_import_bobina_archive"("p_archive" "jsonb", "p_employee_map" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare target_uuid uuid; payload jsonb;settings jsonb;item jsonb;order_item jsonb;v_source_key text;employee_name text;employee_uuid uuid;order_name text;order_uuid uuid;order_map jsonb:='{}'::jsonb;imported_plan jsonb:='{}'::jsonb;entry_count integer:=0;correction_count integer:=0;shift_count integer:=0;skipped_count integer:=0;plan_count integer:=0;matched_order_count integer:=0;existing_count integer;cfg jsonb;
begin
 if not mes2_test.has_permission('bobina.data') or not mes2_test.has_permission('bobina.order.manage') or not mes2_test.has_permission('bobina.entry.add') then raise exception 'Import wymaga praw do danych, zleceń i wpisów Bobiny' using errcode='42501';end if;
 if p_archive is null or octet_length(p_archive::text)>5242880 then raise exception 'Plik archiwum jest pusty albo przekracza 5 MB';end if;
 payload:=coalesce(p_archive->'data',p_archive);
 if jsonb_typeof(payload)<>'object' or jsonb_typeof(payload->'orders')<>'array' or jsonb_typeof(payload->'entries')<>'array' then raise exception 'Nieprawidłowy format archiwum Bobiny 1.0';end if;
 if jsonb_array_length(payload->'orders')>500 or jsonb_array_length(payload->'entries')>20000 then raise exception 'Archiwum przekracza limit 500 zleceń lub 20 000 wpisów';end if;
 if jsonb_typeof(coalesce(p_employee_map,'{}'::jsonb))<>'object' then raise exception 'Brak mapowania pracowników';end if;
 for order_item in select value from jsonb_array_elements(payload->'orders') loop
  order_name:=trim(coalesce(order_item->>'name',''));
  if length(order_name) not between 1 and 100 then raise exception 'Archiwum zawiera zlecenie bez poprawnej nazwy';end if;
  select count(*) into existing_count from mes2_test.bobina_orders where lower(trim(name))=lower(order_name) and deleted_at is null;
  if existing_count=1 then select id into order_uuid from mes2_test.bobina_orders where lower(trim(name))=lower(order_name) and deleted_at is null; end if;
  if existing_count>1 then raise exception 'W bazie testowej są zduplikowane zlecenia o nazwie %',order_name;end if;
  if existing_count=0 then
   insert into mes2_test.bobina_orders(name,target,paper,capacity,roll_length,due,closed,created_by)
   values(order_name,greatest(1,coalesce(nullif(order_item->>'target','')::integer,1)),coalesce(order_item->>'paper',''),greatest(0,coalesce(nullif(order_item->>'cap','')::numeric,0)),greatest(0,coalesce(nullif(order_item->>'len','')::numeric,0)),nullif(order_item->>'due','')::date,coalesce((order_item->>'closed')::boolean,false),auth.uid()) returning id into order_uuid;
  else
   matched_order_count:=matched_order_count+1;
  end if;
  order_map:=jsonb_set(order_map,array[lower(order_name)],to_jsonb(order_uuid::text),true);
  if jsonb_typeof(order_item->'aliases')='array' then
   for item in select value from jsonb_array_elements(order_item->'aliases') loop if length(trim(coalesce(item#>>'{}','')))>0 then order_map:=jsonb_set(order_map,array[lower(trim(item#>>'{}'))],to_jsonb(order_uuid::text),true);end if;end loop;
  end if;
 end loop;
 for item in select value from jsonb_array_elements(payload->'entries') where value->>'kind'='plan' loop
  if length(trim(coalesce(item->>'machine',''))) between 1 and 100 then
   imported_plan:=jsonb_set(imported_plan,array[trim(item->>'machine')],coalesce((select jsonb_agg(to_jsonb(order_map->>lower(trim(q#>>'{}')))) from jsonb_array_elements(coalesce(item->'queue','[]'::jsonb)) q where order_map ? lower(trim(q#>>'{}'))),'[]'::jsonb),true);
   plan_count:=plan_count+1;
  end if;
 end loop;
 for item in select value from jsonb_array_elements(payload->'entries') order by case when value->>'kind'='corr' then 2 else 1 end loop
  if coalesce(item->>'kind','entry')='corr' and item->>'corr_field'='produced' then
   v_source_key:='corr:'||coalesce(nullif(item->>'uid',''),md5(item::text));
   target_uuid:=null;
   order_name:=lower(trim(coalesce(item->>'order','')));order_uuid:=nullif(order_map->>order_name,'')::uuid;
   if order_uuid is null then raise exception 'Korekta nie pasuje do zlecenia: %',coalesce(item->>'order','');end if;
   select c.id into target_uuid from mes2_test.bobina_corrections c join mes2_test.bobina_import_sources src on src.target_id=c.id where src.source_key=v_source_key and c.order_id=order_uuid;
   if target_uuid is null then
   select c.id into target_uuid from mes2_test.bobina_corrections c
   where c.order_id=order_uuid and c.delta=coalesce(nullif(item->>'corr_cnt','')::integer,0)-coalesce(nullif(item->>'corr_sys','')::integer,0)
    and c.reason=coalesce(nullif(trim(item->>'corr_reason'),''),'Korekta zaimportowana z Bobiny 1.0')
    and (exists(select 1 from mes2_test.bobina_import_sources x where x.source_key=v_source_key and x.target_id=c.id)
      or not exists(select 1 from mes2_test.bobina_import_sources x where x.target_id=c.id and x.source_key<>v_source_key))
   order by c.created_at,c.id limit 1;
   end if;
   if target_uuid is not null then
    insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'correction',auth.uid(),target_uuid)
    on conflict(source_key) do update set target_id=excluded.target_id;
    skipped_count:=skipped_count+1;continue;
   end if;

   insert into mes2_test.bobina_corrections(order_id,delta,reason,created_by) values(order_uuid,coalesce(nullif(item->>'corr_cnt','')::integer,0)-coalesce(nullif(item->>'corr_sys','')::integer,0),coalesce(nullif(trim(item->>'corr_reason'),''),'Korekta zaimportowana z Bobiny 1.0'),auth.uid()) returning id into target_uuid;
   insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'correction',auth.uid(),target_uuid) on conflict(source_key) do update set target_id=excluded.target_id;correction_count:=correction_count+1;
  elsif coalesce(item->>'kind','entry')='shift' then
   v_source_key:='shift:'||coalesce(nullif(item->>'uid',''),md5(item::text));
   target_uuid:=null;
   employee_name:=coalesce(nullif(trim(item->>'employee'),''),nullif(trim(item->>'by'),''),'');
   if employee_name<>'' then employee_uuid:=nullif(p_employee_map->>employee_name,'')::uuid;else employee_uuid:=auth.uid();end if;
   if employee_uuid is null or not exists(select 1 from mes2_test.members where user_id=employee_uuid and active) then raise exception 'Brakuje aktywnego konta dla pracownika ze zmiany: %',employee_name;end if;
   select sh.id into target_uuid from mes2_test.bobina_shifts sh join mes2_test.bobina_import_sources src on src.target_id=sh.id where src.source_key=v_source_key;
   if target_uuid is null then
   select sh.id into target_uuid from mes2_test.bobina_shifts sh
   where sh.employee_id=employee_uuid and sh.day=(item->>'date')::date
    and sh.shift=greatest(1,least(3,coalesce(nullif(item->>'shift','')::smallint,1)))
    and sh.machine=coalesce(item->>'machine','') and sh.hours=greatest(.01,least(24,coalesce(nullif(item->>'hours','')::numeric,8)))
    and (exists(select 1 from mes2_test.bobina_import_sources x where x.source_key=v_source_key and x.target_id=sh.id)
      or not exists(select 1 from mes2_test.bobina_import_sources x where x.target_id=sh.id and x.source_key<>v_source_key))
   order by sh.created_at,sh.id limit 1;
   end if;
   if target_uuid is not null then
    insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'shift',auth.uid(),target_uuid)
    on conflict(source_key) do update set target_id=excluded.target_id;
    skipped_count:=skipped_count+1;continue;
   end if;
   insert into mes2_test.bobina_shifts(employee_id,day,shift,machine,hours) values(employee_uuid,(item->>'date')::date,greatest(1,least(3,coalesce(nullif(item->>'shift','')::smallint,1))),coalesce(item->>'machine',''),greatest(.01,least(24,coalesce(nullif(item->>'hours','')::numeric,8)))) returning id into target_uuid;
   insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'shift',auth.uid(),target_uuid) on conflict(source_key) do update set target_id=excluded.target_id;shift_count:=shift_count+1;
  elsif coalesce(item->>'kind','entry') in ('entry','') then
   v_source_key:='entry:'||coalesce(nullif(item->>'uid',''),md5(item::text));
   target_uuid:=null;
   employee_name:=coalesce(nullif(trim(item->>'employee'),''),nullif(trim(item->>'by'),''),'');
   employee_uuid:=nullif(p_employee_map->>employee_name,'')::uuid;
   if employee_uuid is null or not exists(select 1 from mes2_test.members where user_id=employee_uuid and active) then raise exception 'Brakuje aktywnego konta dla pracownika: %',employee_name;end if;
   order_name:=lower(trim(coalesce(item->>'order','')));order_uuid:=nullif(order_map->>order_name,'')::uuid;
   if order_uuid is null then raise exception 'Wpis nie pasuje do zlecenia: %',coalesce(item->>'order','');end if;
   select e.id into target_uuid from mes2_test.bobina_entries e join mes2_test.bobina_import_sources src on src.target_id=e.id where src.source_key=v_source_key and e.order_id=order_uuid;
   if target_uuid is null then
   select e.id into target_uuid from mes2_test.bobina_entries e
   where e.order_id=order_uuid and e.employee_id=employee_uuid and e.day=(item->>'date')::date
    and e.machine=coalesce(item->>'machine','') and e.shift=greatest(1,least(3,coalesce(nullif(item->>'shift','')::smallint,1)))
    and e.produced=greatest(0,coalesce(nullif(item->>'produced','')::integer,0))
    and coalesce(e.bobbin,'')=coalesce(nullif(item->>'bobbin_id',''),nullif(item->>'bobbin_index',''),'')
    and (exists(select 1 from mes2_test.bobina_import_sources x where x.source_key=v_source_key and x.target_id=e.id)
      or not exists(select 1 from mes2_test.bobina_import_sources x where x.target_id=e.id and x.source_key<>v_source_key))
   order by e.created_at,e.id limit 1;
   end if;
   if target_uuid is not null then
    insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'entry',auth.uid(),target_uuid)
    on conflict(source_key) do update set target_id=excluded.target_id;
    skipped_count:=skipped_count+1;continue;
   end if;

   insert into mes2_test.bobina_entries(order_id,employee_id,day,machine,shift,produced,downtime_minutes,paper,capacity,roll_length,bobbin,remaining,done,waste,waste_reason,down_reason,notes)
   values(order_uuid,employee_uuid,(item->>'date')::date,coalesce(item->>'machine',''),greatest(1,least(3,coalesce(nullif(item->>'shift','')::smallint,1))),greatest(0,coalesce(nullif(item->>'produced','')::integer,0)),greatest(0,coalesce(nullif(item->>'down_min','')::integer,0)),coalesce(item->>'paper',''),greatest(0,coalesce(nullif(item->>'capacity','')::numeric,nullif(item->>'bobbin_m','')::numeric,0)),greatest(0,coalesce(nullif(item->>'roll_length_m','')::numeric,nullif(item->>'length','')::numeric,0)),coalesce(nullif(item->>'bobbin_id',''),nullif(item->>'bobbin_index',''),''),greatest(0,coalesce(nullif(item->>'remaining_m','')::numeric,nullif(item->>'carry_m','')::numeric,0)),coalesce(lower(item->>'completed') in ('true','t','yes','y','tak','1'),lower(item->>'done') in ('true','t','yes','y','tak','1'),false),greatest(0,coalesce(nullif(item->>'waste','')::integer,0)),coalesce(item->>'waste_reason',''),coalesce(item->>'down_reason',''),coalesce(item->>'notes','')) returning id into target_uuid;
   insert into mes2_test.bobina_import_sources(source_key,source_kind,imported_by,target_id) values(v_source_key,'entry',auth.uid(),target_uuid) on conflict(source_key) do update set target_id=excluded.target_id;entry_count:=entry_count+1;
  end if;
 end loop;
 settings:=coalesce(payload->'settings','{}'::jsonb);
 cfg:=jsonb_build_object('machines',coalesce(settings->'machines','[]'::jsonb),'shift',coalesce(settings->'default_shift','"1"'::jsonb));
 insert into mes2_test.bobina_settings(id,config,plan,updated_at,updated_by) values(1,cfg,imported_plan,now(),auth.uid())
 on conflict(id) do update set config=excluded.config,plan=case when plan_count>0 then excluded.plan else mes2_test.bobina_settings.plan end,updated_at=now(),updated_by=auth.uid();
 return jsonb_build_object('orders',jsonb_array_length(payload->'orders'),'matchedOrders',matched_order_count,'entries',entry_count,'corrections',correction_count,'shifts',shift_count,'plannedMachines',plan_count,'skipped',skipped_count);
end $$;


ALTER FUNCTION "public"."mes2_test_import_bobina_archive"("p_archive" "jsonb", "p_employee_map" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_inbox"("p_read" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not exists(select 1 from mes2_test.members where user_id=auth.uid() and active) then raise exception 'Brak sesji' using errcode='42501';end if;
 if p_read then update mes2_test.schedule_inbox set read_at=now() where recipient=auth.uid() and read_at is null;end if;
 return coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc) from (select id,message,created_at,read_at from mes2_test.schedule_inbox where recipient=auth.uid() order by created_at desc limit 100) x),'[]');
end $$;


ALTER FUNCTION "public"."mes2_test_inbox"("p_read" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_my_permissions"() RETURNS "text"[]
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
 select coalesce(array_agg(c.permission_key order by c.sort_order),array[]::text[])
 from mes2_test.members m
 join mes2_test.permission_catalog c on true
 left join mes2_test.member_permissions mp on mp.user_id=m.user_id and mp.permission_key=c.permission_key
 left join mes2_test.role_permissions rp on rp.role=m.role and rp.permission_key=c.permission_key
 where m.user_id=auth.uid() and m.active
   and case when c.permission_key='system.permissions.manage' then m.role='admin' else coalesce(mp.allowed,rp.allowed,false) end
$$;


ALTER FUNCTION "public"."mes2_test_my_permissions"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_admin_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 return jsonb_build_object(
  'settings',(select coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) from mes2_test.portal_nas_settings s),
  'tokens',(select coalesce(jsonb_agg(to_jsonb(t)-'token_hash' order by t.created_at desc),'[]'::jsonb) from mes2_test.portal_nas_tokens t),
  'files',(select coalesce(jsonb_agg(to_jsonb(f) order by f.updated_at desc),'[]'::jsonb) from (select * from mes2_test.portal_nas_files order by updated_at desc limit 200) f));
end $$;


ALTER FUNCTION "public"."mes2_test_nas_admin_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_create_token"("p_name" "text", "p_token_hash" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v_id uuid;
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 insert into mes2_test.portal_nas_tokens(name,token_hash,created_by) values(trim(p_name),p_token_hash,auth.uid()) returning id into v_id;
 return v_id;
end $$;


ALTER FUNCTION "public"."mes2_test_nas_create_token"("p_name" "text", "p_token_hash" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_register_document"("p_token_hash" "text", "p_company" "uuid", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_title" "text", "p_storage_path" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $_$
declare v_admin uuid; v_doc uuid;
begin
 select created_by into v_admin from mes2_test.portal_nas_tokens where token_hash=p_token_hash and active;
 if v_admin is null then raise exception 'Nieprawidłowy token' using errcode='42501'; end if;
 if not starts_with(coalesce(p_storage_path,''),'documents/nas/'||p_company::text||'/') or coalesce(p_sha256,'') !~ '^[0-9a-f]{64}$' then
  raise exception 'Nieprawidłowy dokument' using errcode='22023';
 end if;
 perform public.mes2_test_nas_report(p_token_hash,p_company,'to_portal',p_source_key,p_sha256,p_size,'Przesyłanie');
 select document_id into v_doc from mes2_test.portal_nas_files
  where company_id=p_company and direction='to_portal' and source_key=p_source_key and sha256=p_sha256 for update;
 if v_doc is null then
  insert into mes2_test.portal_documents(company_id,title,category,storage_path,published,created_by)
  values(p_company,left(trim(p_title),200),'Inne',p_storage_path,false,v_admin) returning id into v_doc;
 end if;
 update mes2_test.portal_nas_files set document_id=v_doc,status='Zsynchronizowany',updated_at=now()
  where company_id=p_company and direction='to_portal' and source_key=p_source_key and sha256=p_sha256;
 return v_doc;
end $_$;


ALTER FUNCTION "public"."mes2_test_nas_register_document"("p_token_hash" "text", "p_company" "uuid", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_title" "text", "p_storage_path" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_report"("p_token_hash" "text", "p_company" "uuid", "p_direction" "text", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_status" "text", "p_error" "text" DEFAULT ''::"text", "p_next_attempt" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_project" "uuid" DEFAULT NULL::"uuid") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not exists(select 1 from mes2_test.portal_nas_tokens where token_hash=p_token_hash and active) then raise exception 'Nieprawidłowy token' using errcode='42501'; end if;
 if not exists(select 1 from mes2_test.portal_nas_settings s join mes2_test.client_companies c on c.id=s.company_id and c.active
   where s.company_id=p_company and ((p_direction='to_nas' and s.client_to_nas) or (p_direction='to_portal' and s.nas_to_client))) then
  raise exception 'Ten kierunek synchronizacji jest wyłączony' using errcode='42501';
 end if;
 if p_project is not null and not exists(select 1 from mes2_test.portal_projects where id=p_project and company_id=p_company) then
  raise exception 'Projekt nie należy do firmy' using errcode='42501';
 end if;
 insert into mes2_test.portal_nas_files(company_id,direction,source_key,sha256,size_bytes,status,error,next_attempt_at,project_id)
 values(p_company,p_direction,p_source_key,coalesce(p_sha256,''),coalesce(p_size,0),p_status,left(coalesce(p_error,''),2000),p_next_attempt,p_project)
 on conflict(company_id,direction,source_key,sha256) do update set size_bytes=excluded.size_bytes,status=excluded.status,
  error=excluded.error,next_attempt_at=excluded.next_attempt_at,updated_at=now();
 return true;
end $$;


ALTER FUNCTION "public"."mes2_test_nas_report"("p_token_hash" "text", "p_company" "uuid", "p_direction" "text", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_status" "text", "p_error" "text", "p_next_attempt" timestamp with time zone, "p_project" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_revoke_token"("p_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 update mes2_test.portal_nas_tokens set active=false where id=p_id;
 return found;
end $$;


ALTER FUNCTION "public"."mes2_test_nas_revoke_token"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_save_settings"("p_company" "uuid", "p_folder" "text", "p_client_to_nas" boolean, "p_nas_to_client" boolean) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.is_portal_manager() then raise exception 'Brak dostępu' using errcode='42501'; end if;
 lock table mes2_test.portal_nas_settings in share row exclusive mode;
 -- Katalogi firm nie mogą się pokrywać ani zawierać w sobie.
 if exists(select 1 from mes2_test.portal_nas_settings s where s.company_id<>p_company
   and (starts_with(lower(s.folder)||'/',lower(p_folder)||'/') or starts_with(lower(p_folder)||'/',lower(s.folder)||'/'))) then
  raise exception 'Ten katalog pokrywa się z katalogiem innej firmy' using errcode='22023';
 end if;
 insert into mes2_test.portal_nas_settings(company_id,folder,client_to_nas,nas_to_client,updated_by)
 values(p_company,p_folder,coalesce(p_client_to_nas,false),coalesce(p_nas_to_client,false),auth.uid())
 on conflict(company_id) do update set folder=excluded.folder,client_to_nas=excluded.client_to_nas,
  nas_to_client=excluded.nas_to_client,updated_at=now(),updated_by=excluded.updated_by;
 return true;
end $$;


ALTER FUNCTION "public"."mes2_test_nas_save_settings"("p_company" "uuid", "p_folder" "text", "p_client_to_nas" boolean, "p_nas_to_client" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_nas_work"("p_token_hash" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 update mes2_test.portal_nas_tokens set last_seen_at=now() where token_hash=p_token_hash and active;
 if not found then raise exception 'Nieprawidłowy token' using errcode='42501'; end if;
 return (select coalesce(jsonb_agg(jsonb_build_object(
   'company_id',s.company_id,'folder',s.folder,'client_to_nas',s.client_to_nas,'nas_to_client',s.nas_to_client,
   'projects',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'storage_path',p.storage_path) order by p.created_at),'[]'::jsonb)
     from mes2_test.portal_projects p where s.client_to_nas and p.company_id=s.company_id
     and not exists(select 1 from mes2_test.portal_nas_files f where f.project_id=p.id and f.direction='to_nas' and f.status in ('Zsynchronizowany','Pominięty'))),
   'sent',(select coalesce(jsonb_agg(jsonb_build_object('source_key',f.source_key,'sha256',f.sha256)),'[]'::jsonb)
     from mes2_test.portal_nas_files f where f.company_id=s.company_id and f.direction='to_portal' and f.status='Zsynchronizowany')
  )),'[]'::jsonb)
  from mes2_test.portal_nas_settings s join mes2_test.client_companies c on c.id=s.company_id and c.active
  where s.client_to_nas or s.nas_to_client);
end $$;


ALTER FUNCTION "public"."mes2_test_nas_work"("p_token_hash" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_office_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_payload jsonb; old_time timestamptz;
begin
 if not mes2_test.has_permission('module.dostawy.access') or not mes2_test.has_permission('dostawy.plan.view') then raise exception 'Brak dostępu do harmonogramu' using errcode='42501';end if;
 if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_typeof(p_payload->'employees') is distinct from 'array' or jsonb_typeof(p_payload->'assignments') is distinct from 'array' then raise exception 'Nieprawidłowy format harmonogramu' using errcode='22023';end if;
 perform pg_advisory_xact_lock(734052019);
 select payload,updated_at into old_payload,old_time from mes2_test.office_schedule_state where id=1 for update;
 if old_time is distinct from p_expected then raise exception 'Harmonogram zmieniła inna osoba. Ponów zmianę po odświeżeniu.' using errcode='40001';end if;
 old_payload:=coalesce(old_payload,'{"employees":[],"assignments":[],"workSaturday":false}'::jsonb);
 if ((p_payload->'assignments') is distinct from (old_payload->'assignments') or coalesce(p_payload->'workSaturday','false'::jsonb) is distinct from coalesce(old_payload->'workSaturday','false'::jsonb)) and not mes2_test.has_permission('dostawy.plan.edit') then raise exception 'Brak prawa edycji harmonogramu' using errcode='42501';end if;
 if (p_payload->'employees') is distinct from (old_payload->'employees') and not mes2_test.has_permission('dostawy.people.manage') then raise exception 'Brak prawa zarządzania osobami' using errcode='42501';end if;
 if not mes2_test.has_permission('dostawy.plan.edit') and not mes2_test.has_permission('dostawy.people.manage') then raise exception 'Brak prawa zapisu' using errcode='42501';end if;
 insert into mes2_test.office_schedule_state(id,payload,updated_at,updated_by) values(1,
  jsonb_build_object('format','emburn-mes-2-office-schedule','version',1,'employees',p_payload->'employees','assignments',p_payload->'assignments','workSaturday',coalesce(p_payload->'workSaturday','false'::jsonb)),clock_timestamp(),auth.uid())
 on conflict(id) do update set payload=excluded.payload,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
 return public.mes2_test_office_snapshot();
end $$;


ALTER FUNCTION "public"."mes2_test_office_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_office_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.dostawy.access') or not mes2_test.has_permission('dostawy.plan.view') then
  raise exception 'Brak dostępu do harmonogramu' using errcode='42501';end if;
 return coalesce((select jsonb_build_object('payload',s.payload,'updated_at',s.updated_at,
  'updated_by',coalesce((select u.email from auth.users u where u.id=s.updated_by),'—'))
  from mes2_test.office_schedule_state s where id=1),
  jsonb_build_object('payload',jsonb_build_object('employees','[]'::jsonb,'assignments','[]'::jsonb,'workSaturday',false),'updated_at',null,'updated_by','—'));
end $$;


ALTER FUNCTION "public"."mes2_test_office_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_order_report"("p_order" "uuid", "p_from" "date", "p_to" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.has_permission('module.klejenie.access')
 or not mes2_test.has_permission('klejenie.reports.export')
 or not mes2_test.has_permission('bobina.entry.read_all')
 or not mes2_test.has_permission('pakowanie.entry.read_all')
 or not mes2_test.has_permission('klejenie.entry.read_all')
 then raise exception 'Brak prawa do pełnej historii etapów' using errcode='42501';end if;
 if p_order is null or p_from is null or p_to is null or p_from>p_to then raise exception 'Nieprawidłowy zakres';end if;
 return jsonb_build_object(
 'bobina',coalesce((select jsonb_agg(jsonb_build_object('date',e.day,'machine',e.machine,'shift',e.shift,'produced',e.produced,'waste',e.waste,'bobbin',e.bobbin,'employee',coalesce(u.email::text,'')) order by e.day,e.created_at) from mes2_test.bobina_entries e left join auth.users u on u.id=e.employee_id where e.order_id=p_order and e.day between p_from and p_to),'[]'::jsonb),
 'packing',coalesce((select jsonb_agg(p.data||jsonb_build_object('employee',coalesce(u.email::text,'')) order by p.created_at) from mes2_test.packing_entries p left join auth.users u on u.id=p.employee_id where p.order_id=p_order and (p.data->>'date')::date between p_from and p_to),'[]'::jsonb),
 'glue',coalesce((select jsonb_agg(g.data order by g.created_at) from mes2_test.glue_entries g where g.order_id=p_order and (g.data->>'date')::date between p_from and p_to),'[]'::jsonb),
 'corrections',coalesce((select jsonb_agg(x) from (
 select jsonb_build_object('stage','Bobina','date',c.created_at::date,'delta',c.delta,'reason',c.reason) x from mes2_test.bobina_corrections c where c.order_id=p_order and c.created_at::date between p_from and p_to
 union all select c.data||jsonb_build_object('stage','Pakowanie') from mes2_test.packing_corrections c where c.order_id=p_order and (c.data->>'date')::date between p_from and p_to
 union all select c.data||jsonb_build_object('stage','Klejenie') from mes2_test.glue_corrections c where c.order_id=p_order and (c.data->>'date')::date between p_from and p_to
 ) q),'[]'::jsonb));
end $$;


ALTER FUNCTION "public"."mes2_test_order_report"("p_order" "uuid", "p_from" "date", "p_to" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_packing_apply"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare c jsonb; d jsonb; ident uuid; oid uuid; old mes2_test.packing_entries%rowtype; op text; produced_total bigint; used bigint; shortage bigint;
begin
 if not mes2_test.has_permission('module.pakowanie.access') or jsonb_typeof(p_changes)<>'array' or jsonb_array_length(p_changes)>200 then raise exception 'Nieprawidłowa operacja' using errcode='42501';end if;
 -- Wspólna blokada serializuje zmiany salda w Pakowaniu.
 perform pg_advisory_xact_lock(73462001);
 for c in select value from jsonb_array_elements(p_changes) loop
  op:=c->>'op';d:=c->'data';ident:=nullif(d->>'id','')::uuid;oid:=nullif(d->>'orderId','')::uuid;
  if op in ('entry.insert','entry.update') then
   if not mes2_test.has_permission(case when op='entry.insert' then 'pakowanie.entry.add' else 'pakowanie.entry.edit' end) then raise exception 'Brak uprawnienia do wpisu' using errcode='42501';end if;
   if ident is null or oid is null or not exists(select 1 from mes2_test.bobina_orders where id=oid and deleted_at is null) then raise exception 'Nieprawidłowe zlecenie';end if;
   if jsonb_typeof(d->'packed')<>'number' or jsonb_typeof(d->'shortage')<>'number' or jsonb_typeof(d->'cartonWaste')<>'number' or (d->>'packed')::numeric<0 or (d->>'shortage')::numeric<0 or (d->>'cartonWaste')::numeric<0 or (d->>'packed')::numeric<>trunc((d->>'packed')::numeric) or (d->>'shortage')::numeric<>trunc((d->>'shortage')::numeric) or (d->>'cartonWaste')::numeric<>trunc((d->>'cartonWaste')::numeric) or coalesce((d->>'hours')::numeric,0) not between 0 and 16 or coalesce((d->>'down')::numeric,0)<0 or coalesce((d->>'down')::numeric,0)>coalesce((d->>'hours')::numeric,0)*60 or coalesce((d->>'shift')::int,0) not between 1 and 3 then raise exception 'Nieprawidłowe ilości lub czas';end if;
   perform pg_advisory_xact_lock(hashtextextended(oid::text,73459));
   if op='entry.insert' then insert into mes2_test.packing_entries(id,order_id,employee_id,data) values(ident,oid,auth.uid(),d);
   else select * into old from mes2_test.packing_entries where id=ident for update;if not found or old.order_id<>oid then raise exception 'Nie znaleziono wpisu';end if;
    update mes2_test.packing_entries set data=d,updated_at=now() where id=ident;end if;
  elsif op='entry.delete' then
   if not mes2_test.has_permission('pakowanie.entry.delete') then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   select * into old from mes2_test.packing_entries where id=ident for update;if not found or oid is null or old.order_id<>oid then raise exception 'Nie znaleziono wpisu';end if;
   perform pg_advisory_xact_lock(hashtextextended(oid::text,73459));delete from mes2_test.packing_entries where id=ident;
  elsif op='correction.insert' then
   if not mes2_test.has_permission('pakowanie.corrections.add') then raise exception 'Brak uprawnienia' using errcode='42501';end if;
   if oid is null or ident is null or d->>'field' not in ('packed','shortage') or coalesce((d->>'delta')::bigint,0)=0 or not exists(select 1 from mes2_test.bobina_orders where id=oid and deleted_at is null) or length(trim(coalesce(d->>'reason','')))=0 then raise exception 'Nieprawidłowa korekta';end if;
   perform pg_advisory_xact_lock(hashtextextended(oid::text,73459));
   insert into mes2_test.packing_corrections(id,order_id,employee_id,data) values(ident,oid,auth.uid(),d);
  elsif op='config.save' then
   if not mes2_test.has_permission('pakowanie.config.manage') or jsonb_typeof(d)<>'object' or octet_length(d::text)>32768 then raise exception 'Brak uprawnienia lub błędna konfiguracja' using errcode='42501';end if;
   update mes2_test.packing_settings set config=d where id=1;
  else raise exception 'Nieznana operacja';end if;
  insert into mes2_test.packing_audit(actor,action) values(auth.uid(),op);
 end loop;
 -- Sprawdź saldo po całej operacji, włącznie z korektami.
 for oid in select distinct (value->'data'->>'orderId')::uuid from jsonb_array_elements(p_changes) where value->'data'->>'orderId' is not null loop
  select coalesce((select sum(produced) from mes2_test.bobina_entries where order_id=oid),0)+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=oid),0) into produced_total;
  select coalesce(sum((data->>'packed')::bigint),0),coalesce(sum((data->>'shortage')::bigint),0) into used,shortage from mes2_test.packing_entries where order_id=oid;
  used:=used+coalesce((select sum((data->>'delta')::bigint) from mes2_test.packing_corrections where order_id=oid and data->>'field'='packed'),0);
  shortage:=shortage+coalesce((select sum((data->>'delta')::bigint) from mes2_test.packing_corrections where order_id=oid and data->>'field'='shortage'),0);
  if used<0 or shortage<0 or used+shortage>produced_total then raise exception 'Przekroczono dostępny stan WIP 1 dla zlecenia';end if;
 end loop;
end $$;


ALTER FUNCTION "public"."mes2_test_packing_apply"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_packing_list_save"("p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_shared jsonb; sv timestamptz; dv timestamptz; uid uuid:=auth.uid();
begin
 if uid is null or not mes2_test.has_permission('module.packing-list.access') then raise exception 'Brak dostępu do Packing List' using errcode='42501';end if;
 perform pg_advisory_xact_lock(734052020);
 select payload,updated_at into old_shared,sv from mes2_test.packing_list_shared where id=1;
 select updated_at into dv from mes2_test.packing_list_drafts where user_id=uid;
 old_shared:=coalesce(old_shared,'{"docs":[],"dict":[],"seller":null,"cap":0}'::jsonb);
 if p_draft is not null then
  if not mes2_test.has_permission('packinglist.document.edit') then raise exception 'Brak prawa edycji dokumentu' using errcode='42501';end if;
  if jsonb_typeof(p_draft) is distinct from 'object' or jsonb_typeof(p_draft->'items') is distinct from 'array' or jsonb_typeof(p_draft->'pallets') is distinct from 'array' then raise exception 'Nieprawidłowy szkic' using errcode='22023';end if;
  if dv is distinct from p_draft_version then raise exception 'Szkic zmienił się w innej karcie. Pobierz kopię i odśwież dane.' using errcode='40001';end if;
  insert into mes2_test.packing_list_drafts values(uid,p_draft,clock_timestamp()) on conflict(user_id) do update set payload=excluded.payload,updated_at=excluded.updated_at;
 end if;
 if p_shared is not null then
  if jsonb_typeof(p_shared->'docs') is distinct from 'array' or jsonb_typeof(p_shared->'dict') is distinct from 'array' then raise exception 'Nieprawidłowe archiwum' using errcode='22023';end if;
  if sv is distinct from p_shared_version then raise exception 'Archiwum zmieniło się w innej karcie. Pobierz kopię i odśwież dane.' using errcode='40001';end if;
  if p_shared->'docs' is distinct from old_shared->'docs' and not mes2_test.has_permission('packinglist.archive.manage') then raise exception 'Brak prawa zarządzania archiwum' using errcode='42501';end if;
  if p_shared->'dict' is distinct from old_shared->'dict' and not mes2_test.has_permission('packinglist.dictionary.manage') then raise exception 'Brak prawa zarządzania słownikiem' using errcode='42501';end if;
  if (p_shared->'seller' is distinct from old_shared->'seller' or p_shared->'cap' is distinct from old_shared->'cap') and not mes2_test.has_permission('packinglist.settings.manage') then raise exception 'Brak prawa zmiany ustawień' using errcode='42501';end if;
  insert into mes2_test.packing_list_shared values(1,p_shared,clock_timestamp(),uid) on conflict(id) do update set payload=excluded.payload,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
 end if;
 return public.mes2_test_packing_list_snapshot();
end $$;


ALTER FUNCTION "public"."mes2_test_packing_list_save"("p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_packing_list_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.has_permission('module.packing-list.access') then raise exception 'Brak dostępu do Packing List' using errcode='42501';end if;
 return jsonb_build_object(
 'shared',coalesce((select payload from mes2_test.packing_list_shared where id=1),'{"docs":[],"dict":[],"seller":null,"cap":0}'::jsonb),
 'shared_version',(select updated_at from mes2_test.packing_list_shared where id=1),
 'draft',(select payload from mes2_test.packing_list_drafts where user_id=auth.uid()),
 'draft_version',(select updated_at from mes2_test.packing_list_drafts where user_id=auth.uid()));
end $$;


ALTER FUNCTION "public"."mes2_test_packing_list_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_packing_plan"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.pakowanie.access') or not mes2_test.has_permission('pakowanie.orders.view') then
  raise exception 'Brak dostępu do planu Pakowania' using errcode='42501';
 end if;
 return coalesce((select plan from mes2_test.bobina_settings where id=1),'{}'::jsonb);
end $$;


ALTER FUNCTION "public"."mes2_test_packing_plan"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_packing_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare result jsonb; can_all boolean;
begin
 if not mes2_test.has_permission('module.pakowanie.access') then raise exception 'Brak dostępu do Pakowania' using errcode='42501';end if;
 can_all:=mes2_test.has_permission('pakowanie.entry.read_all');
 select jsonb_build_object(
 'importIds',case when mes2_test.has_permission('pakowanie.data.import_export') then
  coalesce((select jsonb_agg(id) from (
   select id from mes2_test.packing_entries union select id from mes2_test.packing_corrections
  ) ids),'[]'::jsonb) else '[]'::jsonb end,
 'orders',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'name',o.name,'target',o.target,'paper',o.paper,'closed',o.closed,'glued',
 coalesce((select sum((g.data->>'produced')::bigint) from mes2_test.glue_entries g where g.order_id=o.id and coalesce((g.data->>'wip')::boolean,true)),0)
 +coalesce((select sum((g.data->>'delta')::bigint) from mes2_test.glue_corrections g where g.order_id=o.id and g.data->>'field'='produced'),0),
 'produced',coalesce((select sum(e.produced) from mes2_test.bobina_entries e where e.order_id=o.id),0)+coalesce((select sum(c.delta) from mes2_test.bobina_corrections c where c.order_id=o.id),0))) from mes2_test.bobina_orders o where o.deleted_at is null or exists(select 1 from mes2_test.packing_entries p where p.order_id=o.id)),'[]'::jsonb),
 'entries',coalesce((select jsonb_agg(p.data||jsonb_build_object('id',p.id,'orderId',p.order_id,'employeeId',p.employee_id) order by p.created_at,p.id) from mes2_test.packing_entries p where can_all or (mes2_test.has_permission('pakowanie.entry.read_own') and p.employee_id=auth.uid())),'[]'::jsonb),
 'balances',coalesce((select jsonb_object_agg(t.order_id,jsonb_build_object('packed',t.packed,'shortage',t.shortage)) from (select order_id,sum(packed) packed,sum(shortage) shortage from (select order_id,(data->>'packed')::bigint packed,(data->>'shortage')::bigint shortage from mes2_test.packing_entries union all select order_id,case when data->>'field'='packed' then (data->>'delta')::bigint else 0 end,case when data->>'field'='shortage' then (data->>'delta')::bigint else 0 end from mes2_test.packing_corrections) z group by order_id) t),'{}'::jsonb),
 'corrections',coalesce((select jsonb_agg(c.data||jsonb_build_object('id',c.id,'orderId',c.order_id) order by c.created_at,c.id) from mes2_test.packing_corrections c where mes2_test.has_permission('pakowanie.corrections.view')),'[]'::jsonb),
 'config',coalesce((select config from mes2_test.packing_settings where id=1 and (mes2_test.has_permission('pakowanie.config.view') or mes2_test.has_permission('pakowanie.config.manage') or mes2_test.has_permission('pakowanie.entry.add'))),'{}'::jsonb),
 'log',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'ts',extract(epoch from a.created_at)*1000,'role',a.actor,'action',a.action) order by a.created_at desc) from (select * from mes2_test.packing_audit order by created_at desc limit 1000) a where mes2_test.has_permission('pakowanie.log.view')),'[]'::jsonb)
 ) into result;return result;
end $$;


ALTER FUNCTION "public"."mes2_test_packing_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_planned_cards"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.has_permission('module.karta.access') then raise exception 'Brak dostępu do Karty pracy' using errcode='42501';end if;
 return coalesce((select jsonb_agg(payload||jsonb_build_object('number',number) order by updated_at desc) from mes2_test.planned_cards),'[]'::jsonb);
end $$;


ALTER FUNCTION "public"."mes2_test_planned_cards"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_ppwr_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare stamp timestamptz;
begin
 if auth.uid() is null or not mes2_test.has_permission('module.ppwr.access') or not mes2_test.has_permission('ppwr.document.edit') then raise exception 'Brak prawa edycji PPWR' using errcode='42501';end if;
 if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_typeof(p_payload->'archive') is distinct from 'array' or jsonb_typeof(p_payload->'components') is distinct from 'array' then raise exception 'Nieprawidłowy dokument PPWR' using errcode='22023';end if;
 perform pg_advisory_xact_lock(734052022);
 select updated_at into stamp from mes2_test.ppwr_state where id=1;
 if stamp is distinct from p_expected then raise exception 'PPWR zmieniono na innym urządzeniu. Pobierz kopię zmian i wczytaj bazę.' using errcode='40001';end if;
 insert into mes2_test.ppwr_state values(1,p_payload,clock_timestamp(),auth.uid())
 on conflict(id) do update set payload=excluded.payload,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
 return public.mes2_test_ppwr_snapshot();
end $$;


ALTER FUNCTION "public"."mes2_test_ppwr_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_ppwr_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.has_permission('module.ppwr.access') then raise exception 'Brak dostępu do PPWR' using errcode='42501';end if;
 return coalesce((select jsonb_build_object('payload',payload,'updated_at',updated_at) from mes2_test.ppwr_state where id=1),jsonb_build_object('payload',null,'updated_at',null));
end $$;


ALTER FUNCTION "public"."mes2_test_ppwr_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_production_revision"("p_stage" "text") RETURNS bigint
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare v bigint;
begin
 if p_stage is null or p_stage not in ('bobina','pakowanie','klejenie') then raise exception 'Nieprawidłowy etap' using errcode='42501';end if;
 if not mes2_test.has_permission('module.'||p_stage||'.access') then raise exception 'Brak dostępu' using errcode='42501';end if;
 select last_value into v from mes2_test.production_revision;
 return v;
end $$;


ALTER FUNCTION "public"."mes2_test_production_revision"("p_stage" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_publish_card"("p_number" "text", "p_payload" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if auth.uid() is null or not mes2_test.has_permission('module.zamowienia.access') or not mes2_test.has_permission('zamowienia.document.edit') then raise exception 'Brak prawa przekazania karty' using errcode='42501';end if;
 if length(trim(coalesce(p_number,''))) not between 1 and 160 or jsonb_typeof(p_payload->'items') is distinct from 'array' or jsonb_array_length(p_payload->'items')=0 then raise exception 'Nieprawidłowa karta';end if;
 insert into mes2_test.planned_cards(number,payload,updated_by) values(p_number,p_payload,auth.uid())
 on conflict(number) do update set payload=excluded.payload,updated_at=clock_timestamp(),updated_by=excluded.updated_by;
end $$;


ALTER FUNCTION "public"."mes2_test_publish_card"("p_number" "text", "p_payload" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_bobina_config"("p_config" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('bobina.config') then raise exception 'Brak uprawnienia do konfiguracji Bobiny' using errcode='42501';end if;
 if jsonb_typeof(p_config)<>'object' or octet_length(p_config::text)>32768 or jsonb_typeof(coalesce(p_config->'machines','[]'::jsonb))<>'array' then raise exception 'Nieprawidłowa konfiguracja Bobiny';end if;
 if jsonb_array_length(coalesce(p_config->'machines','[]'::jsonb))>100 or exists(select 1 from jsonb_array_elements(coalesce(p_config->'machines','[]'::jsonb)) x where jsonb_typeof(x)<>'string' or length(trim(x#>>'{}')) not between 1 and 100) then raise exception 'Nieprawidłowa lista maszyn';end if;
 if coalesce(p_config->>'shift','1') not in ('1','2','3') then raise exception 'Nieprawidłowy numer zmiany';end if;
 insert into mes2_test.bobina_settings(id,config,updated_at,updated_by) values(1,p_config,now(),auth.uid())
 on conflict(id) do update set config=excluded.config,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
end $$;


ALTER FUNCTION "public"."mes2_test_save_bobina_config"("p_config" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_bobina_plan"("p_plan" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('bobina.plan.manage') then raise exception 'Brak uprawnienia do edycji planu Bobiny' using errcode='42501';end if;
 if jsonb_typeof(p_plan)<>'object' or octet_length(p_plan::text)>65536 or (select count(*) from jsonb_each(p_plan))>100 then raise exception 'Nieprawidłowa kolejka Bobiny';end if;
 if exists(select 1 from jsonb_each(p_plan) e where jsonb_typeof(e.value)<>'array' or jsonb_array_length(case when jsonb_typeof(e.value)='array' then e.value else '[]'::jsonb end)>1000 or exists(select 1 from jsonb_array_elements_text(case when jsonb_typeof(e.value)='array' then e.value else '[]'::jsonb end) as q(order_id) where not exists(select 1 from mes2_test.bobina_orders o where o.id::text=q.order_id and not o.closed)) or (select count(*) from jsonb_array_elements_text(case when jsonb_typeof(e.value)='array' then e.value else '[]'::jsonb end))<>(select count(distinct q.order_id) from jsonb_array_elements_text(case when jsonb_typeof(e.value)='array' then e.value else '[]'::jsonb end) as q(order_id))) then raise exception 'Kolejka zawiera nieprawidłowe, zamknięte lub powtórzone zlecenie';end if;
 insert into mes2_test.bobina_settings(id,plan,updated_at,updated_by) values(1,p_plan,now(),auth.uid())
 on conflict(id) do update set plan=excluded.plan,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
end $$;


ALTER FUNCTION "public"."mes2_test_save_bobina_plan"("p_plan" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_schedule"("p_payload" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
  if not mes2_test.has_permission('harmonogram.plan.edit') then raise exception 'Brak uprawnienia do edycji planu' using errcode='42501'; end if;
  if jsonb_typeof(p_payload)<>'object' or jsonb_typeof(p_payload->'employees')<>'array' or jsonb_typeof(p_payload->'assignments')<>'array' then
    raise exception 'Nieprawidłowy format harmonogramu' using errcode='22023';
  end if;
  insert into mes2_test.schedule_state(id,payload,updated_at,updated_by) values(1,p_payload,now(),auth.uid())
  on conflict(id) do update set payload=excluded.payload,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
end;
$$;


ALTER FUNCTION "public"."mes2_test_save_schedule"("p_payload" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_schedule_checked"("p_payload" "jsonb", "p_expected" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_payload jsonb; old_time timestamptz; stamp timestamptz; clean jsonb;
begin
 if not mes2_test.has_permission('module.harmonogram.access') or not mes2_test.has_permission('harmonogram.plan.view') then
  raise exception 'Brak dostępu do planu produkcji' using errcode='42501';
 end if;
 if jsonb_typeof(p_payload) is distinct from 'object' or jsonb_typeof(p_payload->'employees') is distinct from 'array'
  or jsonb_typeof(p_payload->'assignments') is distinct from 'array' then
  raise exception 'Nieprawidłowy format planu' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(734052018);
 select payload,updated_at into old_payload,old_time from mes2_test.schedule_state where id=1 for update;
 if old_time is distinct from p_expected then raise exception 'Plan został zmieniony przez inną osobę. Odśwież dane i ponów zmianę.' using errcode='40001'; end if;
 old_payload:=coalesce(old_payload,'{"employees":[],"assignments":[],"workSaturday":false}'::jsonb);
 if (p_payload->'assignments' is distinct from old_payload->'assignments' or coalesce(p_payload->'workSaturday','false'::jsonb) is distinct from coalesce(old_payload->'workSaturday','false'::jsonb))
  and not mes2_test.has_permission('harmonogram.plan.edit') then raise exception 'Brak prawa edycji planu' using errcode='42501'; end if;
 if p_payload->'employees' is distinct from old_payload->'employees' and not mes2_test.has_permission('harmonogram.people.manage') then
  raise exception 'Brak prawa zarządzania pracownikami' using errcode='42501';
 end if;
 if not mes2_test.has_permission('harmonogram.plan.edit') and not mes2_test.has_permission('harmonogram.people.manage') then
  raise exception 'Brak prawa zapisu planu' using errcode='42501';
 end if;
 clean:=jsonb_build_object('format','emburn-mes-2-demo-harmonogram','version',1,'employees',p_payload->'employees',
  'assignments',p_payload->'assignments','workSaturday',coalesce(p_payload->'workSaturday','false'::jsonb));
 stamp:=clock_timestamp();
 insert into mes2_test.schedule_state(id,payload,updated_at,updated_by) values(1,clean,stamp,auth.uid())
 on conflict(id) do update set payload=excluded.payload,updated_at=excluded.updated_at,updated_by=excluded.updated_by;
 return public.mes2_test_schedule_snapshot();
end $$;


ALTER FUNCTION "public"."mes2_test_save_schedule_checked"("p_payload" "jsonb", "p_expected" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_shift"("p_day" "date", "p_shift" smallint, "p_machine" "text", "p_hours" numeric, "p_confirmed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare r mes2_test.bobina_shifts%rowtype; newrow mes2_test.bobina_shifts%rowtype; privileged boolean;
begin
 if not mes2_test.has_permission('bobina.shift.add') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_day is null or p_day>current_date or p_shift not between 1 and 3 or p_hours is null or p_hours<=0 or p_hours>24 or length(trim(coalesce(p_machine,''))) not between 1 and 100 then raise exception 'Nieprawidłowe dane zmiany';end if;
 privileged:=mes2_test.has_permission('bobina.shift.read_all');
 if not privileged and (((p_day+case p_shift when 1 then interval '14 hours' when 2 then interval '22 hours' else interval '30 hours' end) at time zone 'Europe/Warsaw')+interval '24 hours'<now() or coalesce(p_confirmed,false)) then raise exception 'Minął termin edycji lub brak uprawnień';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_day::text||':'||p_shift::text||':'||trim(p_machine),73460));
 select * into r from mes2_test.bobina_shifts where day=p_day and shift=p_shift and machine=trim(p_machine)
  and (privileged or employee_id=auth.uid()) order by created_at desc,id desc limit 1 for update;
 if found then
  update mes2_test.bobina_shifts set hours=p_hours,confirmed=coalesce(p_confirmed,false) where id=r.id returning * into newrow;
 else
  insert into mes2_test.bobina_shifts(employee_id,day,shift,machine,hours,confirmed)
  values(auth.uid(),p_day,p_shift,trim(p_machine),p_hours,coalesce(p_confirmed,false)) returning * into newrow;
 end if;
 insert into mes2_test.shift_audit(actor,shift_id,before_data,after_data) values(auth.uid(),newrow.id,case when r.id is null then null else to_jsonb(r) end,to_jsonb(newrow));
end $$;


ALTER FUNCTION "public"."mes2_test_save_shift"("p_day" "date", "p_shift" smallint, "p_machine" "text", "p_hours" numeric, "p_confirmed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_save_stock"("p_paper" "text", "p_capacity" numeric, "p_quantity" integer, "p_operation" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare previous mes2_test.bobina_stock%rowtype; qty bigint; used bigint;
begin
 if not mes2_test.has_permission('bobina.stock') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if length(trim(coalesce(p_paper,''))) not between 1 and 100 or p_capacity is null or p_capacity<=0 or p_quantity is null or p_quantity<0 or p_operation not in ('count','delivery') then raise exception 'Nieprawidłowe dane magazynu';end if;
 perform pg_advisory_xact_lock(hashtextextended(trim(p_paper)||':'||p_capacity::text,73461));
 select * into previous from mes2_test.bobina_stock where paper=trim(p_paper) and capacity=p_capacity order by created_at desc,id desc limit 1;
 if p_operation='delivery' then
  if previous.id is null or p_quantity=0 then raise exception 'Dostawa wymaga wcześniejszego stanu i dodatniej ilości';end if;
  select count(*) into used from (
   select order_id,lower(trim(bobbin)),capacity,roll_length,paper,min(created_at) first_at
   from mes2_test.bobina_entries where paper=trim(p_paper) and capacity=p_capacity and coalesce(trim(bobbin),'')<>''
   group by order_id,lower(trim(bobbin)),capacity,roll_length,paper
  ) t where first_at>previous.created_at;
  qty:=previous.quantity-used+p_quantity;
 else qty:=p_quantity;end if;
 if qty<0 or qty>2147483647 then raise exception 'Nieprawidłowy wynik stanu';end if;
 insert into mes2_test.bobina_stock(paper,capacity,quantity,created_by) values(trim(p_paper),p_capacity,qty::integer,auth.uid());
end $$;


ALTER FUNCTION "public"."mes2_test_save_stock"("p_paper" "text", "p_capacity" numeric, "p_quantity" integer, "p_operation" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_schedule_snapshot"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
begin
 if not mes2_test.has_permission('module.harmonogram.access') or not mes2_test.has_permission('harmonogram.plan.view') then
  raise exception 'Brak dostępu do planu produkcji' using errcode='42501';
 end if;
 return coalesce((select jsonb_build_object('payload',s.payload,'updated_at',s.updated_at,
  'updated_by',coalesce((select u.email from auth.users u where u.id=s.updated_by),'—'))
  from mes2_test.schedule_state s where s.id=1),
  jsonb_build_object('payload',jsonb_build_object('format','emburn-mes-2-demo-harmonogram','version',1,'employees','[]'::jsonb,'assignments','[]'::jsonb,'workSaturday',false),'updated_at',null,'updated_by','—'));
end $$;


ALTER FUNCTION "public"."mes2_test_schedule_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_update_entry"("p_id" "uuid", "p_produced" integer, "p_waste" integer, "p_done" boolean, "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare old_row mes2_test.bobina_entries%rowtype; expected bigint; other_total bigint; next_done boolean; next_waste integer; next_remaining numeric; order_total bigint;
begin
 if not mes2_test.has_permission('bobina.entry.edit') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_reason is null or length(trim(p_reason)) not between 1 and 500 or p_produced is null or p_produced<0 or p_waste is null or p_waste<0 or p_done is null then raise exception 'Nieprawidłowe dane korekty wpisu';end if;
 select * into old_row from mes2_test.bobina_entries where id=p_id;
 if not found then raise exception 'Nie znaleziono wpisu';end if;
 perform pg_advisory_xact_lock(hashtextextended(old_row.order_id::text,73459));
 select * into old_row from mes2_test.bobina_entries where id=p_id for update;
 if not found then raise exception 'Nie znaleziono wpisu';end if;
 next_done:=p_done;next_waste:=case when p_done then p_waste else 0 end;next_remaining:=old_row.remaining;
 if old_row.capacity>0 and old_row.roll_length>0 then
  expected:=floor(old_row.capacity/old_row.roll_length);
  select coalesce(sum(produced),0) into other_total from mes2_test.bobina_entries
   where order_id=old_row.order_id and id<>p_id and coalesce(old_row.bobbin,'')<>'' and bobbin=old_row.bobbin;
  if other_total+p_produced>expected then raise exception 'Produkcja przekracza pojemność bobiny';end if;
  if next_waste>expected-other_total-p_produced then raise exception 'Odpad przekracza pozostałą pojemność bobiny';end if;
  if other_total+p_produced=expected then next_done:=true;end if;
  if next_done and next_waste=0 then next_waste:=expected-other_total-p_produced;end if;
  next_remaining:=case when next_done then 0 else greatest(expected-other_total-p_produced,0)*old_row.roll_length end;
 end if;
 select coalesce(sum(produced),0)-old_row.produced+p_produced+coalesce((select sum(delta) from mes2_test.bobina_corrections where order_id=old_row.order_id),0)
 into order_total from mes2_test.bobina_entries where order_id=old_row.order_id;
 if order_total<0 then raise exception 'Korekta spowodowałaby ujemny stan zlecenia';end if;
 update mes2_test.bobina_entries set produced=p_produced,waste=next_waste,done=next_done,remaining=next_remaining where id=p_id;
 insert into mes2_test.entry_audit(actor,entry_id,action,reason,before_data,after_data)
 values(auth.uid(),p_id,'update',trim(p_reason),to_jsonb(old_row),(select to_jsonb(e) from mes2_test.bobina_entries e where e.id=p_id));
 perform mes2_test.refresh_bobina_history(old_row.order_id,old_row.bobbin,trim(p_reason));
end $$;


ALTER FUNCTION "public"."mes2_test_update_entry"("p_id" "uuid", "p_produced" integer, "p_waste" integer, "p_done" boolean, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_update_order"("p_id" "uuid", "p_name" "text", "p_target" integer, "p_due" "date", "p_closed" boolean, "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare previous mes2_test.bobina_orders%rowtype;
begin
 if not mes2_test.has_permission('bobina.order.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_id is null or p_name is null or length(trim(p_name)) not between 1 and 100 or p_target is null or p_target<1 or p_closed is null or p_reason is null or length(trim(p_reason)) not between 1 and 500 then raise exception 'Sprawdź nazwę, ilość, status zlecenia i powód zmiany';end if;
 select * into previous from mes2_test.bobina_orders where id=p_id for update;if not found or previous.deleted_at is not null then raise exception 'Nie znaleziono aktywnego zlecenia';end if;
 perform pg_advisory_xact_lock(617268421);
 if lower(trim(previous.name))<>lower(trim(p_name)) and exists(select 1 from mes2_test.bobina_orders where id<>p_id and deleted_at is null and lower(trim(name))=lower(trim(p_name))) then raise exception 'Zlecenie o tej nazwie już istnieje';end if;
 if p_closed and not previous.closed and exists(select 1 from (select distinct on(e.bobbin) e.bobbin,e.done from mes2_test.bobina_entries e where e.order_id=p_id and e.bobbin<>'' order by e.bobbin,e.day desc,e.done desc,e.created_at desc,e.id desc) active_rolls where not active_rolls.done) then raise exception 'Najpierw zakończ otwarte bobiny tego zlecenia';end if;
 update mes2_test.bobina_orders set name=trim(p_name),target=p_target,due=p_due,closed=p_closed where id=p_id;
 insert into mes2_test.order_audit(actor,order_id,reason,before_data,after_data) values(auth.uid(),p_id,trim(p_reason),to_jsonb(previous),(select to_jsonb(o) from mes2_test.bobina_orders o where o.id=p_id));
end $$;


ALTER FUNCTION "public"."mes2_test_update_order"("p_id" "uuid", "p_name" "text", "p_target" integer, "p_due" "date", "p_closed" boolean, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."mes2_test_update_order_material"("p_id" "uuid", "p_paper" "text", "p_capacity" numeric, "p_length" numeric, "p_closed" boolean, "p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'mes2_test'
    AS $$
declare previous mes2_test.bobina_orders%rowtype;
begin
 if not mes2_test.has_permission('bobina.order.manage') then raise exception 'Brak uprawnień' using errcode='42501';end if;
 if p_capacity is null or p_length is null or p_capacity<0 or p_length<0 or (p_capacity>0 and p_length>p_capacity) then raise exception 'Sprawdź pojemność i długość';end if;
 select * into previous from mes2_test.bobina_orders where id=p_id for update;
 if not found or previous.deleted_at is not null then raise exception 'Nie znaleziono aktywnego zlecenia';end if;
 perform public.mes2_test_update_order(p_id,previous.name,previous.target,previous.due,p_closed,p_reason);
 update mes2_test.bobina_orders set paper=coalesce(trim(p_paper),''),capacity=p_capacity,roll_length=p_length where id=p_id;
 insert into mes2_test.order_audit(actor,order_id,reason,before_data,after_data)
 values(auth.uid(),p_id,trim(p_reason),(select to_jsonb(previous)),(select to_jsonb(o) from mes2_test.bobina_orders o where o.id=p_id));
end $$;


ALTER FUNCTION "public"."mes2_test_update_order_material"("p_id" "uuid", "p_paper" "text", "p_capacity" numeric, "p_length" numeric, "p_closed" boolean, "p_reason" "text") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "mes2_test"."access_audit" (
    "id" bigint NOT NULL,
    "actor" "uuid" NOT NULL,
    "target" "uuid" NOT NULL,
    "old_role" "text",
    "new_role" "text",
    "old_active" boolean,
    "new_active" boolean,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."access_audit" OWNER TO "postgres";


ALTER TABLE "mes2_test"."access_audit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "mes2_test"."access_audit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "mes2_test"."account_identities" (
    "user_id" "uuid" NOT NULL
);


ALTER TABLE "mes2_test"."account_identities" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."atm_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "info" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."atm_audit" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."atm_records" (
    "kind" "text" NOT NULL,
    "id" "text" NOT NULL,
    "actor" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "atm_records_kind_check" CHECK (("kind" = ANY (ARRAY['entry'::"text", 'co'::"text"])))
);


ALTER TABLE "mes2_test"."atm_records" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."atm_settings" (
    "id" integer NOT NULL,
    "config" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    CONSTRAINT "atm_settings_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."atm_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_corrections" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_id" "uuid" NOT NULL,
    "delta" integer NOT NULL,
    "reason" "text" NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "transfer_id" "uuid",
    "note" "text",
    "system_count" bigint,
    "actual_count" bigint,
    CONSTRAINT "bobina_corrections_delta_check" CHECK (("delta" <> 0)),
    CONSTRAINT "bobina_corrections_reason_check" CHECK (("length"(TRIM(BOTH FROM "reason")) > 0))
);


ALTER TABLE "mes2_test"."bobina_corrections" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_entries" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_id" "uuid" NOT NULL,
    "employee_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "day" "date" NOT NULL,
    "machine" "text" NOT NULL,
    "shift" smallint NOT NULL,
    "produced" integer NOT NULL,
    "downtime_minutes" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "paper" "text" DEFAULT ''::"text" NOT NULL,
    "capacity" numeric DEFAULT 0 NOT NULL,
    "roll_length" numeric DEFAULT 0 NOT NULL,
    "bobbin" "text" DEFAULT ''::"text" NOT NULL,
    "remaining" numeric DEFAULT 0 NOT NULL,
    "done" boolean DEFAULT false NOT NULL,
    "waste" integer DEFAULT 0 NOT NULL,
    "waste_reason" "text" DEFAULT ''::"text" NOT NULL,
    "down_reason" "text" DEFAULT ''::"text" NOT NULL,
    "notes" "text" DEFAULT ''::"text" NOT NULL,
    CONSTRAINT "bobina_entries_capacity_check" CHECK (("capacity" >= (0)::numeric)),
    CONSTRAINT "bobina_entries_downtime_minutes_check" CHECK (("downtime_minutes" >= 0)),
    CONSTRAINT "bobina_entries_produced_check" CHECK (("produced" >= 0)),
    CONSTRAINT "bobina_entries_remaining_check" CHECK (("remaining" >= (0)::numeric)),
    CONSTRAINT "bobina_entries_roll_length_check" CHECK (("roll_length" >= (0)::numeric)),
    CONSTRAINT "bobina_entries_shift_check" CHECK ((("shift" >= 1) AND ("shift" <= 3))),
    CONSTRAINT "bobina_entries_waste_check" CHECK (("waste" >= 0))
);


ALTER TABLE "mes2_test"."bobina_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_import_sources" (
    "source_key" "text" NOT NULL,
    "source_kind" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "imported_by" "uuid" NOT NULL,
    "target_id" "uuid",
    CONSTRAINT "bobina_import_sources_source_kind_check" CHECK (("source_kind" = ANY (ARRAY['entry'::"text", 'correction'::"text", 'shift'::"text"])))
);


ALTER TABLE "mes2_test"."bobina_import_sources" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_orders" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "target" integer NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "paper" "text" DEFAULT ''::"text" NOT NULL,
    "capacity" numeric DEFAULT 0 NOT NULL,
    "roll_length" numeric DEFAULT 0 NOT NULL,
    "closed" boolean DEFAULT false NOT NULL,
    "due" "date",
    "deleted_at" timestamp with time zone,
    CONSTRAINT "bobina_orders_capacity_check" CHECK (("capacity" >= (0)::numeric)),
    CONSTRAINT "bobina_orders_roll_length_check" CHECK (("roll_length" >= (0)::numeric)),
    CONSTRAINT "bobina_orders_target_check" CHECK (("target" > 0))
);


ALTER TABLE "mes2_test"."bobina_orders" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_settings" (
    "id" smallint DEFAULT 1 NOT NULL,
    "config" "jsonb" DEFAULT '{"shift": "1", "machines": []}'::"jsonb" NOT NULL,
    "plan" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid",
    CONSTRAINT "bobina_settings_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."bobina_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_shifts" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "employee_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "day" "date" NOT NULL,
    "shift" smallint NOT NULL,
    "machine" "text" NOT NULL,
    "hours" numeric NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "confirmed" boolean DEFAULT false NOT NULL,
    CONSTRAINT "bobina_shifts_hours_check" CHECK ((("hours" > (0)::numeric) AND ("hours" <= (24)::numeric))),
    CONSTRAINT "bobina_shifts_shift_check" CHECK ((("shift" >= 1) AND ("shift" <= 3)))
);


ALTER TABLE "mes2_test"."bobina_shifts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."bobina_stock" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "paper" "text" NOT NULL,
    "capacity" numeric NOT NULL,
    "quantity" integer NOT NULL,
    "created_by" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "bobina_stock_capacity_check" CHECK (("capacity" > (0)::numeric)),
    CONSTRAINT "bobina_stock_quantity_check" CHECK (("quantity" >= 0))
);


ALTER TABLE "mes2_test"."bobina_stock" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."card_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "entry" "jsonb",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."card_audit" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."card_entries" (
    "id" "text" NOT NULL,
    "owner_id" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."card_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."card_settings" (
    "id" integer NOT NULL,
    "config" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    CONSTRAINT "card_settings_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."card_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."client_companies" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid",
    CONSTRAINT "client_companies_name_check" CHECK ((("length"(TRIM(BOTH FROM "name")) >= 2) AND ("length"(TRIM(BOTH FROM "name")) <= 180)))
);


ALTER TABLE "mes2_test"."client_companies" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."correction_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "reason" "text" NOT NULL,
    "details" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."correction_audit" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."document_module_drafts" (
    "module" "text" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL,
    CONSTRAINT "document_module_drafts_module_check" CHECK (("module" = ANY (ARRAY['zamowienia'::"text", 'tds'::"text"])))
);


ALTER TABLE "mes2_test"."document_module_drafts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."document_module_shared" (
    "module" "text" NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL,
    CONSTRAINT "document_module_shared_module_check" CHECK (("module" = ANY (ARRAY['zamowienia'::"text", 'tds'::"text"])))
);


ALTER TABLE "mes2_test"."document_module_shared" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."entry_audit" (
    "id" bigint NOT NULL,
    "actor" "uuid" NOT NULL,
    "entry_id" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "reason" "text" NOT NULL,
    "before_data" "jsonb" NOT NULL,
    "after_data" "jsonb",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "entry_audit_action_check" CHECK (("action" = ANY (ARRAY['update'::"text", 'delete'::"text"]))),
    CONSTRAINT "entry_audit_reason_check" CHECK ((("length"(TRIM(BOTH FROM "reason")) >= 1) AND ("length"(TRIM(BOTH FROM "reason")) <= 500)))
);


ALTER TABLE "mes2_test"."entry_audit" OWNER TO "postgres";


ALTER TABLE "mes2_test"."entry_audit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "mes2_test"."entry_audit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "mes2_test"."glue_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."glue_audit" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."glue_corrections" (
    "id" "uuid" NOT NULL,
    "order_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."glue_corrections" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."glue_entries" (
    "id" "uuid" NOT NULL,
    "order_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."glue_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."glue_settings" (
    "id" integer NOT NULL,
    "config" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    CONSTRAINT "glue_settings_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."glue_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."hall_inventory" (
    "order_id" "uuid" NOT NULL,
    "stage" "text" NOT NULL,
    "quantity" integer NOT NULL,
    "counted_by" "uuid" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "hall_inventory_quantity_check" CHECK (("quantity" >= 0)),
    CONSTRAINT "hall_inventory_stage_check" CHECK (("stage" = ANY (ARRAY['wip1'::"text", 'wip2'::"text"])))
);


ALTER TABLE "mes2_test"."hall_inventory" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."member_permissions" (
    "user_id" "uuid" NOT NULL,
    "permission_key" "text" NOT NULL,
    "allowed" boolean NOT NULL,
    "updated_by" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."member_permissions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."members" (
    "user_id" "uuid" NOT NULL,
    "role" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    CONSTRAINT "members_role_check" CHECK (("role" = ANY (ARRAY['operator'::"text", 'owner'::"text", 'admin'::"text"])))
);


ALTER TABLE "mes2_test"."members" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."office_schedule_state" (
    "id" smallint NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL,
    "updated_by" "uuid",
    CONSTRAINT "office_schedule_state_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."office_schedule_state" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."order_audit" (
    "id" bigint NOT NULL,
    "actor" "uuid" NOT NULL,
    "order_id" "uuid" NOT NULL,
    "reason" "text" NOT NULL,
    "before_data" "jsonb" NOT NULL,
    "after_data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "order_audit_reason_check" CHECK (("length"(TRIM(BOTH FROM "reason")) > 0))
);


ALTER TABLE "mes2_test"."order_audit" OWNER TO "postgres";


ALTER TABLE "mes2_test"."order_audit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "mes2_test"."order_audit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "mes2_test"."packing_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."packing_audit" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."packing_corrections" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."packing_corrections" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."packing_entries" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "order_id" "uuid" NOT NULL,
    "employee_id" "uuid" NOT NULL,
    "data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."packing_entries" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."packing_list_drafts" (
    "user_id" "uuid" NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL
);


ALTER TABLE "mes2_test"."packing_list_drafts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."packing_list_shared" (
    "id" smallint NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL,
    "updated_by" "uuid",
    CONSTRAINT "packing_list_shared_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."packing_list_shared" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."packing_settings" (
    "id" integer NOT NULL,
    "config" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    CONSTRAINT "packing_settings_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."packing_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."permission_audit" (
    "id" bigint NOT NULL,
    "actor" "uuid",
    "target" "uuid",
    "permission_key" "text",
    "action" "text" NOT NULL,
    "old_allowed" boolean,
    "new_allowed" boolean,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "permission_audit_action_check" CHECK (("action" = ANY (ARRAY['set'::"text", 'reset'::"text", 'role_reset'::"text"])))
);


ALTER TABLE "mes2_test"."permission_audit" OWNER TO "postgres";


ALTER TABLE "mes2_test"."permission_audit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "mes2_test"."permission_audit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "mes2_test"."permission_catalog" (
    "permission_key" "text" NOT NULL,
    "module_key" "text" NOT NULL,
    "section" "text" NOT NULL,
    "title" "text" NOT NULL,
    "description" "text" DEFAULT ''::"text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL
);


ALTER TABLE "mes2_test"."permission_catalog" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."planned_cards" (
    "number" "text" NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid" NOT NULL
);


ALTER TABLE "mes2_test"."planned_cards" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_accounts" (
    "user_id" "uuid" NOT NULL,
    "company_id" "uuid" NOT NULL,
    "contact_name" "text" DEFAULT ''::"text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid"
);


ALTER TABLE "mes2_test"."portal_accounts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_documents" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "company_id" "uuid",
    "title" "text" NOT NULL,
    "category" "text" DEFAULT 'Dokument'::"text" NOT NULL,
    "storage_path" "text" NOT NULL,
    "published" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid" NOT NULL,
    CONSTRAINT "portal_documents_title_check" CHECK ((("length"(TRIM(BOTH FROM "title")) >= 1) AND ("length"(TRIM(BOTH FROM "title")) <= 200)))
);


ALTER TABLE "mes2_test"."portal_documents" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_nas_files" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "company_id" "uuid" NOT NULL,
    "direction" "text" NOT NULL,
    "source_key" "text" NOT NULL,
    "sha256" "text" DEFAULT ''::"text" NOT NULL,
    "size_bytes" bigint DEFAULT 0 NOT NULL,
    "status" "text" NOT NULL,
    "error" "text" DEFAULT ''::"text" NOT NULL,
    "next_attempt_at" timestamp with time zone,
    "project_id" "uuid",
    "document_id" "uuid",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "portal_nas_files_direction_check" CHECK (("direction" = ANY (ARRAY['to_nas'::"text", 'to_portal'::"text"]))),
    CONSTRAINT "portal_nas_files_size_bytes_check" CHECK (("size_bytes" >= 0)),
    CONSTRAINT "portal_nas_files_source_key_check" CHECK ((("length"("source_key") >= 1) AND ("length"("source_key") <= 600))),
    CONSTRAINT "portal_nas_files_status_check" CHECK (("status" = ANY (ARRAY['Oczekuje'::"text", 'Przesyłanie'::"text", 'Zsynchronizowany'::"text", 'Błąd'::"text", 'Pominięty'::"text"])))
);


ALTER TABLE "mes2_test"."portal_nas_files" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_nas_settings" (
    "company_id" "uuid" NOT NULL,
    "folder" "text" NOT NULL,
    "client_to_nas" boolean DEFAULT false NOT NULL,
    "nas_to_client" boolean DEFAULT false NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid" NOT NULL,
    CONSTRAINT "portal_nas_settings_folder_check" CHECK (((("length"("folder") >= 1) AND ("length"("folder") <= 300)) AND ("folder" !~ '(^/|/$|//|\\|(^|/)\.\.?(/|$))'::"text")))
);


ALTER TABLE "mes2_test"."portal_nas_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_nas_tokens" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "token_hash" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid" NOT NULL,
    "last_seen_at" timestamp with time zone,
    CONSTRAINT "portal_nas_tokens_name_check" CHECK ((("length"(TRIM(BOTH FROM "name")) >= 1) AND ("length"(TRIM(BOTH FROM "name")) <= 100))),
    CONSTRAINT "portal_nas_tokens_token_hash_check" CHECK (("token_hash" ~ '^[0-9a-f]{64}$'::"text"))
);


ALTER TABLE "mes2_test"."portal_nas_tokens" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."portal_projects" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "company_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "title" "text" NOT NULL,
    "notes" "text" DEFAULT ''::"text" NOT NULL,
    "storage_path" "text" NOT NULL,
    "status" "text" DEFAULT 'Nowy'::"text" NOT NULL,
    "admin_note" "text" DEFAULT ''::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "portal_projects_status_check" CHECK (("status" = ANY (ARRAY['Nowy'::"text", 'W trakcie'::"text", 'Wymaga uwag'::"text", 'Zatwierdzony'::"text"]))),
    CONSTRAINT "portal_projects_title_check" CHECK ((("length"(TRIM(BOTH FROM "title")) >= 1) AND ("length"(TRIM(BOTH FROM "title")) <= 200)))
);


ALTER TABLE "mes2_test"."portal_projects" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."ppwr_state" (
    "id" smallint NOT NULL,
    "payload" "jsonb" NOT NULL,
    "updated_at" timestamp with time zone NOT NULL,
    "updated_by" "uuid",
    CONSTRAINT "ppwr_state_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."ppwr_state" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."production_backups" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "payload" "jsonb" NOT NULL
);


ALTER TABLE "mes2_test"."production_backups" OWNER TO "postgres";


CREATE SEQUENCE IF NOT EXISTS "mes2_test"."production_revision"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE "mes2_test"."production_revision" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."role_permission_audit" (
    "id" bigint NOT NULL,
    "actor" "uuid",
    "role" "text" NOT NULL,
    "permission_key" "text" NOT NULL,
    "old_allowed" boolean,
    "new_allowed" boolean NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "role_permission_audit_role_check" CHECK (("role" = ANY (ARRAY['operator'::"text", 'owner'::"text"])))
);


ALTER TABLE "mes2_test"."role_permission_audit" OWNER TO "postgres";


ALTER TABLE "mes2_test"."role_permission_audit" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "mes2_test"."role_permission_audit_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "mes2_test"."role_permissions" (
    "role" "text" NOT NULL,
    "permission_key" "text" NOT NULL,
    "allowed" boolean DEFAULT true NOT NULL,
    CONSTRAINT "role_permissions_role_check" CHECK (("role" = ANY (ARRAY['operator'::"text", 'owner'::"text", 'admin'::"text"])))
);


ALTER TABLE "mes2_test"."role_permissions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."schedule_inbox" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "recipient" "uuid" NOT NULL,
    "message" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "read_at" timestamp with time zone
);


ALTER TABLE "mes2_test"."schedule_inbox" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."schedule_state" (
    "id" smallint DEFAULT 1 NOT NULL,
    "payload" "jsonb" DEFAULT '{"format": "emburn-mes-2-demo-harmonogram", "version": 1, "employees": [], "assignments": []}'::"jsonb" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid",
    CONSTRAINT "schedule_state_id_check" CHECK (("id" = 1))
);


ALTER TABLE "mes2_test"."schedule_state" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "mes2_test"."shift_audit" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "actor" "uuid" NOT NULL,
    "shift_id" "uuid" NOT NULL,
    "before_data" "jsonb",
    "after_data" "jsonb" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "mes2_test"."shift_audit" OWNER TO "postgres";


ALTER TABLE ONLY "mes2_test"."access_audit"
    ADD CONSTRAINT "access_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."account_identities"
    ADD CONSTRAINT "account_identities_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "mes2_test"."atm_audit"
    ADD CONSTRAINT "atm_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."atm_records"
    ADD CONSTRAINT "atm_records_pkey" PRIMARY KEY ("kind", "id");



ALTER TABLE ONLY "mes2_test"."atm_settings"
    ADD CONSTRAINT "atm_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_corrections"
    ADD CONSTRAINT "bobina_corrections_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_entries"
    ADD CONSTRAINT "bobina_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_import_sources"
    ADD CONSTRAINT "bobina_import_sources_pkey" PRIMARY KEY ("source_key");



ALTER TABLE ONLY "mes2_test"."bobina_orders"
    ADD CONSTRAINT "bobina_orders_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_settings"
    ADD CONSTRAINT "bobina_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_shifts"
    ADD CONSTRAINT "bobina_shifts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."bobina_stock"
    ADD CONSTRAINT "bobina_stock_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."card_audit"
    ADD CONSTRAINT "card_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."card_entries"
    ADD CONSTRAINT "card_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."card_settings"
    ADD CONSTRAINT "card_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."client_companies"
    ADD CONSTRAINT "client_companies_name_key" UNIQUE ("name");



ALTER TABLE ONLY "mes2_test"."client_companies"
    ADD CONSTRAINT "client_companies_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."correction_audit"
    ADD CONSTRAINT "correction_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."document_module_drafts"
    ADD CONSTRAINT "document_module_drafts_pkey" PRIMARY KEY ("module", "user_id");



ALTER TABLE ONLY "mes2_test"."document_module_shared"
    ADD CONSTRAINT "document_module_shared_pkey" PRIMARY KEY ("module");



ALTER TABLE ONLY "mes2_test"."entry_audit"
    ADD CONSTRAINT "entry_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."glue_audit"
    ADD CONSTRAINT "glue_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."glue_corrections"
    ADD CONSTRAINT "glue_corrections_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."glue_entries"
    ADD CONSTRAINT "glue_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."glue_settings"
    ADD CONSTRAINT "glue_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."hall_inventory"
    ADD CONSTRAINT "hall_inventory_pkey" PRIMARY KEY ("order_id", "stage");



ALTER TABLE ONLY "mes2_test"."member_permissions"
    ADD CONSTRAINT "member_permissions_pkey" PRIMARY KEY ("user_id", "permission_key");



ALTER TABLE ONLY "mes2_test"."members"
    ADD CONSTRAINT "members_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "mes2_test"."office_schedule_state"
    ADD CONSTRAINT "office_schedule_state_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."order_audit"
    ADD CONSTRAINT "order_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."packing_audit"
    ADD CONSTRAINT "packing_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."packing_corrections"
    ADD CONSTRAINT "packing_corrections_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."packing_entries"
    ADD CONSTRAINT "packing_entries_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."packing_list_drafts"
    ADD CONSTRAINT "packing_list_drafts_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "mes2_test"."packing_list_shared"
    ADD CONSTRAINT "packing_list_shared_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."packing_settings"
    ADD CONSTRAINT "packing_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."permission_audit"
    ADD CONSTRAINT "permission_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."permission_catalog"
    ADD CONSTRAINT "permission_catalog_pkey" PRIMARY KEY ("permission_key");



ALTER TABLE ONLY "mes2_test"."planned_cards"
    ADD CONSTRAINT "planned_cards_pkey" PRIMARY KEY ("number");



ALTER TABLE ONLY "mes2_test"."portal_accounts"
    ADD CONSTRAINT "portal_accounts_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "mes2_test"."portal_documents"
    ADD CONSTRAINT "portal_documents_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."portal_documents"
    ADD CONSTRAINT "portal_documents_storage_path_key" UNIQUE ("storage_path");



ALTER TABLE ONLY "mes2_test"."portal_nas_files"
    ADD CONSTRAINT "portal_nas_files_company_id_direction_source_key_sha256_key" UNIQUE ("company_id", "direction", "source_key", "sha256");



ALTER TABLE ONLY "mes2_test"."portal_nas_files"
    ADD CONSTRAINT "portal_nas_files_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_settings"
    ADD CONSTRAINT "portal_nas_settings_pkey" PRIMARY KEY ("company_id");



ALTER TABLE ONLY "mes2_test"."portal_nas_tokens"
    ADD CONSTRAINT "portal_nas_tokens_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_tokens"
    ADD CONSTRAINT "portal_nas_tokens_token_hash_key" UNIQUE ("token_hash");



ALTER TABLE ONLY "mes2_test"."portal_projects"
    ADD CONSTRAINT "portal_projects_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."portal_projects"
    ADD CONSTRAINT "portal_projects_storage_path_key" UNIQUE ("storage_path");



ALTER TABLE ONLY "mes2_test"."ppwr_state"
    ADD CONSTRAINT "ppwr_state_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."production_backups"
    ADD CONSTRAINT "production_backups_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."role_permission_audit"
    ADD CONSTRAINT "role_permission_audit_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."role_permissions"
    ADD CONSTRAINT "role_permissions_pkey" PRIMARY KEY ("role", "permission_key");



ALTER TABLE ONLY "mes2_test"."schedule_inbox"
    ADD CONSTRAINT "schedule_inbox_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."schedule_state"
    ADD CONSTRAINT "schedule_state_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "mes2_test"."shift_audit"
    ADD CONSTRAINT "shift_audit_pkey" PRIMARY KEY ("id");



CREATE INDEX "bobina_import_target_idx" ON "mes2_test"."bobina_import_sources" USING "btree" ("target_id");



CREATE OR REPLACE TRIGGER "downstream_order_guard" BEFORE UPDATE OF "deleted_at" ON "mes2_test"."bobina_orders" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."guard_downstream_order"();



CREATE OR REPLACE TRIGGER "guard_deleted_order" BEFORE INSERT ON "mes2_test"."bobina_entries" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."guard_deleted_bobina_order"();



CREATE OR REPLACE TRIGGER "mes2_test_correction_balance" BEFORE INSERT ON "mes2_test"."bobina_corrections" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."check_correction_balance"();



CREATE OR REPLACE TRIGGER "packing_entry_identity" BEFORE INSERT OR UPDATE ON "mes2_test"."packing_entries" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."packing_entry_identity"();



CREATE CONSTRAINT TRIGGER "packing_glue_balance" AFTER INSERT OR DELETE OR UPDATE ON "mes2_test"."packing_corrections" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "mes2_test"."check_packing_glue_balance"();



CREATE CONSTRAINT TRIGGER "packing_glue_balance" AFTER INSERT OR DELETE OR UPDATE ON "mes2_test"."packing_entries" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "mes2_test"."check_packing_glue_balance"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_corrections" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_entries" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_orders" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_settings" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_shifts" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."bobina_stock" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."glue_corrections" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."glue_entries" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."glue_settings" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."packing_corrections" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."packing_entries" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."packing_settings" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "production_revision_changed" AFTER INSERT OR DELETE OR UPDATE OR TRUNCATE ON "mes2_test"."schedule_state" FOR EACH STATEMENT EXECUTE FUNCTION "mes2_test"."bump_production_revision"();



CREATE OR REPLACE TRIGGER "schedule_notifications" AFTER INSERT OR UPDATE ON "mes2_test"."schedule_state" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."notify_schedule_changes"();



CREATE CONSTRAINT TRIGGER "stage_balance" AFTER INSERT OR DELETE OR UPDATE ON "mes2_test"."bobina_corrections" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "mes2_test"."check_bobina_packing_balance"();



CREATE CONSTRAINT TRIGGER "stage_balance" AFTER INSERT OR DELETE OR UPDATE ON "mes2_test"."bobina_entries" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "mes2_test"."check_bobina_packing_balance"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."bobina_corrections" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."bobina_entries" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."glue_corrections" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."glue_entries" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."packing_corrections" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



CREATE OR REPLACE TRIGGER "stage_lock" BEFORE INSERT OR DELETE OR UPDATE ON "mes2_test"."packing_entries" FOR EACH ROW EXECUTE FUNCTION "mes2_test"."lock_stage_order"();



ALTER TABLE ONLY "mes2_test"."atm_audit"
    ADD CONSTRAINT "atm_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."atm_records"
    ADD CONSTRAINT "atm_records_actor_fkey" FOREIGN KEY ("actor") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."bobina_corrections"
    ADD CONSTRAINT "bobina_corrections_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_corrections"
    ADD CONSTRAINT "bobina_corrections_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."bobina_entries"
    ADD CONSTRAINT "bobina_entries_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_entries"
    ADD CONSTRAINT "bobina_entries_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."bobina_import_sources"
    ADD CONSTRAINT "bobina_import_sources_imported_by_fkey" FOREIGN KEY ("imported_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_orders"
    ADD CONSTRAINT "bobina_orders_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_settings"
    ADD CONSTRAINT "bobina_settings_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_shifts"
    ADD CONSTRAINT "bobina_shifts_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."bobina_stock"
    ADD CONSTRAINT "bobina_stock_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."card_audit"
    ADD CONSTRAINT "card_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."card_entries"
    ADD CONSTRAINT "card_entries_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."client_companies"
    ADD CONSTRAINT "client_companies_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."document_module_drafts"
    ADD CONSTRAINT "document_module_drafts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."entry_audit"
    ADD CONSTRAINT "entry_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."glue_corrections"
    ADD CONSTRAINT "glue_corrections_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."glue_corrections"
    ADD CONSTRAINT "glue_corrections_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."glue_entries"
    ADD CONSTRAINT "glue_entries_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."glue_entries"
    ADD CONSTRAINT "glue_entries_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."hall_inventory"
    ADD CONSTRAINT "hall_inventory_counted_by_fkey" FOREIGN KEY ("counted_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."hall_inventory"
    ADD CONSTRAINT "hall_inventory_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."member_permissions"
    ADD CONSTRAINT "member_permissions_permission_key_fkey" FOREIGN KEY ("permission_key") REFERENCES "mes2_test"."permission_catalog"("permission_key") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."member_permissions"
    ADD CONSTRAINT "member_permissions_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."member_permissions"
    ADD CONSTRAINT "member_permissions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "mes2_test"."members"("user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."members"
    ADD CONSTRAINT "members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."office_schedule_state"
    ADD CONSTRAINT "office_schedule_state_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."order_audit"
    ADD CONSTRAINT "order_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE ONLY "mes2_test"."order_audit"
    ADD CONSTRAINT "order_audit_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."packing_corrections"
    ADD CONSTRAINT "packing_corrections_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."packing_corrections"
    ADD CONSTRAINT "packing_corrections_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."packing_entries"
    ADD CONSTRAINT "packing_entries_employee_id_fkey" FOREIGN KEY ("employee_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."packing_entries"
    ADD CONSTRAINT "packing_entries_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "mes2_test"."bobina_orders"("id");



ALTER TABLE ONLY "mes2_test"."packing_list_drafts"
    ADD CONSTRAINT "packing_list_drafts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."packing_list_shared"
    ADD CONSTRAINT "packing_list_shared_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."permission_audit"
    ADD CONSTRAINT "permission_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "mes2_test"."account_identities"("user_id") ON DELETE SET NULL;



ALTER TABLE ONLY "mes2_test"."permission_audit"
    ADD CONSTRAINT "permission_audit_target_fkey" FOREIGN KEY ("target") REFERENCES "mes2_test"."account_identities"("user_id") ON DELETE SET NULL;



ALTER TABLE ONLY "mes2_test"."planned_cards"
    ADD CONSTRAINT "planned_cards_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."portal_accounts"
    ADD CONSTRAINT "portal_accounts_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "mes2_test"."client_companies"("id");



ALTER TABLE ONLY "mes2_test"."portal_accounts"
    ADD CONSTRAINT "portal_accounts_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."portal_accounts"
    ADD CONSTRAINT "portal_accounts_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."portal_documents"
    ADD CONSTRAINT "portal_documents_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "mes2_test"."client_companies"("id");



ALTER TABLE ONLY "mes2_test"."portal_documents"
    ADD CONSTRAINT "portal_documents_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_files"
    ADD CONSTRAINT "portal_nas_files_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "mes2_test"."client_companies"("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_files"
    ADD CONSTRAINT "portal_nas_files_document_id_fkey" FOREIGN KEY ("document_id") REFERENCES "mes2_test"."portal_documents"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "mes2_test"."portal_nas_files"
    ADD CONSTRAINT "portal_nas_files_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "mes2_test"."portal_projects"("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_settings"
    ADD CONSTRAINT "portal_nas_settings_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "mes2_test"."client_companies"("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_settings"
    ADD CONSTRAINT "portal_nas_settings_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."portal_nas_tokens"
    ADD CONSTRAINT "portal_nas_tokens_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."portal_projects"
    ADD CONSTRAINT "portal_projects_company_id_fkey" FOREIGN KEY ("company_id") REFERENCES "mes2_test"."client_companies"("id");



ALTER TABLE ONLY "mes2_test"."portal_projects"
    ADD CONSTRAINT "portal_projects_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."ppwr_state"
    ADD CONSTRAINT "ppwr_state_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "mes2_test"."role_permission_audit"
    ADD CONSTRAINT "role_permission_audit_actor_fkey" FOREIGN KEY ("actor") REFERENCES "mes2_test"."account_identities"("user_id") ON DELETE SET NULL;



ALTER TABLE ONLY "mes2_test"."role_permission_audit"
    ADD CONSTRAINT "role_permission_audit_permission_key_fkey" FOREIGN KEY ("permission_key") REFERENCES "mes2_test"."permission_catalog"("permission_key");



ALTER TABLE ONLY "mes2_test"."role_permissions"
    ADD CONSTRAINT "role_permissions_permission_key_fkey" FOREIGN KEY ("permission_key") REFERENCES "mes2_test"."permission_catalog"("permission_key") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."schedule_inbox"
    ADD CONSTRAINT "schedule_inbox_recipient_fkey" FOREIGN KEY ("recipient") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "mes2_test"."schedule_state"
    ADD CONSTRAINT "schedule_state_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "mes2_test"."account_identities"("user_id");



ALTER TABLE "mes2_test"."access_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."account_identities" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."atm_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."atm_records" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."atm_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_corrections" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_entries" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_import_sources" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_orders" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_shifts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."bobina_stock" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."card_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."card_entries" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."card_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."client_companies" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "client_portal_manager_documents" ON "mes2_test"."portal_documents" TO "authenticated" USING ("mes2_test"."is_portal_manager"()) WITH CHECK ("mes2_test"."is_portal_manager"());



CREATE POLICY "client_portal_manager_projects" ON "mes2_test"."portal_projects" FOR SELECT TO "authenticated" USING ("mes2_test"."is_portal_manager"());



CREATE POLICY "client_portal_manager_update_projects" ON "mes2_test"."portal_projects" FOR UPDATE TO "authenticated" USING ("mes2_test"."is_portal_manager"()) WITH CHECK ("mes2_test"."is_portal_manager"());



ALTER TABLE "mes2_test"."correction_audit" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "corrections_insert" ON "mes2_test"."bobina_corrections" FOR INSERT TO "authenticated" WITH CHECK ((("created_by" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.correct'::"text")));



CREATE POLICY "corrections_read" ON "mes2_test"."bobina_corrections" FOR SELECT TO "authenticated" USING ("mes2_test"."has_permission"('bobina.correct'::"text"));



ALTER TABLE "mes2_test"."document_module_drafts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."document_module_shared" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "entries_insert" ON "mes2_test"."bobina_entries" FOR INSERT TO "authenticated" WITH CHECK ((("employee_id" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.entry.add'::"text")));



CREATE POLICY "entries_view" ON "mes2_test"."bobina_entries" FOR SELECT TO "authenticated" USING (("mes2_test"."has_permission"('bobina.entry.read_all'::"text") OR (("employee_id" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.entry.read_own'::"text"))));



ALTER TABLE "mes2_test"."entry_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."glue_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."glue_corrections" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."glue_entries" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."glue_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."hall_inventory" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."member_permissions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."members" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "members_self" ON "mes2_test"."members" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



ALTER TABLE "mes2_test"."office_schedule_state" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."order_audit" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "orders_insert" ON "mes2_test"."bobina_orders" FOR INSERT TO "authenticated" WITH CHECK ((("created_by" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.order.manage'::"text")));



CREATE POLICY "orders_update" ON "mes2_test"."bobina_orders" FOR UPDATE TO "authenticated" USING ("mes2_test"."has_permission"('bobina.order.manage'::"text")) WITH CHECK ("mes2_test"."has_permission"('bobina.order.manage'::"text"));



CREATE POLICY "orders_view" ON "mes2_test"."bobina_orders" FOR SELECT TO "authenticated" USING ("mes2_test"."has_permission"('module.bobina.access'::"text"));



ALTER TABLE "mes2_test"."packing_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."packing_corrections" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."packing_entries" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."packing_list_drafts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."packing_list_shared" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."packing_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."permission_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."permission_catalog" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."planned_cards" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_accounts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_documents" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_nas_files" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_nas_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_nas_tokens" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."portal_projects" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."ppwr_state" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."production_backups" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."role_permission_audit" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."role_permissions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."schedule_inbox" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "mes2_test"."schedule_state" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "schedule_state_read" ON "mes2_test"."schedule_state" FOR SELECT TO "authenticated" USING ("mes2_test"."has_permission"('harmonogram.plan.view'::"text"));



ALTER TABLE "mes2_test"."shift_audit" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "shifts_insert" ON "mes2_test"."bobina_shifts" FOR INSERT TO "authenticated" WITH CHECK ((("employee_id" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.shift.add'::"text") AND ("day" <= CURRENT_DATE)));



CREATE POLICY "shifts_read" ON "mes2_test"."bobina_shifts" FOR SELECT TO "authenticated" USING (("mes2_test"."has_permission"('bobina.shift.read_all'::"text") OR (("employee_id" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.shift.read_own'::"text"))));



CREATE POLICY "stock_insert" ON "mes2_test"."bobina_stock" FOR INSERT TO "authenticated" WITH CHECK ((("created_by" = "auth"."uid"()) AND "mes2_test"."has_permission"('bobina.stock'::"text")));



CREATE POLICY "stock_read" ON "mes2_test"."bobina_stock" FOR SELECT TO "authenticated" USING ("mes2_test"."has_permission"('bobina.stock'::"text"));





ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";





GRANT USAGE ON SCHEMA "mes2_test" TO "authenticated";



GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";











































































































































































REVOKE ALL ON FUNCTION "mes2_test"."bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."bump_production_revision"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."capture_production_backup"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."check_bobina_packing_balance"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."check_correction_balance"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."guard_deleted_bobina_order"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."guard_downstream_order"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."has_permission"("p_permission_key" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."has_permission"("p_permission_key" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."has_role"("allowed" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."has_role"("allowed" "text"[]) TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."is_active_portal_account"() FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."is_active_portal_account"() TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."is_portal_manager"() FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."is_portal_manager"() TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."lock_stage_order"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."notify_schedule_changes"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."packing_entry_identity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "mes2_test"."portal_can_read_object"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."portal_can_read_object"("p_name" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."portal_company_for_user"() FROM PUBLIC;
GRANT ALL ON FUNCTION "mes2_test"."portal_company_for_user"() TO "authenticated";



REVOKE ALL ON FUNCTION "mes2_test"."refresh_bobina_history"("p_order" "uuid", "p_bobbin" "text", "p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."mes2_test_add_bobina_entry"("p_entry" "jsonb", "p_resume" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_add_bobina_entry"("p_entry" "jsonb", "p_resume" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_add_bobina_entry"("p_entry" "jsonb", "p_resume" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_audit_log"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_audit_log"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_audit_log"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_bulk_role"("p_users" "uuid"[], "p_role" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_bulk_role"("p_users" "uuid"[], "p_role" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_bulk_role"("p_users" "uuid"[], "p_role" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_can_delete_member"("p_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_can_delete_member"("p_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_can_delete_member"("p_user" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_members"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_members"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_members"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_permissions"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_permissions"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_permissions"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_register_invited_member"("p_user" "uuid", "p_role" "text", "p_actor" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_register_invited_member"("p_user" "uuid", "p_role" "text", "p_actor" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_reset_permissions"("p_user" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_reset_permissions"("p_user" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_reset_permissions"("p_user" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_set_member"("p_user" "uuid", "p_role" "text", "p_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_member"("p_user" "uuid", "p_role" "text", "p_active" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_member"("p_user" "uuid", "p_role" "text", "p_active" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_set_permission"("p_user" "uuid", "p_permission_key" "text", "p_allowed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_permission"("p_user" "uuid", "p_permission_key" "text", "p_allowed" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_permission"("p_user" "uuid", "p_permission_key" "text", "p_allowed" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_admin_set_role_permission"("p_role" "text", "p_permission_key" "text", "p_allowed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_role_permission"("p_role" "text", "p_permission_key" "text", "p_allowed" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_admin_set_role_permission"("p_role" "text", "p_permission_key" "text", "p_allowed" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_atm_apply"("p_changes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_atm_apply"("p_changes" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_atm_apply"("p_changes" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_atm_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_atm_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_atm_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_backup_action"("p_action" "text", "p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_backup_action"("p_action" "text", "p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_backup_action"("p_action" "text", "p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_backup_list"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_backup_list"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_backup_list"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_bobina_employee_names"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_employee_names"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_employee_names"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_bobina_import_members"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_import_members"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_import_members"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_next_index"("p_order" "uuid", "p_day" "date", "p_machine" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_bobina_settings"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_settings"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_bobina_settings"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_card_apply"("p_changes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_card_apply"("p_changes" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_card_apply"("p_changes" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_card_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_card_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_card_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_add_document"("p_company" "uuid", "p_title" "text", "p_category" "text", "p_storage_path" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_add_document"("p_company" "uuid", "p_title" "text", "p_category" "text", "p_storage_path" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_add_document"("p_company" "uuid", "p_title" "text", "p_category" "text", "p_storage_path" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_admin_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_admin_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_admin_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_delete_document"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_delete_document"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_delete_document"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_documents"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_documents"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_documents"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_projects"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_projects"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_projects"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_register_client"("p_user" "uuid", "p_company" "text", "p_contact" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_register_client"("p_user" "uuid", "p_company" "text", "p_contact" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_register_client"("p_user" "uuid", "p_company" "text", "p_contact" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_set_document"("p_id" "uuid", "p_published" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_set_document"("p_id" "uuid", "p_published" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_set_document"("p_id" "uuid", "p_published" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_set_project_status"("p_id" "uuid", "p_status" "text", "p_note" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_set_project_status"("p_id" "uuid", "p_status" "text", "p_note" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_set_project_status"("p_id" "uuid", "p_status" "text", "p_note" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_client_portal_submit_project"("p_title" "text", "p_notes" "text", "p_storage_path" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_submit_project"("p_title" "text", "p_notes" "text", "p_storage_path" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_client_portal_submit_project"("p_title" "text", "p_notes" "text", "p_storage_path" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_correction_action"("p_action" "text", "p_order" "uuid", "p_to" "uuid", "p_quantity" bigint, "p_reason" "text", "p_note" "text", "p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_correction_action"("p_action" "text", "p_order" "uuid", "p_to" "uuid", "p_quantity" bigint, "p_reason" "text", "p_note" "text", "p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_correction_action"("p_action" "text", "p_order" "uuid", "p_to" "uuid", "p_quantity" bigint, "p_reason" "text", "p_note" "text", "p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_create_order"("p_name" "text", "p_target" integer, "p_paper" "text", "p_capacity" numeric, "p_roll_length" numeric, "p_due" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_create_order"("p_name" "text", "p_target" integer, "p_paper" "text", "p_capacity" numeric, "p_roll_length" numeric, "p_due" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_create_order"("p_name" "text", "p_target" integer, "p_paper" "text", "p_capacity" numeric, "p_roll_length" numeric, "p_due" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_delete_entry"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_delete_entry"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_delete_entry"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_delete_entry_balanced"("p_id" "uuid", "p_reason" "text", "p_balance" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_delete_entry_balanced"("p_id" "uuid", "p_reason" "text", "p_balance" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_delete_entry_balanced"("p_id" "uuid", "p_reason" "text", "p_balance" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_delete_order"("p_id" "uuid", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_delete_order"("p_id" "uuid", "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_delete_order"("p_id" "uuid", "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_document_save"("p_module" "text", "p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_document_save"("p_module" "text", "p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_document_save"("p_module" "text", "p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_document_snapshot"("p_module" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_document_snapshot"("p_module" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_document_snapshot"("p_module" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_glue_apply"("p_changes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_glue_apply"("p_changes" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_glue_apply"("p_changes" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_glue_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_glue_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_glue_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_glue_upstream"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_glue_upstream"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_glue_upstream"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_hall_count"("p_order" "uuid", "p_stage" "text", "p_quantity" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_hall_count"("p_order" "uuid", "p_stage" "text", "p_quantity" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_hall_count"("p_order" "uuid", "p_stage" "text", "p_quantity" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_hall_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_hall_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_hall_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_import_bobina_archive"("p_archive" "jsonb", "p_employee_map" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_import_bobina_archive"("p_archive" "jsonb", "p_employee_map" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_import_bobina_archive"("p_archive" "jsonb", "p_employee_map" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_inbox"("p_read" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_inbox"("p_read" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_inbox"("p_read" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_my_permissions"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_my_permissions"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_my_permissions"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_admin_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_admin_snapshot"() TO "service_role";
GRANT ALL ON FUNCTION "public"."mes2_test_nas_admin_snapshot"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_create_token"("p_name" "text", "p_token_hash" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_create_token"("p_name" "text", "p_token_hash" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."mes2_test_nas_create_token"("p_name" "text", "p_token_hash" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_register_document"("p_token_hash" "text", "p_company" "uuid", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_title" "text", "p_storage_path" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_register_document"("p_token_hash" "text", "p_company" "uuid", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_title" "text", "p_storage_path" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_report"("p_token_hash" "text", "p_company" "uuid", "p_direction" "text", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_status" "text", "p_error" "text", "p_next_attempt" timestamp with time zone, "p_project" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_report"("p_token_hash" "text", "p_company" "uuid", "p_direction" "text", "p_source_key" "text", "p_sha256" "text", "p_size" bigint, "p_status" "text", "p_error" "text", "p_next_attempt" timestamp with time zone, "p_project" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_revoke_token"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_revoke_token"("p_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."mes2_test_nas_revoke_token"("p_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_save_settings"("p_company" "uuid", "p_folder" "text", "p_client_to_nas" boolean, "p_nas_to_client" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_save_settings"("p_company" "uuid", "p_folder" "text", "p_client_to_nas" boolean, "p_nas_to_client" boolean) TO "service_role";
GRANT ALL ON FUNCTION "public"."mes2_test_nas_save_settings"("p_company" "uuid", "p_folder" "text", "p_client_to_nas" boolean, "p_nas_to_client" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."mes2_test_nas_work"("p_token_hash" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_nas_work"("p_token_hash" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_office_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_office_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_office_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_office_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_office_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_office_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_order_report"("p_order" "uuid", "p_from" "date", "p_to" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_order_report"("p_order" "uuid", "p_from" "date", "p_to" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_order_report"("p_order" "uuid", "p_from" "date", "p_to" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_packing_apply"("p_changes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_packing_apply"("p_changes" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_packing_apply"("p_changes" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_packing_list_save"("p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_packing_list_save"("p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_packing_list_save"("p_draft" "jsonb", "p_shared" "jsonb", "p_draft_version" timestamp with time zone, "p_shared_version" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_packing_list_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_packing_list_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_packing_list_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_packing_plan"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_packing_plan"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_packing_plan"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_packing_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_packing_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_packing_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_planned_cards"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_planned_cards"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_planned_cards"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_ppwr_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_ppwr_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_ppwr_save"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_ppwr_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_ppwr_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_ppwr_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_production_revision"("p_stage" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_production_revision"("p_stage" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_production_revision"("p_stage" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_publish_card"("p_number" "text", "p_payload" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_publish_card"("p_number" "text", "p_payload" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_publish_card"("p_number" "text", "p_payload" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_bobina_config"("p_config" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_bobina_config"("p_config" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_save_bobina_config"("p_config" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_bobina_plan"("p_plan" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_bobina_plan"("p_plan" "jsonb") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_save_bobina_plan"("p_plan" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_schedule"("p_payload" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_schedule"("p_payload" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_schedule_checked"("p_payload" "jsonb", "p_expected" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_schedule_checked"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_save_schedule_checked"("p_payload" "jsonb", "p_expected" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_shift"("p_day" "date", "p_shift" smallint, "p_machine" "text", "p_hours" numeric, "p_confirmed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_shift"("p_day" "date", "p_shift" smallint, "p_machine" "text", "p_hours" numeric, "p_confirmed" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_save_shift"("p_day" "date", "p_shift" smallint, "p_machine" "text", "p_hours" numeric, "p_confirmed" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_save_stock"("p_paper" "text", "p_capacity" numeric, "p_quantity" integer, "p_operation" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_save_stock"("p_paper" "text", "p_capacity" numeric, "p_quantity" integer, "p_operation" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_save_stock"("p_paper" "text", "p_capacity" numeric, "p_quantity" integer, "p_operation" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_schedule_snapshot"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_schedule_snapshot"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_schedule_snapshot"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_update_entry"("p_id" "uuid", "p_produced" integer, "p_waste" integer, "p_done" boolean, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_update_entry"("p_id" "uuid", "p_produced" integer, "p_waste" integer, "p_done" boolean, "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_update_entry"("p_id" "uuid", "p_produced" integer, "p_waste" integer, "p_done" boolean, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_update_order"("p_id" "uuid", "p_name" "text", "p_target" integer, "p_due" "date", "p_closed" boolean, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_update_order"("p_id" "uuid", "p_name" "text", "p_target" integer, "p_due" "date", "p_closed" boolean, "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_update_order"("p_id" "uuid", "p_name" "text", "p_target" integer, "p_due" "date", "p_closed" boolean, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."mes2_test_update_order_material"("p_id" "uuid", "p_paper" "text", "p_capacity" numeric, "p_length" numeric, "p_closed" boolean, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."mes2_test_update_order_material"("p_id" "uuid", "p_paper" "text", "p_capacity" numeric, "p_length" numeric, "p_closed" boolean, "p_reason" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."mes2_test_update_order_material"("p_id" "uuid", "p_paper" "text", "p_capacity" numeric, "p_length" numeric, "p_closed" boolean, "p_reason" "text") TO "service_role";
























GRANT SELECT ON TABLE "mes2_test"."bobina_corrections" TO "authenticated";



GRANT INSERT("order_id") ON TABLE "mes2_test"."bobina_corrections" TO "authenticated";



GRANT INSERT("delta") ON TABLE "mes2_test"."bobina_corrections" TO "authenticated";



GRANT INSERT("reason") ON TABLE "mes2_test"."bobina_corrections" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("order_id") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("day") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("machine") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("shift") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("produced") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("downtime_minutes") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("paper") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("capacity") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("roll_length") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("bobbin") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("remaining") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("done") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("waste") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("waste_reason") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("down_reason") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT INSERT("notes") ON TABLE "mes2_test"."bobina_entries" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."bobina_orders" TO "authenticated";



GRANT UPDATE("name") ON TABLE "mes2_test"."bobina_orders" TO "authenticated";



GRANT UPDATE("target") ON TABLE "mes2_test"."bobina_orders" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."bobina_shifts" TO "authenticated";



GRANT INSERT("day") ON TABLE "mes2_test"."bobina_shifts" TO "authenticated";



GRANT INSERT("shift") ON TABLE "mes2_test"."bobina_shifts" TO "authenticated";



GRANT INSERT("machine") ON TABLE "mes2_test"."bobina_shifts" TO "authenticated";



GRANT INSERT("hours") ON TABLE "mes2_test"."bobina_shifts" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."bobina_stock" TO "authenticated";



GRANT INSERT("paper") ON TABLE "mes2_test"."bobina_stock" TO "authenticated";



GRANT INSERT("capacity") ON TABLE "mes2_test"."bobina_stock" TO "authenticated";



GRANT INSERT("quantity") ON TABLE "mes2_test"."bobina_stock" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."members" TO "authenticated";



GRANT SELECT,INSERT,UPDATE ON TABLE "mes2_test"."portal_documents" TO "authenticated";



GRANT UPDATE ON TABLE "mes2_test"."portal_projects" TO "authenticated";



GRANT SELECT ON TABLE "mes2_test"."schedule_state" TO "authenticated";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";































