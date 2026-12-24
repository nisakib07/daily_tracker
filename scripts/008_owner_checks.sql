-- Money Master: make the database itself refuse rows that don't belong to
-- anyone, and transactions that point at another user's account, person or
-- investment. Run once in the Supabase SQL editor, after 007. Safe to run
-- again. Optional: the apps work the same with or without it.
--
-- It only adds checks. It never deletes, moves or rewrites a row, and
-- apply_money_mutation is not changed.
--
-- 1. user_id becomes required on accounts, people, transactions, budgets
--    and investments. Every write the apps make already sets it (row-level
--    security refuses one without it), so nothing they do changes. If any
--    row has no user_id the script stops before changing anything and says
--    which tables; give those rows their owner (or delete them) and run it
--    again.
--
-- 2. A transaction's from_account_id, to_account_id, person_id and
--    investment_id must belong to the transaction's own user. The foreign
--    keys only check that the row exists, and they bypass row-level
--    security, so a user who knew another user's account id could point a
--    transaction at it. New and edited transactions are checked (SQLSTATE
--    23503, like a foreign key). Existing rows are only counted: a warning
--    says if any already point elsewhere.
--
-- Why a check trigger instead of composite foreign keys (account id +
-- user_id): those need a unique (id, user_id) index on every referenced
-- table, and their "on delete set null" would also clear user_id unless the
-- server runs Postgres 15 or newer. The trigger keeps today's foreign keys
-- and their delete behaviour exactly as they are.

begin;

-- 1. Required user_id -------------------------------------------------------

do $$
declare
  v_table text;
  v_count bigint;
  v_problems text := '';
begin
  foreach v_table in array array[
    'accounts', 'people', 'transactions', 'budgets', 'investments'
  ] loop
    execute format(
      'select count(*) from public.%I where user_id is null', v_table
    ) into v_count;
    if v_count > 0 then
      v_problems := v_problems || format(E'\n  %s: %s row(s)', v_table, v_count);
    end if;
  end loop;

  if v_problems <> '' then
    raise exception
      'Stopped before changing anything: these rows have no user_id.%',
      v_problems
      using hint = 'Give each one its owner, for example: update '
        'public.transactions set user_id = ''<your user id>'' where '
        'user_id is null; (or delete rows nobody owns), then run this '
        'script again.';
  end if;
end;
$$;

alter table public.accounts alter column user_id set not null;
alter table public.people alter column user_id set not null;
alter table public.transactions alter column user_id set not null;
alter table public.budgets alter column user_id set not null;
alter table public.investments alter column user_id set not null;

-- 2. A transaction only points at its own user's rows -----------------------

-- security definer, so the check sees the referenced row whatever
-- row-level security would show the caller; it only reads.
create or replace function public.money_master_check_transaction_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.from_account_id is not null and not exists (
    select 1 from public.accounts as a
    where a.id = new.from_account_id and a.user_id = new.user_id
  ) then
    raise exception 'Account % is not one of this user''s accounts.',
      new.from_account_id
      using errcode = '23503';
  end if;

  if new.to_account_id is not null and not exists (
    select 1 from public.accounts as a
    where a.id = new.to_account_id and a.user_id = new.user_id
  ) then
    raise exception 'Account % is not one of this user''s accounts.',
      new.to_account_id
      using errcode = '23503';
  end if;

  if new.person_id is not null and not exists (
    select 1 from public.people as p
    where p.id = new.person_id and p.user_id = new.user_id
  ) then
    raise exception 'Person % is not one of this user''s people.',
      new.person_id
      using errcode = '23503';
  end if;

  if new.investment_id is not null and not exists (
    select 1 from public.investments as i
    where i.id = new.investment_id and i.user_id = new.user_id
  ) then
    raise exception 'Investment % is not one of this user''s investments.',
      new.investment_id
      using errcode = '23503';
  end if;

  return null;
end;
$$;

-- A constraint trigger: checked for each row as the statement runs, like
-- the foreign keys. It only fires when one of these columns is written, so
-- renaming a category or editing a note doesn't run it.
drop trigger if exists money_master_transaction_owner on public.transactions;
create constraint trigger money_master_transaction_owner
  after insert or update of
    user_id, from_account_id, to_account_id, person_id, investment_id
  on public.transactions
  for each row
  execute function public.money_master_check_transaction_owner();

-- Existing rows: counted, never changed.
do $$
declare
  v_count bigint;
begin
  select count(*) into v_count
  from public.transactions as t
  where (t.from_account_id is not null and not exists (
          select 1 from public.accounts as a
          where a.id = t.from_account_id and a.user_id = t.user_id))
     or (t.to_account_id is not null and not exists (
          select 1 from public.accounts as a
          where a.id = t.to_account_id and a.user_id = t.user_id))
     or (t.person_id is not null and not exists (
          select 1 from public.people as p
          where p.id = t.person_id and p.user_id = t.user_id))
     or (t.investment_id is not null and not exists (
          select 1 from public.investments as i
          where i.id = t.investment_id and i.user_id = t.user_id));

  if v_count > 0 then
    raise warning
      '% existing transaction(s) point at another user''s account, person '
      'or investment. They were not changed; editing one will be refused '
      'until it points at the right owner''s rows.', v_count;
  end if;
end;
$$;

commit;
