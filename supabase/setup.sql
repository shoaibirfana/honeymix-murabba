/* =====================================================================
   Honey Mix Murabba: Supabase database setup
   Paste this whole file into Supabase > SQL Editor > New query > Run.
   Safe to run once on a new, empty project.

   Logins (create them in Authentication > Users > Add user, tick
   "Auto Confirm User"):
     hakeemmushtaq@honeymix.app  -> admin   (sees everything + balance)
     awais@honeymix.app          -> user    (enters data, no balance)
     general@honeymix.app        -> viewer  (today's parcels, production, stock)
   On the website they log in with only the first part (hakeemmushtaq).
   Any other account gets no access at all.
   ===================================================================== */

/* ---------- Pakistan date helper ---------- */
create or replace function public.pk_today() returns date
language sql stable set search_path = public as $$
  select (now() at time zone 'Asia/Karachi')::date
$$;

/* ---------- 1. Users and roles ---------- */
create table public.profiles (
  id         uuid primary key references auth.users(id) on delete cascade,
  username   text not null unique,
  role       text not null check (role in ('admin', 'user', 'viewer')),
  created_at timestamptz not null default now()
);

create or replace function public.role_for_username(u text) returns text
language sql immutable as $$
  select case lower(u)
    when 'hakeemmushtaq' then 'admin'
    when 'awais'         then 'user'
    when 'general'       then 'viewer'
  end
$$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uname text := lower(split_part(new.email, '@', 1));
  r     text := public.role_for_username(uname);
begin
  if r is not null then
    insert into public.profiles (id, username, role) values (new.id, uname, r)
    on conflict (id) do nothing;
  end if;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

/* users that were created before this script ran */
insert into public.profiles (id, username, role)
select id, lower(split_part(email, '@', 1)), public.role_for_username(split_part(email, '@', 1))
from auth.users
where public.role_for_username(split_part(email, '@', 1)) is not null
on conflict (id) do nothing;

create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid()
$$;

create or replace function public.need_role(variadic allowed text[]) returns text
language plpgsql stable security definer set search_path = public as $$
declare r text := public.my_role();
begin
  if r is null or not (r = any(allowed)) then
    raise exception 'You do not have permission for this';
  end if;
  return r;
end;
$$;

/* ---------- 2. Products ---------- */
create table public.ingredients (
  id   serial primary key,
  name text not null unique,
  kind text not null default 'base' check (kind in ('base', 'topping')),
  sort int not null default 0
);
insert into public.ingredients (name, kind, sort) values
  ('Saib','base',1), ('Bahi','base',2), ('Harir','base',3), ('Gagor','base',4),
  ('Amla','base',5), ('Honey','base',6), ('Badam','topping',7), ('Kishmish','topping',8);

create table public.pack_types (
  id        serial primary key,
  name      text not null unique,
  weight_kg numeric(6,3) not null check (weight_kg > 0),
  sort      int not null default 0
);
insert into public.pack_types (name, weight_kg, sort) values
  ('Dabi 1/2 kg', 0.5, 1), ('Dabi 1 Pao', 0.25, 2);

/* ---------- 3. Mix Murabba production ---------- */
create table public.productions (
  id              bigserial primary key,
  production_date date not null default public.pk_today(),
  notes           text,
  created_by      uuid references auth.users(id),
  created_at      timestamptz not null default now()
);
create table public.production_ingredients (
  id            bigserial primary key,
  production_id bigint not null references public.productions(id) on delete cascade,
  ingredient_id int not null references public.ingredients(id),
  quantity_kg   numeric(10,3) not null check (quantity_kg > 0),
  unique (production_id, ingredient_id)
);
create table public.production_outputs (
  id            bigserial primary key,
  production_id bigint not null references public.productions(id) on delete cascade,
  pack_type_id  int not null references public.pack_types(id),
  packs_made    int not null check (packs_made > 0),
  unique (production_id, pack_type_id)
);

/* ---------- 4. Parcels ---------- */
create table public.parcels (
  id                bigserial primary key,
  sent_date         date not null default public.pk_today(),
  parcel_no         text unique,
  customer_name     text,
  city              text,
  phone             text,
  total_price       numeric(12,2) check (total_price >= 0),
  delivery_charge   numeric(12,2) check (delivery_charge >= 0),
  status            text not null default 'in_process'
                    check (status in ('in_process', 'delivered', 'returned')),
  received_amount   numeric(12,2) not null default 0 check (received_amount >= 0),
  status_updated_at timestamptz,
  status_updated_by uuid references auth.users(id),
  created_by        uuid references auth.users(id),
  created_at        timestamptz not null default now(),
  check (status <> 'returned' or received_amount = 0)
);
create index parcels_date_idx   on public.parcels (sent_date);
create index parcels_status_idx on public.parcels (status);

