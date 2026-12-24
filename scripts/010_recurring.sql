-- Money Master: recurring entries and bill reminders (rent, bills, DPS,
-- kisti, salary, a monthly bKash transfer). Run once in the Supabase SQL
-- editor, after 007_update_investment.sql (and 008/009 if you use them).
-- Safe to run again. It includes everything 004-007 changed in
-- apply_money_mutation (and 006's two schema changes, skipped when already
-- there), so running it after 003 alone also applies them.
--
-- Without this script the app works as before; only the Recurring screen
-- says it needs this update, and nothing repeats.
--
-- 1. recurring_rules: one row per repeating entry. It copies what a normal
--    entry has (type expense, income or transfer; amount; account or
--    accounts; category; note) plus a schedule:
--    * frequency 'monthly' (on day_of_month), 'weekly' (on weekday, 1 =
--      Monday ... 7 = Sunday) or 'yearly' (on month_of_year and
--      day_of_month), every repeat_every months, weeks or years. Day 31
--      means the last day of a shorter month (the apps work the dates out).
--    * starts_on, and optionally ends_on (a date) or end_after (a number of
--      times, counted from the first date on or after starts_on).
--    * mode 'auto' (the app adds each entry itself) or 'remind' (the app
--      asks, and the entry is added or skipped with one tap).
--    * paused_at: set while paused. active_from: no date before it is ever
--      added or asked about; the apps move it forward when a rule is
--      resumed or its schedule changes, so nothing is caught up twice.
--    Its accounts must be the user's own (checked like 008 checks
--    transactions, SQLSTATE 23503). Archiving an account pauses the rules
--    that use it.
--
-- 2. recurring_occurrences: one row per date that was handled, added or
--    skipped, keyed by (rule_id, occurs_on). That key is what makes each
--    date happen exactly once: whichever phone gets there first wins, and
--    a second "add" or a "skip" for the same date changes nothing. Deleting
--    the entry it added later doesn't bring the date back.
--
-- 3. apply_money_mutation gets five kinds:
--    * create_recurring_rule: payload = the rule's columns (type, amount,
--      from_account_id, to_account_id, category, note, frequency,
--      repeat_every, day_of_month, weekday, month_of_year, starts_on,
--      ends_on, end_after, mode, paused, active_from). The rule's id is the
--      mutation id.
--    * update_recurring_rule: rule_id plus the same columns, all set (not
--      added to), so a retry is harmless. A missing rule raises P0002.
--    * delete_recurring_rule: rule_id. Entries it added stay; they're
--      ordinary transactions.
--    * skip_recurring: rule_id, occurs_on. Remembers the date as skipped.
--    * add_recurring: rule_id, occurs_on, amount, from_account_id,
--      to_account_id, category, note, occurred_at. Remembers the date and
--      adds the transaction, whose id is the mutation id (the apps use a
--      UUID v5 of the rule id and the date, so every phone and every retry
--      sends the same one). If the date was already added or skipped, it
--      adds nothing. The type always comes from the rule.
--    and archive_account also pauses the rules using that account.
--
-- Every write still goes through money_mutation_receipts, so a mutation id
-- that was already applied is a no-op, as before. Row-level security keeps
-- each user to their own rules (auth.uid() = user_id).

begin;

-- From 006, so this runs after 003 alone too -------------------------------

alter table public.accounts
  add column if not exists archived_at timestamptz;

do $$
declare
  v_constraint text;
begin
  for v_constraint in
    select con.conname
    from pg_constraint as con
    where con.conrelid = 'public.accounts'::regclass
      and con.contype = 'c'
      and pg_get_constraintdef(con.oid) ilike '%type%'
  loop
    execute format('alter table public.accounts drop constraint %I', v_constraint);
  end loop;
end;
$$;

alter table public.accounts
  add constraint accounts_type_check
  check (type in ('cash', 'wallet', 'card', 'bank'));

