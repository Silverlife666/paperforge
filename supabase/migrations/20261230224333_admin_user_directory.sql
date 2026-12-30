create or replace function private.pf_list_users()
returns table(user_id uuid, email text, can_use_local boolean, can_use_cloud boolean, can_download boolean, is_admin boolean)
language sql stable security definer set search_path = '' as $$
  select u.id, u.email, coalesce(p.can_use_local,true), coalesce(p.can_use_cloud,false),
         coalesce(p.can_download,false), coalesce(p.is_admin,false)
  from auth.users u left join public.pf_user_permissions p on p.user_id=u.id
  where private.pf_is_admin()
  order by lower(u.email)
$$;
revoke all on function private.pf_list_users() from public, anon;
grant execute on function private.pf_list_users() to authenticated;
