-- Money Master: rename, describe, reopen and close investments. Run once in
-- the Supabase SQL editor, after 006_manage_accounts.sql. Safe to run again.
-- It includes everything 004, 005 and 006 changed in apply_money_mutation
-- (and 006's two schema changes, which are skipped when already there), so
-- running it after 003 alone also applies them.
--
-- Adds one mutation kind to apply_money_mutation:
--
-- * update_investment: payload {investment_id, name?, description?,
--   status?}. Only the keys present change, so reopening an investment
--   doesn't undo a rename made on another phone. An empty description
--   clears it. status is 'active' or 'closed'; anything else, or an empty
--   name, is refused (SQLSTATE 22000). A missing investment raises P0002.
--
-- Apps work without this script: they write the investments table directly
-- for the same change.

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

    else
      raise exception 'Unsupported mutation kind: %', p_kind using errcode = '22023';
  end case;

  return jsonb_build_object('applied', true, 'duplicate', false);
end;
$$;

revoke execute on function public.apply_money_mutation(uuid, text, jsonb) from public;
revoke execute on function public.apply_money_mutation(uuid, text, jsonb) from anon;
grant execute on function public.apply_money_mutation(uuid, text, jsonb) to authenticated;