-- 1. Rules ------------------------------------------------------------------

create table if not exists public.recurring_rules (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid()
    references auth.users(id) on delete cascade,
  type text not null check (type in ('expense', 'income', 'transfer')),
  amount numeric not null check (amount > 0),
  from_account_id uuid references public.accounts(id) on delete cascade,
  to_account_id uuid references public.accounts(id) on delete cascade,
  category text,
  note text,
  frequency text not null check (frequency in ('monthly', 'weekly', 'yearly')),
  repeat_every integer not null default 1 check (repeat_every between 1 and 24),
  day_of_month smallint check (day_of_month between 1 and 31),
  weekday smallint check (weekday between 1 and 7),
  month_of_year smallint check (month_of_year between 1 and 12),
  starts_on date not null,
  ends_on date,
  end_after integer check (end_after > 0),
  mode text not null default 'remind' check (mode in ('auto', 'remind')),
  paused_at timestamptz,
  active_from date not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint recurring_rules_accounts check (
    (type = 'expense' and from_account_id is not null and to_account_id is null)
    or (type = 'income' and to_account_id is not null and from_account_id is null)
    or (type = 'transfer' and from_account_id is not null
        and to_account_id is not null and from_account_id <> to_account_id)
  ),
  constraint recurring_rules_schedule check (
    (frequency = 'monthly' and day_of_month is not null)
    or (frequency = 'weekly' and weekday is not null)
    or (frequency = 'yearly' and day_of_month is not null
        and month_of_year is not null)
  ),
  constraint recurring_rules_end check (ends_on is null or ends_on >= starts_on)
);

create index if not exists idx_recurring_rules_user
  on public.recurring_rules (user_id, created_at);

-- 2. Dates already added or skipped ------------------------------------------

create table if not exists public.recurring_occurrences (
  rule_id uuid not null references public.recurring_rules(id) on delete cascade,
  occurs_on date not null,
  user_id uuid not null default auth.uid()
    references auth.users(id) on delete cascade,
  action text not null check (action in ('added', 'skipped')),
  -- The entry it added. No foreign key: deleting that entry later leaves
  -- the date handled, so it isn't added again.
  transaction_id uuid,
  created_at timestamptz not null default now(),
  primary key (rule_id, occurs_on)
);

create index if not exists idx_recurring_occurrences_user
  on public.recurring_occurrences (user_id, occurs_on);

-- Row-level security: each user sees and changes only their own -----------

alter table public.recurring_rules enable row level security;
alter table public.recurring_occurrences enable row level security;
revoke all on public.recurring_rules from anon;
revoke all on public.recurring_occurrences from anon;
grant select, insert, update, delete on public.recurring_rules to authenticated;
grant select, insert, update, delete on public.recurring_occurrences to authenticated;

drop policy if exists "users_select_own_recurring_rules" on public.recurring_rules;
drop policy if exists "users_insert_own_recurring_rules" on public.recurring_rules;
drop policy if exists "users_update_own_recurring_rules" on public.recurring_rules;
drop policy if exists "users_delete_own_recurring_rules" on public.recurring_rules;
create policy "users_select_own_recurring_rules" on public.recurring_rules
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "users_insert_own_recurring_rules" on public.recurring_rules
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "users_update_own_recurring_rules" on public.recurring_rules
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy "users_delete_own_recurring_rules" on public.recurring_rules
  for delete to authenticated using ((select auth.uid()) = user_id);

drop policy if exists "users_select_own_recurring_occurrences" on public.recurring_occurrences;
drop policy if exists "users_insert_own_recurring_occurrences" on public.recurring_occurrences;
drop policy if exists "users_update_own_recurring_occurrences" on public.recurring_occurrences;
drop policy if exists "users_delete_own_recurring_occurrences" on public.recurring_occurrences;
create policy "users_select_own_recurring_occurrences" on public.recurring_occurrences
  for select to authenticated using ((select auth.uid()) = user_id);
