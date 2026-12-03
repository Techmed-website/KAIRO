-- Operation 100 checkout: the website's op100-pay Edge Function records what is being bought here, creates a
-- pending public.orders row (product_id 'operation-100') and sends the student to Paystack. When pay-verify or
-- pay-webhook marks that order paid, the trigger below enrols the student. A failure never blocks the payment
-- record: it is stored on the op100 order for the founder to fix (op100_admin_enrol).

create table if not exists cbt.op100_orders (
  reference    text primary key,                 -- public.orders.reference
  user_id      uuid not null references cbt.profiles(id),
  kind         text not null check (kind in ('join','upgrade','reentry')),
  subjects     text[] not null,
  price_type   text not null check (price_type in ('member','public')),
  amount       int not null check (amount > 0),
  status       text not null default 'pending' check (status in ('pending','enrolled','failed')),
  error        text,
  created_at   timestamptz not null default now(),
  processed_at timestamptz
);
create index if not exists op100_orders_user on cbt.op100_orders (user_id, created_at desc);
alter table cbt.op100_orders enable row level security;

create or replace function cbt._op100_process_order(p_reference text)
returns text language plpgsql security definer set search_path = cbt, pg_temp as $$
declare o cbt.op100_orders;
begin
  select * into o from cbt.op100_orders where reference = p_reference for update;
  if o.reference is null or o.status = 'enrolled' then return coalesce(o.status, 'unknown'); end if;
  begin
    perform cbt._op100_enrol(o.user_id, o.subjects, o.price_type, o.amount, o.kind);
    update cbt.op100_orders set status = 'enrolled', error = null, processed_at = now() where reference = o.reference;
    return 'enrolled';
  exception when others then
    update cbt.op100_orders set status = 'failed', error = sqlerrm, processed_at = now() where reference = o.reference;
    insert into cbt.audit_log (action, entity, entity_id, diff)
    values ('op100_order_failed', 'op100_order', o.reference, jsonb_build_object('error', sqlerrm, 'user', o.user_id));
    return 'failed';
  end;
end $$;
revoke execute on function cbt._op100_process_order(text) from public, anon, authenticated;

create or replace function cbt._op100_order_paid_trigger() returns trigger
language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  if new.product_id = 'operation-100' and new.status = 'paid' and old.status is distinct from 'paid' then
    perform cbt._op100_process_order(new.reference);
  end if;
  return null;
end $$;
revoke execute on function cbt._op100_order_paid_trigger() from public, anon, authenticated;

do $$ begin
  if to_regclass('public.orders') is not null then
    execute 'create or replace trigger op100_order_paid after update of status on public.orders
             for each row execute function cbt._op100_order_paid_trigger()';
  end if;
end $$;

-- The KAIRO return page polls this after Paystack: the caller's own order only.
create or replace function cbt.op100_order_status(p_reference text)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare o cbt.op100_orders;
begin
  select * into o from cbt.op100_orders where reference = p_reference and user_id = auth.uid();
  if o.reference is null then raise exception 'order not found' using errcode = 'P0002'; end if;
  return jsonb_build_object('reference', o.reference, 'kind', o.kind, 'status', o.status, 'amount', o.amount,
                            'subjects', to_jsonb(o.subjects), 'error', case when o.status = 'failed' then o.error end);
end $$;
revoke execute on function cbt.op100_order_status(text) from public, anon;
grant execute on function cbt.op100_order_status(text) to authenticated;

-- Founder: retry an order that failed (e.g. the student had not accepted the rules yet).
create or replace function cbt.op100_admin_retry_order(p_reference text)
returns text language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_admin();
  update cbt.op100_orders set status = 'pending' where reference = p_reference and status = 'failed';
  return cbt._op100_process_order(p_reference);
end $$;
revoke execute on function cbt.op100_admin_retry_order(text) from public, anon;
grant execute on function cbt.op100_admin_retry_order(text) to authenticated;

grant select, insert on cbt.op100_orders to service_role;
grant select on cbt.op100_enrolments, cbt.op100_rule_acceptances to service_role;
