-- Money Master: restore from a backup file (Settings > Your data > Restore
-- from backup in the phone app). Run once in the Supabase SQL editor, after
-- 006_manage_accounts.sql (007 and 008 too if you use them). Safe to run
-- again. Optional: without it the app adds the same rows by writing the
-- tables directly, in more requests.
--
-- Adds one function (and accounts.archived_at, only if 006 wasn't run).
-- No row is changed and apply_money_mutation isn't touched.
--
-- restore_backup(p_backup jsonb) adds the rows of a backup that aren't
-- saved yet, keeping their ids and timestamps, so balances (which are
-- worked out from transactions) come back exactly. p_backup is
-- {accounts, people, investments, transactions, budgets}, each a list of
-- rows as the backup file has them (any list may be missing or empty). The
-- app sends a big backup in parts of a few hundred rows, in this same
-- order, so a part never refers to a row that a later part brings.
--
-- * Only adds. A row whose id is already saved is left exactly as it is
--   (on conflict do nothing), and nothing is deleted, so restoring the same
--   file twice adds nothing the second time. A budget for a month and
--   category that already has one keeps the existing one.
-- * Every row it adds belongs to whoever calls it (user_id = auth.uid());
--   the user_id written in the file is ignored. It runs with the caller's
--   rights (security invoker), so row-level security applies as usual.
-- * Inserted in foreign-key order: accounts, people, investments, then
--   transactions, then budgets.
-- * A transaction is only added when its accounts, person and investment
--   are the caller's own (after this call's own accounts, people and
--   investments are in). Others are counted in transactions_left_out
--   instead of failing the whole call; this also keeps 008's owner check
--   from refusing it.
-- * Each call is one database transaction: an error adds nothing from it.
--
-- Returns {accounts, people, investments, transactions, budgets,
-- transactions_left_out}: how many rows it added to each table, and how
-- many transactions it couldn't add.

-- Restored accounts keep archived_at, which 006 adds. Here too, so this
-- function can be created even if 006 was skipped (archived bank accounts
-- still need 006's 'bank' type).
alter table public.accounts
  add column if not exists archived_at timestamptz;

create or replace function public.restore_backup(p_backup jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_accounts integer := 0;
  v_people integer := 0;
  v_investments integer := 0;
  v_transactions integer := 0;
  v_left_out integer := 0;
  v_budgets integer := 0;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_backup is null or jsonb_typeof(p_backup) <> 'object' then
    raise exception 'The backup must be a JSON object' using errcode = '22023';
  end if;

  insert into public.accounts (id, name, type, created_at, archived_at, user_id)
  select r.id, r.name, r.type, coalesce(r.created_at, now()), r.archived_at,
         v_user
  from jsonb_to_recordset(coalesce(p_backup->'accounts', '[]'::jsonb)) as r(
    id uuid,
    name text,
    type text,
    created_at timestamptz,
    archived_at timestamptz
  )
  on conflict do nothing;
  get diagnostics v_accounts = row_count;

  insert into public.people (id, name, phone, note, created_at, user_id)
  select r.id, r.name, nullif(r.phone, ''), nullif(r.note, ''),
         coalesce(r.created_at, now()), v_user
  from jsonb_to_recordset(coalesce(p_backup->'people', '[]'::jsonb)) as r(
    id uuid,
    name text,
    phone text,
    note text,
    created_at timestamptz
  )
  on conflict do nothing;
  get diagnostics v_people = row_count;

  insert into public.investments (id, name, description, status, created_at, user_id)
  select r.id, r.name, nullif(r.description, ''),
         coalesce(r.status, 'active'), coalesce(r.created_at, now()), v_user
  from jsonb_to_recordset(coalesce(p_backup->'investments', '[]'::jsonb)) as r(
    id uuid,
    name text,
    description text,
    status text,
    created_at timestamptz
  )
  on conflict do nothing;
  get diagnostics v_investments = row_count;

  -- In the same statement, the transactions table is read as it was before
  -- this insert, so "already saved" below means saved before this call.
  with incoming as (
    select r.*
    from jsonb_to_recordset(coalesce(p_backup->'transactions', '[]'::jsonb)) as r(
      id uuid,
      type text,
      amount numeric,
      from_account_id uuid,
      to_account_id uuid,
      person_id uuid,
      investment_id uuid,
      category text,
      note text,
      occurred_at timestamptz,
      created_at timestamptz
    )
  ),
  usable as (
    select i.*
    from incoming as i
    where (i.from_account_id is null or exists (
            select 1 from public.accounts as a
            where a.id = i.from_account_id and a.user_id = v_user))
      and (i.to_account_id is null or exists (
            select 1 from public.accounts as a
            where a.id = i.to_account_id and a.user_id = v_user))
      and (i.person_id is null or exists (
            select 1 from public.people as p
            where p.id = i.person_id and p.user_id = v_user))
      and (i.investment_id is null or exists (
            select 1 from public.investments as v
            where v.id = i.investment_id and v.user_id = v_user))
  ),
  added as (
    insert into public.transactions (
      id, type, amount, from_account_id, to_account_id, person_id,
      investment_id, category, note, occurred_at, created_at, user_id
    )
    select u.id, u.type, u.amount, u.from_account_id, u.to_account_id,
           u.person_id, u.investment_id, u.category, nullif(u.note, ''),
           u.occurred_at, coalesce(u.created_at, u.occurred_at), v_user
    from usable as u
    on conflict do nothing
    returning 1
  )
  select
    (select count(*) from added),
    (select count(*)
     from incoming as i
     where not exists (select 1 from usable as u where u.id = i.id)
       and not exists (
         select 1 from public.transactions as t
         where t.id = i.id and t.user_id = v_user))
  into v_transactions, v_left_out;

  insert into public.budgets (id, month, category, amount, created_at, updated_at, user_id)
  select r.id, r.month, r.category, r.amount, coalesce(r.created_at, now()),
         coalesce(r.updated_at, r.created_at, now()), v_user
  from jsonb_to_recordset(coalesce(p_backup->'budgets', '[]'::jsonb)) as r(
    id uuid,
    month date,
    category text,
    amount numeric,
    created_at timestamptz,
    updated_at timestamptz
  )
  -- No conflict target: an id already saved, or a budget already set for
  -- that month and category, is skipped alike.
  on conflict do nothing;
  get diagnostics v_budgets = row_count;

  return jsonb_build_object(
    'accounts', v_accounts,
    'people', v_people,
    'investments', v_investments,
    'transactions', v_transactions,
    'budgets', v_budgets,
    'transactions_left_out', v_left_out
  );
end;
$$;

revoke execute on function public.restore_backup(jsonb) from public;
revoke execute on function public.restore_backup(jsonb) from anon;
grant execute on function public.restore_backup(jsonb) to authenticated;
