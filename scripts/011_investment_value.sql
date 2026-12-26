-- Money Master: what an investment is worth today (a DPS balance, shares at
-- today's price), for the investment detail screen in the phone app. Run
-- once in the Supabase SQL editor, after 010_recurring.sql (and 008/009 if
-- you use them). Safe to run again.
--
-- Without this script the app works as before: the detail screen, its
-- history and every other action work, and only "Update value" says it
-- needs this update.
--
-- 1. Two columns on investments:
--    * current_value: what the investment is worth, as the user last typed
--      it (0 or more). Only an estimate: it never changes an account
--      balance, and it isn't income or spending.
--    * value_as_of: the calendar day that value is from. Both are set
--      together or both are empty (a check makes sure).
--    The apps compare the value with the money put in (invested minus
--    returned) up to that day, and show the difference as an estimated
--    profit or loss "as of" it. Closed investments keep their real profit
--    or loss; the value isn't used for them.
--
-- 2. apply_money_mutation gets one kind:
--    * set_investment_value: payload {investment_id, current_value,
--      value_as_of}. current_value null clears both columns; otherwise
--      value_as_of ('2026-12-26') is required. A value below 0 or a value
--      without its date is refused (SQLSTATE 22000), a missing investment
--      raises P0002. It sets the values (never adds to them), so a retry is
--      harmless, and it only touches the caller's own investment.
--    Everything 004-010 put in apply_money_mutation is kept as it was,
--    including the recurring kinds and archive_account pausing their rules.
--
-- 3. restore_backup (from 009) is replaced by the same function that also
--    brings back an investment's value and its date from a backup. Nothing
--    else in it changes. (Running 009 again afterwards would only drop that.)
--
-- 008's owner checks are untouched: no foreign key changes, and the update
-- is limited to user_id = auth.uid() like every other kind. Every write
-- still goes through money_mutation_receipts, so a mutation id that was
-- already applied is a no-op.

begin;

do $$
begin
  if to_regclass('public.money_mutation_receipts') is null then
    raise exception
      'Run scripts/003_performance_security.sql first (then 004-010).';
  end if;
  if to_regclass('public.recurring_rules') is null then
    raise exception
      'Run scripts/010_recurring.sql first: this script keeps what it '
      'added to apply_money_mutation.';
  end if;
end;
$$;

-- 1. The value and its date ---------------------------------------------------

alter table public.investments
  add column if not exists current_value numeric;
alter table public.investments
  add column if not exists value_as_of date;

alter table public.investments
  drop constraint if exists investments_current_value_check;
alter table public.investments
  add constraint investments_current_value_check
  check (current_value is null or current_value >= 0);

alter table public.investments
  drop constraint if exists investments_value_as_of_check;
alter table public.investments
  add constraint investments_value_as_of_check
  check ((current_value is null) = (value_as_of is null));

-- 2. apply_money_mutation: everything from 010, plus set_investment_value ---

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

    when 'set_investment_value' then
      v_amount := nullif(trim(coalesce(p_payload->>'current_value', '')), '')::numeric;
      if v_amount is not null and v_amount < 0 then
        raise exception 'An investment''s value can''t be below 0'
          using errcode = '22000';
      end if;
      if v_amount is not null
         and nullif(trim(coalesce(p_payload->>'value_as_of', '')), '') is null then
        raise exception 'An investment''s value needs the date it is from'
          using errcode = '22000';
      end if;
      update public.investments set
        current_value = v_amount,
        value_as_of = case when v_amount is null then null
                           else (p_payload->>'value_as_of')::date end
      where id = (p_payload->>'investment_id')::uuid and user_id = v_user;
      if not found then
        raise exception 'Investment not found' using errcode = 'P0002';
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

-- 3. restore_backup: 009's, with the value and its date ------------------------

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

  -- A value comes back only with its date (and never below 0), so an odd
  -- row in a file can't break the investments_value_as_of_check.
  insert into public.investments (
    id, name, description, status, current_value, value_as_of, created_at,
    user_id
  )
  select r.id, r.name, nullif(r.description, ''),
         coalesce(r.status, 'active'),
         case when r.value_as_of is not null and r.current_value >= 0
              then r.current_value end,
         case when r.value_as_of is not null and r.current_value >= 0
              then r.value_as_of end,
         coalesce(r.created_at, now()), v_user
  from jsonb_to_recordset(coalesce(p_backup->'investments', '[]'::jsonb)) as r(
    id uuid,
    name text,
    description text,
    status text,
    current_value numeric,
    value_as_of date,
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

commit;

-- Lets the API see the new columns straight away.
notify pgrst, 'reload schema';
