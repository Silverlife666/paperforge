create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table public.pf_user_permissions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  can_use_local boolean not null default true,
  can_use_cloud boolean not null default false,
  can_download boolean not null default false,
  is_admin boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.pf_user_permissions enable row level security;

create table public.pf_projects (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 120),
  payload jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index pf_projects_owner_updated_idx on public.pf_projects(owner_id, updated_at desc);
alter table public.pf_projects enable row level security;

create or replace function private.pf_is_admin()
returns boolean language sql stable security definer
set search_path = '' as $$
  select exists (select 1 from public.pf_user_permissions p where p.user_id = (select auth.uid()) and p.is_admin)
$$;
revoke all on function private.pf_is_admin() from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.pf_is_admin() to authenticated;

create policy pf_permissions_read_self_or_admin on public.pf_user_permissions
  for select to authenticated using (user_id = (select auth.uid()) or private.pf_is_admin());
create policy pf_permissions_admin_manage on public.pf_user_permissions
  for all to authenticated using (private.pf_is_admin()) with check (private.pf_is_admin());

create policy pf_projects_read on public.pf_projects
  for select to authenticated using (owner_id = (select auth.uid()) or private.pf_is_admin());
create policy pf_projects_insert on public.pf_projects
  for insert to authenticated with check (owner_id = (select auth.uid()) or private.pf_is_admin());
create policy pf_projects_update on public.pf_projects
  for update to authenticated using (owner_id = (select auth.uid()) or private.pf_is_admin())
  with check (owner_id = (select auth.uid()) or private.pf_is_admin());
create policy pf_projects_delete on public.pf_projects
  for delete to authenticated using (owner_id = (select auth.uid()) or private.pf_is_admin());

insert into public.pf_user_permissions(user_id, can_use_local, can_use_cloud, can_download, is_admin)
select id, true, true, true, true from auth.users where lower(email) = 'admin@forgepaper.pl'
on conflict (user_id) do update set can_use_cloud = true, can_download = true, is_admin = true, updated_at = now();

insert into storage.buckets(id, name, public, file_size_limit)
values ('pf-project-files', 'pf-project-files', false, 52428800)
on conflict (id) do nothing;
create policy pf_storage_select_owner_or_admin on storage.objects
  for select to authenticated using (bucket_id = 'pf-project-files' and ((storage.foldername(name))[1] = (select auth.uid())::text or private.pf_is_admin()));
create policy pf_storage_insert_owner on storage.objects
  for insert to authenticated with check (bucket_id = 'pf-project-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy pf_storage_update_owner on storage.objects
  for update to authenticated using (bucket_id = 'pf-project-files' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'pf-project-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy pf_storage_delete_owner_or_admin on storage.objects
  for delete to authenticated using (bucket_id = 'pf-project-files' and ((storage.foldername(name))[1] = (select auth.uid())::text or private.pf_is_admin()));

grant select, insert, update, delete on public.pf_projects to authenticated;
grant select, insert, update, delete on public.pf_user_permissions to authenticated;