create table public.parcel_items (
  id           bigserial primary key,
  parcel_id    bigint not null references public.parcels(id),
  item_type    text not null check (item_type in ('mix', 'other')),
  pack_type_id int references public.pack_types(id),
  description  text,
  quantity     numeric(10,2) not null default 1 check (quantity > 0),
  price        numeric(12,2) check (price >= 0),
  check ((item_type = 'mix'   and pack_type_id is not null)
      or (item_type = 'other' and description is not null))
);
create index parcel_items_parcel_idx on public.parcel_items (parcel_id);

/* saved parcels and their items can never be deleted */
create or replace function public.block_delete() returns trigger
language plpgsql as $$
begin
  raise exception 'Saved parcels cannot be deleted';
end;
$$;
create trigger parcels_no_delete      before delete on public.parcels      for each row execute function public.block_delete();
create trigger parcel_items_no_delete before delete on public.parcel_items for each row execute function public.block_delete();

/* ---------- 5. Expenses ---------- */
create table public.expenses (
  id           bigserial primary key,
  expense_date date not null default public.pk_today(),
  description  text not null,
  amount       numeric(12,2) not null check (amount > 0),
  created_by   uuid references auth.users(id) default auth.uid(),
  created_at   timestamptz not null default now()
);
create index expenses_date_idx on public.expenses (expense_date);

/* ---------- 6. Row level security ---------- */
alter table public.profiles               enable row level security;
alter table public.ingredients            enable row level security;
alter table public.pack_types             enable row level security;
alter table public.productions            enable row level security;
alter table public.production_ingredients enable row level security;
alter table public.production_outputs     enable row level security;
alter table public.parcels                enable row level security;
alter table public.parcel_items           enable row level security;
alter table public.expenses               enable row level security;

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
grant select on all tables in schema public to authenticated;
grant insert, delete on public.expenses to authenticated;
grant delete on public.productions to authenticated;
grant usage on all sequences in schema public to authenticated;

create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.my_role() = 'admin');

create policy ingredients_read on public.ingredients for select to authenticated using (public.my_role() is not null);
create policy pack_types_read  on public.pack_types  for select to authenticated using (public.my_role() is not null);
create policy productions_read on public.productions for select to authenticated using (public.my_role() is not null);
create policy prod_ing_read    on public.production_ingredients for select to authenticated using (public.my_role() is not null);
create policy prod_out_read    on public.production_outputs     for select to authenticated using (public.my_role() is not null);
create policy productions_delete on public.productions for delete to authenticated using (public.my_role() = 'admin');

create policy parcels_read      on public.parcels      for select to authenticated using (public.my_role() in ('admin', 'user'));
create policy parcel_items_read on public.parcel_items for select to authenticated using (public.my_role() in ('admin', 'user'));

create policy expenses_read   on public.expenses for select to authenticated using (public.my_role() in ('admin', 'user'));
create policy expenses_insert on public.expenses for insert to authenticated
  with check (public.my_role() in ('admin', 'user') and created_by = auth.uid());
create policy expenses_delete on public.expenses for delete to authenticated using (public.my_role() = 'admin');

/* ---------- 7. Functions the website calls ---------- */