create policy "users_insert_own_recurring_occurrences" on public.recurring_occurrences
  for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "users_update_own_recurring_occurrences" on public.recurring_occurrences
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy "users_delete_own_recurring_occurrences" on public.recurring_occurrences
  for delete to authenticated using ((select auth.uid()) = user_id);

-- Owner checks, as 008 does for transactions --------------------------------

-- A rule's accounts, and a handled date's rule, must belong to the same
-- user. Foreign keys only check that the row exists (and bypass row-level
-- security), so without this a user who knew another user's account id
-- could point a rule at it. security definer so the check sees the row
-- whatever row-level security would show; it only reads.
create or replace function public.money_master_check_recurring_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'recurring_rules' then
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
  else
    if not exists (
      select 1 from public.recurring_rules as r
      where r.id = new.rule_id and r.user_id = new.user_id
    ) then
      raise exception 'Recurring entry % is not one of this user''s.',
        new.rule_id
        using errcode = '23503';
    end if;
  end if;
  return null;
end;
$$;

drop trigger if exists money_master_recurring_rule_owner on public.recurring_rules;
create constraint trigger money_master_recurring_rule_owner
  after insert or update of user_id, from_account_id, to_account_id
  on public.recurring_rules
  for each row
  execute function public.money_master_check_recurring_owner();

drop trigger if exists money_master_recurring_occurrence_owner on public.recurring_occurrences;
create constraint trigger money_master_recurring_occurrence_owner
  after insert or update of user_id, rule_id
  on public.recurring_occurrences
  for each row
  execute function public.money_master_check_recurring_owner();

-- 3. apply_money_mutation: everything from 007, plus the recurring kinds ----