/* stock of Mix Murabba packs: made minus sent (returned parcels come back) */
create or replace function public.pack_stock()
returns table (pack_type_id int, name text, weight_kg numeric, made bigint, sent numeric, left_qty numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user', 'viewer');
  return query
  select pt.id, pt.name, pt.weight_kg,
         coalesce((select sum(po.packs_made) from production_outputs po where po.pack_type_id = pt.id), 0)::bigint,
         coalesce((select sum(pi.quantity) from parcel_items pi join parcels p on p.id = pi.parcel_id
                   where pi.pack_type_id = pt.id and pi.item_type = 'mix' and p.status <> 'returned'), 0),
         coalesce((select sum(po.packs_made) from production_outputs po where po.pack_type_id = pt.id), 0)
       - coalesce((select sum(pi.quantity) from parcel_items pi join parcels p on p.id = pi.parcel_id
                   where pi.pack_type_id = pt.id and pi.item_type = 'mix' and p.status <> 'returned'), 0)
  from pack_types pt order by pt.sort;
end;
$$;

/* adds items to a parcel, checking Mix Murabba stock */
create or replace function public._add_items(p_parcel bigint, p_items jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  it jsonb; t text; pack int; qty numeric; pr numeric; d text; avail numeric; pname text;
begin
  perform pg_advisory_xact_lock(4242);
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    t    := it->>'type';
    qty  := coalesce(nullif(it->>'quantity', '')::numeric, 1);
    pr   := nullif(it->>'price', '')::numeric;
    if t = 'mix' then
      pack := (it->>'pack_type_id')::int;
      select s.left_qty, s.name into avail, pname from public.pack_stock() s where s.pack_type_id = pack;
      if pname is null then raise exception 'Unknown pack'; end if;
      if qty > avail then
        raise exception 'Only % of % in stock. Add new production first.', avail, pname;
      end if;
      insert into parcel_items (parcel_id, item_type, pack_type_id, quantity, price)
      values (p_parcel, 'mix', pack, qty, pr);
    elsif t = 'other' then
      d := nullif(trim(it->>'description'), '');
      if d is null then raise exception 'Write the item detail for Other product'; end if;
      insert into parcel_items (parcel_id, item_type, description, quantity, price)
      values (p_parcel, 'other', d, qty, pr);
    else
      raise exception 'Unknown item type';
    end if;
  end loop;
  update parcels set total_price = (select sum(price) from parcel_items where parcel_id = p_parcel)
  where id = p_parcel;
end;
$$;
revoke all on function public._add_items(bigint, jsonb) from public, anon, authenticated;

create or replace function public.create_parcel(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare
  new_id bigint;
  v_no text := nullif(trim(p->>'parcel_no'), '');
  v_name text := nullif(trim(p->>'customer_name'), '');
  v_city text := nullif(trim(p->>'city'), '');
  v_phone text := nullif(trim(p->>'phone'), '');
  v_del numeric := nullif(p->>'delivery_charge', '')::numeric;
  v_items jsonb := coalesce(p->'items', '[]'::jsonb);
begin
  perform public.need_role('admin', 'user');
  if v_no is null and v_name is null and v_city is null and v_phone is null
     and v_del is null and jsonb_array_length(v_items) = 0 then
    raise exception 'Fill at least one box to save the parcel';
  end if;
  insert into parcels (parcel_no, customer_name, city, phone, delivery_charge, created_by)
  values (v_no, v_name, v_city, v_phone, v_del, auth.uid())
  returning id into new_id;
  perform public._add_items(new_id, v_items);
  return new_id;
end;
$$;

/* fill empty boxes later. user: only empty boxes. admin: can correct anything */
create or replace function public.fill_parcel(p_id bigint, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  r text := public.need_role('admin', 'user');
  old parcels%rowtype;
  has_items boolean;
  v_items jsonb := coalesce(p->'items', '[]'::jsonb);
begin
  select * into old from parcels where id = p_id for update;
  if not found then raise exception 'Parcel not found'; end if;
  select exists (select 1 from parcel_items where parcel_id = p_id) into has_items;

  if r = 'admin' then
    update parcels set
      parcel_no       = case when p ? 'parcel_no'       then nullif(trim(p->>'parcel_no'), '')       else parcel_no end,
      customer_name   = case when p ? 'customer_name'   then nullif(trim(p->>'customer_name'), '')   else customer_name end,
      city            = case when p ? 'city'            then nullif(trim(p->>'city'), '')            else city end,
      phone           = case when p ? 'phone'           then nullif(trim(p->>'phone'), '')           else phone end,
      delivery_charge = case when p ? 'delivery_charge' then nullif(p->>'delivery_charge', '')::numeric else delivery_charge end
    where id = p_id;
  else
    update parcels set
      parcel_no       = coalesce(parcel_no,       nullif(trim(p->>'parcel_no'), '')),
      customer_name   = coalesce(customer_name,   nullif(trim(p->>'customer_name'), '')),
      city            = coalesce(city,            nullif(trim(p->>'city'), '')),
      phone           = coalesce(phone,           nullif(trim(p->>'phone'), '')),
      delivery_charge = coalesce(delivery_charge, nullif(p->>'delivery_charge', '')::numeric)
    where id = p_id;
    if has_items and jsonb_array_length(v_items) > 0 then
      raise exception 'Items are already filled and locked. Ask admin to correct them.';
    end if;
  end if;

  if jsonb_array_length(v_items) > 0 then
    perform public._add_items(p_id, v_items);
  end if;
end;
$$;

/* delivered (with money) / returned. user: only while in process */
create or replace function public.set_parcel_status(p_id bigint, p_status text, p_amount numeric default 0)
returns void
language plpgsql security definer set search_path = public as $$
declare
  r text := public.need_role('admin', 'user');
  cur text;
begin
  select status into cur from parcels where id = p_id for update;
  if cur is null then raise exception 'Parcel not found'; end if;
  if r <> 'admin' and cur <> 'in_process' then
    raise exception 'This parcel is already %. Only admin can change it.', cur;
  end if;
  if p_status not in ('in_process', 'delivered', 'returned') then
    raise exception 'Unknown status';
  end if;
  update parcels set
    status = p_status,
    received_amount = case when p_status = 'delivered' then coalesce(p_amount, 0) else 0 end,
    status_updated_at = now(),
    status_updated_by = auth.uid()
  where id = p_id;
end;
$$;

/* parcels that still have empty boxes */
create or replace function public.incomplete_parcels() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user');
  return coalesce((
    select jsonb_agg(to_jsonb(p) || jsonb_build_object('item_count',
             (select count(*) from parcel_items i where i.parcel_id = p.id)) order by p.id desc)
    from parcels p
    where p.parcel_no is null or p.customer_name is null or p.city is null
       or p.delivery_charge is null
       or not exists (select 1 from parcel_items i where i.parcel_id = p.id)
  ), '[]'::jsonb);
end;
$$;

/* today's parcels, short form (everyone, including viewer) */
create or replace function public.today_parcels() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user', 'viewer');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', p.id, 'parcel_no', p.parcel_no, 'customer_name', p.customer_name,
      'city', p.city, 'status', p.status,
      'items', (select string_agg(case when i.item_type = 'mix'
                   then trim(to_char(i.quantity, 'FM999990.##')) || ' x ' || pt.name
                   else trim(to_char(i.quantity, 'FM999990.##')) || ' x ' || i.description end, ', ' order by i.id)
                from parcel_items i left join pack_types pt on pt.id = i.pack_type_id
                where i.parcel_id = p.id)
    ) order by p.id desc)
    from parcels p where p.sent_date = public.pk_today()
  ), '[]'::jsonb);
end;
$$;

/* home counters */
create or replace function public.home_counts() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user', 'viewer');
  return jsonb_build_object(
    'sent_today',  (select count(*) from parcels where sent_date = public.pk_today()),
    'in_process',  (select count(*) from parcels where status = 'in_process'),
    'returned',    (select count(*) from parcels where status = 'returned'),
    'incomplete',  (select count(*) from parcels p where p.parcel_no is null or p.customer_name is null
                      or p.city is null or p.delivery_charge is null
                      or not exists (select 1 from parcel_items i where i.parcel_id = p.id))
  );
end;
$$;

/* money: + money received, - delivery charges, - expenses (ADMIN ONLY) */
create or replace function public.ledger(p_from date default null, p_to date default null)
returns table (entry_date date, entry_type text, description text, amount numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin');
  return query
  select * from (
    select p.sent_date, 'Delivery charge'::text,
           coalesce(p.customer_name, p.parcel_no, 'Parcel ' || p.id) || coalesce(', ' || p.city, ''),
           -p.delivery_charge
      from parcels p where coalesce(p.delivery_charge, 0) > 0
    union all
    select (p.status_updated_at at time zone 'Asia/Karachi')::date, 'Parcel money',
           coalesce(p.customer_name, p.parcel_no, 'Parcel ' || p.id) || coalesce(', ' || p.city, ''),
           p.received_amount
      from parcels p where p.status = 'delivered' and p.received_amount > 0
    union all
    select e.expense_date, 'Expense', e.description, -e.amount from expenses e
  ) l(entry_date, entry_type, description, amount)
  where (p_from is null or l.entry_date >= p_from) and (p_to is null or l.entry_date <= p_to)
  order by l.entry_date desc, l.amount desc;
end;
$$;

create or replace function public.money_summary() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t date := public.pk_today();
begin
  perform public.need_role('admin');
  return jsonb_build_object(
    'balance',        (select coalesce(sum(amount), 0) from public.ledger()),
    'today_in',       (select coalesce(sum(amount), 0) from public.ledger(t, t) where entry_type = 'Parcel money'),
    'today_delivery', (select coalesce(-sum(amount), 0) from public.ledger(t, t) where entry_type = 'Delivery charge'),
    'today_expenses', (select coalesce(-sum(amount), 0) from public.ledger(t, t) where entry_type = 'Expense')
  );
end;
$$;

/* admin daily report */
create or replace function public.daily_report(p_from date, p_to date)
returns table (sent_date date, sent bigint, delivered bigint, returned bigint, pending bigint,
               money_in numeric, delivery numeric, net numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin');
  return query
  select p.sent_date, count(*),
         count(*) filter (where p.status = 'delivered'),
         count(*) filter (where p.status = 'returned'),
         count(*) filter (where p.status = 'in_process'),
         coalesce(sum(p.received_amount), 0),
         coalesce(sum(p.delivery_charge), 0),
         coalesce(sum(p.received_amount), 0) - coalesce(sum(p.delivery_charge), 0)
  from parcels p
  where p.sent_date between p_from and p_to
  group by p.sent_date order by p.sent_date desc;
end;
$$;

/* new Mix Murabba production */
create or replace function public.create_production(p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare new_id bigint; it jsonb; n int := 0;
begin
  perform public.need_role('admin', 'user');
  insert into productions (notes, created_by) values (nullif(trim(p->>'notes'), ''), auth.uid())
  returning id into new_id;
  for it in select * from jsonb_array_elements(coalesce(p->'ingredients', '[]'::jsonb)) loop
    if coalesce(nullif(it->>'kg', '')::numeric, 0) > 0 then
      insert into production_ingredients (production_id, ingredient_id, quantity_kg)
      values (new_id, (it->>'ingredient_id')::int, (it->>'kg')::numeric);
      n := n + 1;
    end if;
  end loop;
  for it in select * from jsonb_array_elements(coalesce(p->'outputs', '[]'::jsonb)) loop
    if coalesce(nullif(it->>'packs', '')::int, 0) > 0 then
      insert into production_outputs (production_id, pack_type_id, packs_made)
      values (new_id, (it->>'pack_type_id')::int, (it->>'packs')::int);
      n := n + 1;
    end if;
  end loop;
  if n = 0 then raise exception 'Enter ingredients used or dabis made'; end if;
  return new_id;
end;
$$;

create or replace function public.production_log(p_limit int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user', 'viewer');
  return coalesce((
    select jsonb_agg(x order by x.production_date desc, x.id desc) from (
      select pr.id, pr.production_date, pr.notes,
        (select string_agg(i.name || ' ' || trim(to_char(pi.quantity_kg, 'FM999990.###')), ', ' order by i.sort)
           from production_ingredients pi join ingredients i on i.id = pi.ingredient_id
          where pi.production_id = pr.id) as ingredients,
        (select jsonb_object_agg(po.pack_type_id, po.packs_made)
           from production_outputs po where po.production_id = pr.id) as outputs
      from productions pr order by pr.production_date desc, pr.id desc limit p_limit
    ) x
  ), '[]'::jsonb);
end;
$$;

create or replace function public.ingredient_usage(p_from date, p_to date)
returns table (ingredient text, kg numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.need_role('admin', 'user', 'viewer');
  return query
  select i.name, coalesce(sum(pi.quantity_kg) filter (where pr.id is not null), 0)
  from ingredients i
  left join production_ingredients pi on pi.ingredient_id = i.id
  left join productions pr on pr.id = pi.production_id and pr.production_date between p_from and p_to
  group by i.name, i.sort order by i.sort;
end;
$$;

/* only logged-in users may call functions */
revoke execute on all functions in schema public from public, anon;
grant execute on function
  public.pk_today(), public.my_role(), public.pack_stock(),
  public.create_parcel(jsonb), public.fill_parcel(bigint, jsonb),
  public.set_parcel_status(bigint, text, numeric), public.incomplete_parcels(),
  public.today_parcels(), public.home_counts(), public.ledger(date, date),
  public.money_summary(), public.daily_report(date, date),
  public.create_production(jsonb), public.production_log(int),
  public.ingredient_usage(date, date)
to authenticated;