create or replace function public.apply_money_mutation(
  p_mutation_id uuid,
  p_kind text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_inserted uuid;
  v_month date;
  v_investment_id uuid;
  v_category text;
  v_amount_text text;
  v_amount numeric;
  v_from text;
  v_to text;
  v_type text;
  v_rule_id uuid;
  v_rule_from uuid;
  v_rule_to uuid;
  v_handled uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  insert into public.money_mutation_receipts (user_id, mutation_id, mutation_kind)
  values (v_user, p_mutation_id, p_kind)
  on conflict do nothing
  returning mutation_id into v_inserted;

  if v_inserted is null then
    return jsonb_build_object('applied', false, 'duplicate', true);
  end if;

  case p_kind
    when 'money_in' then
      insert into public.transactions
        (id, type, amount, to_account_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'income', (p_payload->>'amount')::numeric,
         (p_payload->>'account_id')::uuid, p_payload->>'category',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'money_out' then
      insert into public.transactions
        (id, type, amount, from_account_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'expense', (p_payload->>'amount')::numeric,
         (p_payload->>'account_id')::uuid, p_payload->>'category',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'transfer' then
      insert into public.transactions
        (id, type, amount, from_account_id, to_account_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'transfer', (p_payload->>'amount')::numeric,
         (p_payload->>'from_account_id')::uuid,
         (p_payload->>'to_account_id')::uuid, 'Transfer',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'create_person' then
      insert into public.people (id, name, phone, note, user_id)
      values (p_mutation_id, trim(p_payload->>'name'),
              nullif(p_payload->>'phone', ''), nullif(p_payload->>'note', ''), v_user)
      on conflict (id) do nothing;

    when 'update_person' then
      update public.people set
        name = trim(p_payload->>'name'),
        phone = nullif(p_payload->>'phone', ''),
        note = nullif(p_payload->>'note', '')
      where id = (p_payload->>'person_id')::uuid and user_id = v_user;

    when 'delete_person' then
      delete from public.people
      where id = (p_payload->>'person_id')::uuid and user_id = v_user;

    when 'update_account' then
      update public.accounts set name = trim(p_payload->>'name')
      where id = (p_payload->>'account_id')::uuid and user_id = v_user;
      if coalesce((p_payload->>'adjustment_amount')::numeric, 0) > 0 then
        insert into public.transactions
          (id, type, amount, from_account_id, to_account_id, category, note, user_id, occurred_at)
        values
          (p_mutation_id,
           case when (p_payload->>'add_money')::boolean then 'income' else 'expense' end,
           (p_payload->>'adjustment_amount')::numeric,
           case when (p_payload->>'add_money')::boolean then null else (p_payload->>'account_id')::uuid end,
           case when (p_payload->>'add_money')::boolean then (p_payload->>'account_id')::uuid else null end,
           'Balance Adjustment', nullif(p_payload->>'note', ''), v_user,
           coalesce((p_payload->>'occurred_at')::timestamptz, now()));
      end if;

    when 'loan' then
      insert into public.transactions
        (id, type, amount, from_account_id, to_account_id, person_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, p_payload->>'type', (p_payload->>'amount')::numeric,
         case when p_payload->>'type' in ('lend', 'repay') then (p_payload->>'account_id')::uuid else null end,
         case when p_payload->>'type' in ('borrow', 'receive') then (p_payload->>'account_id')::uuid else null end,
         (p_payload->>'person_id')::uuid, p_payload->>'category',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'create_investment' then
      -- The investment and its first deposit share the mutation id; they
      -- live in different tables.
      v_investment_id := p_mutation_id;
      insert into public.investments (id, name, description, status, user_id)
      values (v_investment_id, trim(p_payload->>'name'),
              nullif(p_payload->>'description', ''), 'active', v_user)
      on conflict (id) do nothing;
      insert into public.transactions
        (id, type, amount, from_account_id, investment_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'invest', (p_payload->>'amount')::numeric,
         (p_payload->>'from_account_id')::uuid, v_investment_id, 'Investment',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'add_investment_funds' then
      insert into public.transactions
        (id, type, amount, from_account_id, investment_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'invest', (p_payload->>'amount')::numeric,
         (p_payload->>'from_account_id')::uuid,
         (p_payload->>'investment_id')::uuid, 'Investment',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);

    when 'investment_return' then
      insert into public.transactions
        (id, type, amount, to_account_id, investment_id, category, note, user_id, occurred_at)
      values
        (p_mutation_id, 'invest_return', (p_payload->>'amount')::numeric,
         (p_payload->>'to_account_id')::uuid,
         (p_payload->>'investment_id')::uuid, 'Investment Return',
         nullif(p_payload->>'note', ''), v_user,
         (p_payload->>'occurred_at')::timestamptz);
      if coalesce((p_payload->>'close_investment')::boolean, false) then
        update public.investments set status = 'closed'
        where id = (p_payload->>'investment_id')::uuid and user_id = v_user;
      end if;

    when 'update_transaction' then
      update public.transactions set
        amount = (p_payload->>'amount')::numeric,
        occurred_at = (p_payload->>'occurred_at')::timestamptz,
        from_account_id = nullif(p_payload->>'from_account_id', '')::uuid,
        to_account_id = nullif(p_payload->>'to_account_id', '')::uuid,
        person_id = nullif(p_payload->>'person_id', '')::uuid,
        category = nullif(p_payload->>'category', ''),
        note = nullif(p_payload->>'note', '')
      where id = (p_payload->>'transaction_id')::uuid and user_id = v_user;
      if not found then
        raise exception 'Transaction not found' using errcode = 'P0002';
      end if;

    when 'replace_budgets' then
      -- Kept for older app versions and saves queued before updating.
      v_month := (p_payload->>'month')::date;
      delete from public.budgets where user_id = v_user and month = v_month;
      insert into public.budgets (month, category, amount, user_id, updated_at)
      select v_month, key, value::numeric, v_user, now()
      from jsonb_each_text(coalesce(p_payload->'budgets', '{}'::jsonb))
      where trim(key) <> '' and value::numeric > 0;

    when 'set_budgets' then
      v_month := (p_payload->>'month')::date;
      for v_category, v_amount_text in
        select trim(key), value
        from jsonb_each_text(coalesce(p_payload->'changes', '{}'::jsonb))
      loop
        continue when v_category = '';
        v_amount := nullif(trim(coalesce(v_amount_text, '')), '')::numeric;
        if v_amount is null or v_amount <= 0 then
          delete from public.budgets
          where user_id = v_user and month = v_month and category = v_category;
        else
          update public.budgets set amount = v_amount, updated_at = now()
          where user_id = v_user and month = v_month and category = v_category;
          if not found then
            insert into public.budgets (month, category, amount, user_id, updated_at)
            values (v_month, v_category, v_amount, v_user, now())
            on conflict do nothing;
            if not found then
              -- Another save added it in the meantime.
              update public.budgets set amount = v_amount, updated_at = now()
              where user_id = v_user and month = v_month and category = v_category;
            end if;
          end if;
        end if;
      end loop;

    when 'clear_budgets' then
      delete from public.budgets
      where user_id = v_user and month = (p_payload->>'month')::date;

    when 'rename_category' then
      v_from := trim(coalesce(p_payload->>'from', ''));
      v_to := trim(coalesce(p_payload->>'to', ''));
      v_type := case p_payload->>'kind'
        when 'income' then 'income'
        when 'expense' then 'expense'
      end;
      if v_type is null or v_from = '' or v_to = '' then
        raise exception 'A category rename needs a kind and both names'
          using errcode = '22000';
      end if;

      if v_from <> v_to then
        update public.transactions set category = v_to
        where user_id = v_user and type = v_type and category = v_from;

        if v_type = 'expense' then
          -- A month budgeted under both names keeps one budget, for the sum.
          update public.budgets as target
          set amount = target.amount + source.amount, updated_at = now()
          from public.budgets as source
          where target.user_id = v_user and source.user_id = v_user
            and target.month = source.month
            and target.category = v_to and source.category = v_from;
          delete from public.budgets as source
          where source.user_id = v_user and source.category = v_from
            and exists (
              select 1 from public.budgets as target
              where target.user_id = v_user and target.month = source.month
                and target.category = v_to
            );
          update public.budgets set category = v_to, updated_at = now()
          where user_id = v_user and category = v_from;
        end if;
      end if;

    when 'create_account' then
      v_type := p_payload->>'type';
      if trim(coalesce(p_payload->>'name', '')) = '' then
        raise exception 'An account needs a name' using errcode = '22000';
      end if;
      insert into public.accounts (id, name, type, user_id)
      values (p_mutation_id, trim(p_payload->>'name'), v_type, v_user)
      on conflict (id) do nothing;
      v_amount := coalesce((p_payload->>'opening_balance')::numeric, 0);
      if v_amount > 0 then
        insert into public.transactions
          (id, type, amount, to_account_id, category, note, user_id, occurred_at)
        values
          (p_mutation_id, 'income', v_amount, p_mutation_id,
           'Balance Adjustment', 'Starting balance', v_user,
           coalesce((p_payload->>'occurred_at')::timestamptz, now()));
      end if;

    when 'archive_account' then
      if coalesce((p_payload->>'archived')::boolean, false) then
        -- The balance, as the apps work it out: money in minus money out.
        select coalesce(sum(
                 case when t.to_account_id = a.id then t.amount else 0 end
                 - case when t.from_account_id = a.id then t.amount else 0 end
               ), 0)
        into v_amount
        from public.accounts as a
        left join public.transactions as t
          on t.user_id = v_user
         and (t.to_account_id = a.id or t.from_account_id = a.id)
        where a.id = (p_payload->>'account_id')::uuid and a.user_id = v_user;
        if abs(v_amount) >= 0.005 then
          raise exception 'Move the money out of this account before archiving it'
            using errcode = '22000';
        end if;
        update public.accounts set archived_at = coalesce(archived_at, now())
        where id = (p_payload->>'account_id')::uuid and user_id = v_user;
      else
        update public.accounts set archived_at = null
        where id = (p_payload->>'account_id')::uuid and user_id = v_user;
      end if;
      if not found then
        raise exception 'Account not found' using errcode = 'P0002';
      end if;
      -- A rule can't take money from (or put it into) an archived account:
      -- pause the ones that use it. Resuming one is left to the user.
      if coalesce((p_payload->>'archived')::boolean, false) then
        update public.recurring_rules
        set paused_at = now(), updated_at = now()
        where user_id = v_user and paused_at is null
          and ((p_payload->>'account_id')::uuid in (from_account_id, to_account_id));
      end if;

    when 'update_investment' then
      if p_payload ? 'name' and trim(coalesce(p_payload->>'name', '')) = '' then
        raise exception 'An investment needs a name' using errcode = '22000';
      end if;
      if p_payload ? 'status'
         and coalesce(p_payload->>'status', '') not in ('active', 'closed') then
        raise exception 'An investment is either active or closed'
          using errcode = '22000';
      end if;
      update public.investments set
        name = case when p_payload ? 'name'
                    then trim(p_payload->>'name') else name end,
        description = case when p_payload ? 'description'
                           then nullif(trim(coalesce(p_payload->>'description', '')), '')
                           else description end,
        status = case when p_payload ? 'status'
                      then p_payload->>'status' else status end
      where id = (p_payload->>'investment_id')::uuid and user_id = v_user;
      if not found then
        raise exception 'Investment not found' using errcode = 'P0002';
      end if;

    when 'delete_investment' then
      delete from public.transactions
      where user_id = v_user and investment_id = (p_payload->>'investment_id')::uuid;
      delete from public.investments
      where user_id = v_user and id = (p_payload->>'investment_id')::uuid;

    when 'delete_transaction' then
      delete from public.transactions
      where user_id = v_user and id = (p_payload->>'transaction_id')::uuid;

    when 'create_recurring_rule' then
      insert into public.recurring_rules (
        id, user_id, type, amount, from_account_id, to_account_id, category,
        note, frequency, repeat_every, day_of_month, weekday, month_of_year,
        starts_on, ends_on, end_after, mode, paused_at, active_from
      )
      values (
        p_mutation_id, v_user, p_payload->>'type',
        (p_payload->>'amount')::numeric,
        nullif(p_payload->>'from_account_id', '')::uuid,
        nullif(p_payload->>'to_account_id', '')::uuid,
        nullif(trim(coalesce(p_payload->>'category', '')), ''),
        nullif(trim(coalesce(p_payload->>'note', '')), ''),
        p_payload->>'frequency',
        coalesce((p_payload->>'repeat_every')::integer, 1),
        (p_payload->>'day_of_month')::smallint,
        (p_payload->>'weekday')::smallint,
        (p_payload->>'month_of_year')::smallint,
        (p_payload->>'starts_on')::date,
        nullif(p_payload->>'ends_on', '')::date,
        (p_payload->>'end_after')::integer,
        coalesce(p_payload->>'mode', 'remind'),
        case when coalesce((p_payload->>'paused')::boolean, false) then now() end,
        coalesce(
          nullif(p_payload->>'active_from', '')::date,
          (p_payload->>'starts_on')::date
        )
      )
      on conflict (id) do nothing;

    when 'update_recurring_rule' then
      update public.recurring_rules set
        type = p_payload->>'type',
        amount = (p_payload->>'amount')::numeric,
        from_account_id = nullif(p_payload->>'from_account_id', '')::uuid,
        to_account_id = nullif(p_payload->>'to_account_id', '')::uuid,
        category = nullif(trim(coalesce(p_payload->>'category', '')), ''),
        note = nullif(trim(coalesce(p_payload->>'note', '')), ''),
        frequency = p_payload->>'frequency',
        repeat_every = coalesce((p_payload->>'repeat_every')::integer, 1),
        day_of_month = (p_payload->>'day_of_month')::smallint,
        weekday = (p_payload->>'weekday')::smallint,
        month_of_year = (p_payload->>'month_of_year')::smallint,
        starts_on = (p_payload->>'starts_on')::date,
        ends_on = nullif(p_payload->>'ends_on', '')::date,
        end_after = (p_payload->>'end_after')::integer,
        mode = coalesce(p_payload->>'mode', mode),
        paused_at = case
          when coalesce((p_payload->>'paused')::boolean, false)
          then coalesce(paused_at, now())
        end,
        active_from = coalesce(
          nullif(p_payload->>'active_from', '')::date,
          active_from
        ),
        updated_at = now()
      where id = (p_payload->>'rule_id')::uuid and user_id = v_user;
      if not found then
        raise exception 'Recurring entry not found' using errcode = 'P0002';
      end if;

    when 'delete_recurring_rule' then
      -- Its handled dates go with it; the entries it added stay.
      delete from public.recurring_rules
      where id = (p_payload->>'rule_id')::uuid and user_id = v_user;

    when 'skip_recurring' then
      v_rule_id := (p_payload->>'rule_id')::uuid;
      if not exists (
        select 1 from public.recurring_rules
        where id = v_rule_id and user_id = v_user
      ) then
        raise exception 'Recurring entry not found' using errcode = 'P0002';
      end if;
      insert into public.recurring_occurrences (rule_id, occurs_on, user_id, action)
      values (v_rule_id, (p_payload->>'occurs_on')::date, v_user, 'skipped')
      on conflict (rule_id, occurs_on) do nothing;

    when 'add_recurring' then
      v_rule_id := (p_payload->>'rule_id')::uuid;
      select r.type, r.from_account_id, r.to_account_id, r.category
      into v_type, v_rule_from, v_rule_to, v_category
      from public.recurring_rules as r
      where r.id = v_rule_id and r.user_id = v_user;
      if not found then
        raise exception 'Recurring entry not found' using errcode = 'P0002';
      end if;

      insert into public.recurring_occurrences
        (rule_id, occurs_on, user_id, action, transaction_id)
      values
        (v_rule_id, (p_payload->>'occurs_on')::date, v_user, 'added', p_mutation_id)
      on conflict (rule_id, occurs_on) do nothing
      returning rule_id into v_handled;

      -- Null when this date was already added or skipped (on another phone,
      -- say): then nothing more happens.
      if v_handled is not null then
        insert into public.transactions
          (id, type, amount, from_account_id, to_account_id, category, note, user_id, occurred_at)
        values
          (p_mutation_id, v_type, (p_payload->>'amount')::numeric,
           case when v_type in ('expense', 'transfer') then
             coalesce(nullif(p_payload->>'from_account_id', '')::uuid, v_rule_from)
           end,
           case when v_type in ('income', 'transfer') then
             coalesce(nullif(p_payload->>'to_account_id', '')::uuid, v_rule_to)
           end,
           case when v_type = 'transfer' then 'Transfer'
                else coalesce(nullif(trim(coalesce(p_payload->>'category', '')), ''),
                              v_category)
           end,
           nullif(trim(coalesce(p_payload->>'note', '')), ''), v_user,
           coalesce((p_payload->>'occurred_at')::timestamptz, now()));
      end if;

    else
      raise exception 'Unsupported mutation kind: %', p_kind using errcode = '22023';
  end case;

  return jsonb_build_object('applied', true, 'duplicate', false);
end;
$$;

revoke execute on function public.apply_money_mutation(uuid, text, jsonb) from public;
revoke execute on function public.apply_money_mutation(uuid, text, jsonb) from anon;
grant execute on function public.apply_money_mutation(uuid, text, jsonb) to authenticated;

commit;

-- Lets the API see the new tables straight away.
notify pgrst, 'reload schema';
