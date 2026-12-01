


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET search_path TO public;
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE TYPE "public"."expense_source" AS ENUM (
    'period',
    'fund'
);


ALTER TYPE "public"."expense_source" OWNER TO "postgres";


CREATE TYPE "public"."fund_movement_type" AS ENUM (
    'remainder_in',
    'replenishment_out',
    'deposit_in'
);


ALTER TYPE "public"."fund_movement_type" OWNER TO "postgres";


CREATE TYPE "public"."period_kind" AS ENUM (
    'monthly',
    'biweekly',
    'custom'
);


ALTER TYPE "public"."period_kind" OWNER TO "postgres";


CREATE TYPE "public"."period_status" AS ENUM (
    'open',
    'closed'
);


ALTER TYPE "public"."period_status" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."add_bucket_expense"("p_period_id" "uuid", "p_item_id" "uuid", "p_amount" numeric, "p_note" "text" DEFAULT NULL::"text", "p_date" "date" DEFAULT NULL::"date", "p_category_id" "uuid" DEFAULT NULL::"uuid") RETURNS numeric
    LANGUAGE "plpgsql"
    AS $$
declare pr periods%rowtype; it period_items%rowtype; v_cat uuid;
begin
  if p_amount is null or p_amount <= 0 then raise exception 'Monto inválido'; end if;
  select * into pr from periods where id = p_period_id;
  if not found then raise exception 'Período no encontrado'; end if;
  if pr.status = 'closed' then raise exception 'El período está cerrado'; end if;

  if p_item_id is not null then
    select * into it from period_items where id = p_item_id and period_id = p_period_id;
    if not found then raise exception 'Partida no encontrada'; end if;
    v_cat := it.category_id;
  else
    v_cat := p_category_id;
  end if;

  insert into expenses(period_id, category_id, planned_item_id, description, amount, spent_on)
  values (pr.id, v_cat, p_item_id, left(coalesce(trim(p_note), ''), 140), p_amount,
          least(greatest(coalesce(p_date, current_date), pr.start_date), pr.end_date));

  return (select coalesce(sum(amount), 0) from expenses
           where period_id = p_period_id and source = 'period'
             and planned_item_id is not distinct from p_item_id);
end $$;


ALTER FUNCTION "public"."add_bucket_expense"("p_period_id" "uuid", "p_item_id" "uuid", "p_amount" numeric, "p_note" "text", "p_date" "date", "p_category_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."add_period_item"("p_period_id" "uuid", "p_name" "text", "p_category_id" "uuid" DEFAULT NULL::"uuid", "p_planned" numeric DEFAULT 0, "p_increase_budget" boolean DEFAULT false) RETURNS "uuid"
    LANGUAGE "plpgsql"
    AS $$
declare
  pr        periods%rowtype;
  v_name    text    := trim(coalesce(p_name, ''));
  v_planned numeric := round(coalesce(p_planned, 0), 2);
  v_id      uuid;
begin
  if char_length(v_name) not between 1 and 60 then
    raise exception 'El nombre debe tener entre 1 y 60 caracteres';
  end if;
  if v_planned < 0 then
    raise exception 'El monto planificado no puede ser negativo';
  end if;

  -- Bloquea el período para serializar altas simultáneas y cambios de presupuesto.
  select * into pr from periods where id = p_period_id for update;
  if not found then raise exception 'Período no encontrado'; end if;
  if pr.status = 'closed' then
    raise exception 'El período está cerrado: reábrelo para agregar partidas';
  end if;

  if p_category_id is not null
     and not exists (select 1 from categories where id = p_category_id) then
    raise exception 'Categoría no encontrada';
  end if;

  if exists (select 1 from period_items
              where period_id = p_period_id and lower(name) = lower(v_name)) then
    raise exception 'Ya existe una partida llamada "%" en este período', v_name;
  end if;

  insert into period_items(period_id, category_id, name, planned_amount)
  values (p_period_id, p_category_id, v_name, v_planned)
  returning id into v_id;

  -- Opcional: financiar la partida con dinero adicional, aumentando el presupuesto del período.
  if p_increase_budget and v_planned > 0 then
    update periods set budget = budget + v_planned where id = p_period_id;
  end if;

  return v_id;
end $$;


ALTER FUNCTION "public"."add_period_item"("p_period_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_increase_budget" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."annual_by_category"("p_year" integer) RETURNS TABLE("name" "text", "color" "text", "icon" "text", "total" numeric)
    LANGUAGE "sql" STABLE
    AS $$
  select c.name, c.color, c.icon, sum(e.amount)
  from expenses e left join categories c on c.id = e.category_id
  where extract(year from e.spent_on) = p_year
  group by c.name, c.color, c.icon order by 4 desc
$$;


ALTER FUNCTION "public"."annual_by_category"("p_year" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."annual_monthly"("p_year" integer) RETURNS TABLE("month" integer, "spent" numeric, "budget" numeric)
    LANGUAGE "sql" STABLE
    AS $$
  select m,
    coalesce((select sum(e.amount) from expenses e
              where extract(year from e.spent_on) = p_year and extract(month from e.spent_on) = m), 0),
    coalesce((select sum(p.budget) from periods p
              where extract(year from p.start_date) = p_year and extract(month from p.start_date) = m), 0)
  from generate_series(1, 12) m
$$;


ALTER FUNCTION "public"."annual_monthly"("p_year" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."close_period"("p_period_id" "uuid", "p_send_to_fund" boolean DEFAULT true) RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare v_uid uuid := auth.uid(); s record; v_rem numeric;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));
  select * into s from period_summary where id = p_period_id and user_id = v_uid;
  if not found then raise exception 'Período no encontrado'; end if;
  if s.status = 'closed' then raise exception 'El período ya está cerrado'; end if;
  v_rem := s.budget + s.transfers_in - s.spent;
  perform set_config('app.allow_close', 'on', true);
  update periods set status = 'closed', closed_at = now(), remainder_amount = v_rem
   where id = p_period_id;
  if p_send_to_fund and v_rem > 0 then perform send_remainder_to_fund(p_period_id); end if;
  return v_rem;
end $$;


ALTER FUNCTION "public"."close_period"("p_period_id" "uuid", "p_send_to_fund" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_period"("p_name" "text", "p_kind" "public"."period_kind", "p_start" "date", "p_end" "date", "p_budget" numeric, "p_template_id" "uuid" DEFAULT NULL::"uuid") RETURNS "uuid"
    LANGUAGE "plpgsql"
    AS $$
declare v_id uuid;
begin
  insert into periods(name, kind, start_date, end_date, budget)
  values (trim(p_name), p_kind, p_start, p_end, p_budget) returning id into v_id;
  if p_template_id is not null then
    insert into period_items(period_id, category_id, name, planned_amount)
    select v_id, category_id, name, planned_amount from template_items where template_id = p_template_id;
  end if;
  return v_id;
end $$;


ALTER FUNCTION "public"."create_period"("p_name" "text", "p_kind" "public"."period_kind", "p_start" "date", "p_end" "date", "p_budget" numeric, "p_template_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_fund_movement"("p_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare v_uid uuid := auth.uid(); m fund_movements%rowtype; v_status period_status;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));
  select * into m from fund_movements where id = p_id and user_id = v_uid;
  if not found then raise exception 'Movimiento no encontrado'; end if;

  if m.type = 'replenishment_out' then
    select status into v_status from periods where id = m.period_id;
    if v_status <> 'open' then raise exception 'El período está cerrado: no se puede revertir la reposición'; end if;
    delete from fund_movements where id = p_id;

  elsif m.type = 'deposit_in' then
    if m.deposit_kind = 'initial' then
      raise exception 'El fondo inicial no se puede eliminar. Puedes editar su monto';
    end if;
    if private_fund_balance(v_uid) - m.amount < 0 then
      raise exception 'No se puede eliminar: la Caja quedaría con saldo negativo';
    end if;
    delete from fund_movements where id = p_id;

  else -- remainder_in: revierte el envío y el período vuelve a "remanente pendiente"
    if private_fund_balance(v_uid) < m.amount then
      raise exception 'La Caja no tiene saldo suficiente para revertir este remanente';
    end if;
    perform set_config('app.allow_close', 'on', true);
    update periods set remainder_sent_at = null where id = m.period_id and user_id = v_uid;
    delete from fund_movements where id = p_id;
  end if;
end $$;


ALTER FUNCTION "public"."delete_fund_movement"("p_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."deposit_to_fund"("p_amount" numeric, "p_kind" "text" DEFAULT 'extra'::"text", "p_note" "text" DEFAULT NULL::"text") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_uid uuid := auth.uid();
  v_amount numeric := round(p_amount, 2);
  v_label text;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Monto inválido'; end if;
  if p_kind not in ('initial', 'extra', 'savings') then raise exception 'Tipo de ingreso inválido'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));

  if p_kind = 'initial' then
    if exists (select 1 from fund_movements where user_id = v_uid and deposit_kind = 'initial') then
      raise exception 'El fondo inicial ya fue registrado y solo puede existir uno';
    end if;
  elsif not exists (select 1 from fund_movements where user_id = v_uid)
    and not exists (select 1 from expenses where user_id = v_uid and source = 'fund') then
    raise exception 'Tu Caja está vacía: primero registra el fondo inicial';
  end if;

  v_label := case p_kind when 'initial' then 'Fondo inicial' when 'savings' then 'Ahorro' else 'Ingreso extra' end;

  insert into fund_movements(user_id, type, amount, period_id, note, deposit_kind)
  values (v_uid, 'deposit_in', v_amount, null, left(coalesce(nullif(trim(p_note), ''), v_label), 140), p_kind);

  return private_fund_balance(v_uid);
end $$;


ALTER FUNCTION "public"."deposit_to_fund"("p_amount" numeric, "p_kind" "text", "p_note" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expenses_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare p periods%rowtype;
begin
  if tg_op = 'DELETE' then
    if old.period_id is not null and exists
       (select 1 from periods where id = old.period_id and status = 'closed') then
      raise exception 'El período está cerrado: no se pueden eliminar gastos';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and new.source <> old.source then
    raise exception 'No se puede cambiar el origen de un gasto';
  end if;

  if tg_op = 'UPDATE' and new.spent_on <> old.spent_on and new.source = 'period' then
    new.period_id := null;                      -- reasignar por la nueva fecha
  end if;

  if new.source = 'period' then
    if new.period_id is null then
      select * into p from periods
       where user_id = new.user_id and new.spent_on between start_date and end_date;
      if not found then
        raise exception 'No existe un período que contenga la fecha %', new.spent_on;
      end if;
      new.period_id := p.id;
    else
      select * into p from periods where id = new.period_id and user_id = new.user_id;
      if new.spent_on not between p.start_date and p.end_date then
        raise exception 'La fecha % queda fuera del período "%"', new.spent_on, p.name;
      end if;
    end if;
    if p.status = 'closed' then raise exception 'El período "%" está cerrado', p.name; end if;
  else
    perform pg_advisory_xact_lock(hashtext(new.user_id::text));
    if tg_op = 'INSERT' and private_fund_balance(new.user_id) < new.amount then
      raise exception 'Saldo insuficiente en la Caja General';
    end if;
    if tg_op = 'UPDATE' and private_fund_balance(new.user_id) + old.amount < new.amount then
      raise exception 'Saldo insuficiente en la Caja General';
    end if;
  end if;
  return new;
end $$;


ALTER FUNCTION "public"."expenses_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_fund_balance"() RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select private_fund_balance(auth.uid());
$$;


ALTER FUNCTION "public"."get_fund_balance"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  insert into profiles(id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)));
  insert into categories(user_id, name, icon, color) values
    (new.id, 'Alimentación', 'restaurant',     '#2E7D32'),
    (new.id, 'Transporte',   'directions_bus', '#00897B'),
    (new.id, 'Hogar',        'home',           '#558B2F'),
    (new.id, 'Servicios',    'receipt_long',   '#26A69A'),
    (new.id, 'Salud',        'health',         '#43A047'),
    (new.id, 'Educación',    'school',         '#1B5E20'),
    (new.id, 'Ocio',         'celebration',    '#66BB6A'),
    (new.id, 'Compras',      'shopping',       '#00695C'),
    (new.id, 'Otros',        'category',       '#78909C');
  return new;
end $$;


ALTER FUNCTION "public"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."period_items_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare v_status period_status;
begin
  select status into v_status from periods where id = coalesce(new.period_id, old.period_id);
  if v_status = 'closed' then
    raise exception 'El período está cerrado: no se pueden modificar sus partidas';
  end if;
  return coalesce(new, old);
end $$;


ALTER FUNCTION "public"."period_items_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."periods_guard"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    AS $$
begin
  if coalesce(current_setting('app.allow_close', true), '') <> 'on' and (
       new.status            is distinct from old.status
    or new.closed_at         is distinct from old.closed_at
    or new.remainder_amount  is distinct from old.remainder_amount
    or new.remainder_sent_at is distinct from old.remainder_sent_at) then
    raise exception 'Operación no permitida: use close_period()';
  end if;
  if old.status = 'closed' and (new.budget <> old.budget
     or new.start_date <> old.start_date or new.end_date <> old.end_date) then
    raise exception 'Un período cerrado no puede modificarse';
  end if;
  return new;
end $$;


ALTER FUNCTION "public"."periods_guard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."private_fund_balance"("uid" "uuid") RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select coalesce((select sum(case when type in ('remainder_in', 'deposit_in') then amount else -amount end)
                   from fund_movements where user_id = uid), 0)
       - coalesce((select sum(amount) from expenses where user_id = uid and source = 'fund'), 0);
$$;


ALTER FUNCTION "public"."private_fund_balance"("uid" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."reopen_period"("p_period_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_uid uuid := auth.uid();
  p periods%rowtype;
  m fund_movements%rowtype;
  v_fund numeric;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));

  select * into p from periods where id = p_period_id and user_id = v_uid for update;
  if not found then raise exception 'Período no encontrado'; end if;
  if p.status <> 'closed' then raise exception 'El período ya está abierto'; end if;

  select * into m from fund_movements
   where period_id = p_period_id and user_id = v_uid and type = 'remainder_in';

  if found then
    v_fund := private_fund_balance(v_uid);
    if v_fund < m.amount then
      raise exception 'Saldo insuficiente en Caja para revertir el remanente (disponible %, requerido %)',
        to_char(v_fund, 'FM999999990.00'), to_char(m.amount, 'FM999999990.00');
    end if;
    delete from fund_movements where id = m.id;
  end if;

  perform set_config('app.allow_close', 'on', true);
  update periods
     set status = 'open', closed_at = null, remainder_amount = null, remainder_sent_at = null
   where id = p_period_id;
end $$;


ALTER FUNCTION "public"."reopen_period"("p_period_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."replenish_from_fund"("p_period_id" "uuid", "p_amount" numeric, "p_note" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_uid uuid := auth.uid();
  v_amount numeric := round(p_amount, 2);
  s record;
  v_deficit numeric;
  v_fund numeric;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Monto inválido'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));

  select * into s from period_summary where id = p_period_id and user_id = v_uid;
  if not found then raise exception 'Período no encontrado'; end if;

  v_deficit := greatest(-(s.budget + s.transfers_in - s.spent), 0);
  v_fund := private_fund_balance(v_uid);

  if v_deficit <= 0 then
    raise exception 'El período no tiene déficit: no hay nada que reponer';
  end if;
  if v_amount > v_deficit then
    raise exception 'El monto supera el déficit del período (máximo %)', to_char(v_deficit, 'FM999999990.00');
  end if;
  if v_amount > v_fund then
    raise exception 'El monto supera el saldo disponible en la Caja General (máximo %)', to_char(v_fund, 'FM999999990.00');
  end if;

  insert into fund_movements(user_id, type, amount, period_id, note)
  values (v_uid, 'replenishment_out', v_amount, p_period_id, left(coalesce(p_note, 'Reposición a ' || s.name), 140));

  if s.status = 'closed' then                 -- mantiene coherente el saldo guardado al cierre
    perform set_config('app.allow_close', 'on', true);
    update periods set remainder_amount = (s.budget + s.transfers_in - s.spent) + v_amount where id = p_period_id;
  end if;
end $$;


ALTER FUNCTION "public"."replenish_from_fund"("p_period_id" "uuid", "p_amount" numeric, "p_note" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."replenish_limits"("p_period_id" "uuid") RETURNS TABLE("deficit" numeric, "fund" numeric, "max_amount" numeric)
    LANGUAGE "sql" STABLE
    AS $$
  select t.d, t.f, greatest(least(t.d, t.f), 0)
    from (select greatest(-(s.budget + s.transfers_in - s.spent), 0) as d,
                 get_fund_balance() as f
            from period_summary s
           where s.id = p_period_id) t
$$;


ALTER FUNCTION "public"."replenish_limits"("p_period_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."send_remainder_to_fund"("p_period_id" "uuid") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare v_uid uuid := auth.uid(); s record; v_rem numeric;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));
  select * into s from period_summary where id = p_period_id and user_id = v_uid;
  if not found then raise exception 'Período no encontrado'; end if;
  if s.status <> 'closed' then raise exception 'El período debe estar cerrado'; end if;
  if s.remainder_sent_at is not null then
    raise exception 'El remanente de este período ya fue enviado a la Caja General';
  end if;
  v_rem := s.budget + s.transfers_in - s.spent;
  if v_rem <= 0 then raise exception 'No hay remanente positivo para enviar'; end if;
  perform set_config('app.allow_close', 'on', true);
  insert into fund_movements(user_id, type, amount, period_id, note)
  values (v_uid, 'remainder_in', v_rem, p_period_id, 'Remanente de ' || s.name);
  update periods set remainder_sent_at = now() where id = p_period_id;
  return v_rem;
end $$;


ALTER FUNCTION "public"."send_remainder_to_fund"("p_period_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_bucket_total"("p_period_id" "uuid", "p_item_id" "uuid", "p_total" numeric, "p_date" "date" DEFAULT NULL::"date") RETURNS numeric
    LANGUAGE "plpgsql"
    AS $$
declare pr periods%rowtype; it period_items%rowtype; v_cat uuid;
        v_current numeric; v_excess numeric; v_date date; r record;
begin
  if p_total is null or p_total < 0 then raise exception 'Total inválido'; end if;
  select * into pr from periods where id = p_period_id;
  if not found then raise exception 'Período no encontrado'; end if;
  if pr.status = 'closed' then raise exception 'El período está cerrado'; end if;

  if p_item_id is not null then
    select * into it from period_items where id = p_item_id and period_id = p_period_id;
    if not found then raise exception 'Partida no encontrada'; end if;
    v_cat := it.category_id;
  end if;

  v_date := least(greatest(coalesce(p_date, current_date), pr.start_date), pr.end_date);
  select coalesce(sum(amount), 0) into v_current from expenses
   where period_id = p_period_id and source = 'period' and planned_item_id is not distinct from p_item_id;

  if p_total > v_current then
    insert into expenses(period_id, category_id, planned_item_id, description, amount, spent_on)
    values (pr.id, v_cat, p_item_id, 'Ajuste de total', p_total - v_current, v_date);
  elsif p_total < v_current then
    v_excess := v_current - p_total;
    for r in select id, amount from expenses
              where period_id = p_period_id and source = 'period' and planned_item_id is not distinct from p_item_id
              order by spent_on desc, created_at desc, id desc for update
    loop
      exit when v_excess <= 0;
      if r.amount <= v_excess then
        delete from expenses where id = r.id;
        v_excess := v_excess - r.amount;
      else
        update expenses set amount = r.amount - v_excess where id = r.id;
        v_excess := 0;
      end if;
    end loop;
  end if;
  return p_total;
end $$;


ALTER FUNCTION "public"."set_bucket_total"("p_period_id" "uuid", "p_item_id" "uuid", "p_total" numeric, "p_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_fund_movement"("p_id" "uuid", "p_amount" numeric, "p_note" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_uid uuid := auth.uid();
  v_amount numeric := round(p_amount, 2);
  m fund_movements%rowtype;
  s record;
  v_max numeric;
begin
  if v_uid is null then raise exception 'No autenticado'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Monto inválido'; end if;
  perform pg_advisory_xact_lock(hashtext(v_uid::text));

  select * into m from fund_movements where id = p_id and user_id = v_uid;
  if not found then raise exception 'Movimiento no encontrado'; end if;

  if m.type = 'remainder_in' then
    raise exception 'El remanente proviene del cierre del período y no se edita';

  elsif m.type = 'replenishment_out' then
    select * into s from period_summary where id = m.period_id and user_id = v_uid;
    if s.status <> 'open' then
      raise exception 'El período está cerrado: la reposición ya no se puede editar';
    end if;
    -- tope = lo que falta para cubrir el déficit SIN contar esta reposición
    v_max := m.amount - (s.budget + s.transfers_in - s.spent);
    if v_max <= 0 then
      raise exception 'El período ya no tiene déficit que cubrir con esta reposición';
    end if;
    if v_amount > v_max then
      raise exception 'El monto supera el déficit del período (máximo %)', to_char(v_max, 'FM999999990.00');
    end if;
    if v_amount > private_fund_balance(v_uid) + m.amount then
      raise exception 'El monto supera el saldo disponible en la Caja General (máximo %)',
        to_char(private_fund_balance(v_uid) + m.amount, 'FM999999990.00');
    end if;

  else -- deposit_in (el tipo de ingreso no cambia al editar)
    if private_fund_balance(v_uid) - m.amount + v_amount < 0 then
      raise exception 'La Caja quedaría con saldo negativo';
    end if;
  end if;

  update fund_movements
     set amount = v_amount,
         note = left(coalesce(nullif(trim(p_note), ''), note), 140)
   where id = p_id;
end $$;


ALTER FUNCTION "public"."update_fund_movement"("p_id" "uuid", "p_amount" numeric, "p_note" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_period_item"("p_item_id" "uuid", "p_name" "text", "p_category_id" "uuid" DEFAULT NULL::"uuid", "p_planned" numeric DEFAULT 0, "p_adjust_budget" boolean DEFAULT false) RETURNS "void"
    LANGUAGE "plpgsql"
    AS $$
declare
  it        period_items%rowtype;
  pr        periods%rowtype;
  v_name    text    := trim(coalesce(p_name, ''));
  v_planned numeric := round(coalesce(p_planned, 0), 2);
  v_delta   numeric;
begin
  if char_length(v_name) not between 1 and 60 then
    raise exception 'El nombre debe tener entre 1 y 60 caracteres';
  end if;
  if v_planned < 0 then
    raise exception 'El monto planificado no puede ser negativo';
  end if;

  -- Localiza la partida (RLS: solo las propias) y bloquea su período para serializar cambios.
  select * into it from period_items where id = p_item_id;
  if not found then raise exception 'Partida no encontrada'; end if;

  select * into pr from periods where id = it.period_id for update;
  if pr.status = 'closed' then
    raise exception 'El período está cerrado: reábrelo para editar sus partidas';
  end if;

  -- Relee la partida ya con el período bloqueado (por si cambió mientras tanto).
  select * into it from period_items where id = p_item_id for update;
  if not found then raise exception 'Partida no encontrada'; end if;

  if p_category_id is not null
     and not exists (select 1 from categories where id = p_category_id) then
    raise exception 'Categoría no encontrada';
  end if;

  if exists (select 1 from period_items
              where period_id = it.period_id and id <> it.id and lower(name) = lower(v_name)) then
    raise exception 'Ya existe una partida llamada "%" en este período', v_name;
  end if;

  -- Presupuesto del período: opcionalmente se mueve la misma diferencia que el monto planificado.
  v_delta := v_planned - it.planned_amount;
  if p_adjust_budget and v_delta <> 0 then
    if pr.budget + v_delta < 0 then
      raise exception 'El presupuesto del período no puede quedar negativo';
    end if;
    update periods set budget = budget + v_delta where id = pr.id;
  end if;

  update period_items
     set name = v_name, category_id = p_category_id, planned_amount = v_planned
   where id = it.id;

  -- Los movimientos ya registrados siguen a la partida: la categoría anual no se descuadra.
  if it.category_id is distinct from p_category_id then
    update expenses set category_id = p_category_id where planned_item_id = it.id;
  end if;
end $$;


ALTER FUNCTION "public"."update_period_item"("p_item_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_adjust_budget" boolean) OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."categories" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "name" "text" NOT NULL,
    "icon" "text" DEFAULT 'category'::"text" NOT NULL,
    "color" "text" DEFAULT '#2E7D32'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "categories_color_check" CHECK (("color" ~ '^#[0-9A-Fa-f]{6}$'::"text")),
    CONSTRAINT "categories_name_check" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 40)))
);


ALTER TABLE "public"."categories" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."expenses" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "source" "public"."expense_source" DEFAULT 'period'::"public"."expense_source" NOT NULL,
    "period_id" "uuid",
    "category_id" "uuid",
    "planned_item_id" "uuid",
    "description" "text" DEFAULT ''::"text" NOT NULL,
    "amount" numeric(14,2) NOT NULL,
    "spent_on" "date" DEFAULT CURRENT_DATE NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "expenses_amount_check" CHECK (("amount" >= (0)::numeric)),
    CONSTRAINT "expenses_check" CHECK (((("source" = 'fund'::"public"."expense_source") AND ("period_id" IS NULL)) OR ("source" = 'period'::"public"."expense_source"))),
    CONSTRAINT "expenses_description_check" CHECK (("char_length"("description") <= 140))
);


ALTER TABLE "public"."expenses" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."fund_movements" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "type" "public"."fund_movement_type" NOT NULL,
    "amount" numeric(14,2) NOT NULL,
    "period_id" "uuid",
    "note" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deposit_kind" "text",
    CONSTRAINT "fund_movements_amount_check" CHECK (("amount" > (0)::numeric)),
    CONSTRAINT "fund_movements_deposit_kind_ck" CHECK (((("type" = 'deposit_in'::"public"."fund_movement_type") AND ("deposit_kind" = ANY (ARRAY['initial'::"text", 'extra'::"text", 'savings'::"text"]))) OR (("type" <> 'deposit_in'::"public"."fund_movement_type") AND ("deposit_kind" IS NULL)))),
    CONSTRAINT "fund_movements_period_ck" CHECK (((("type" = 'deposit_in'::"public"."fund_movement_type") AND ("period_id" IS NULL)) OR (("type" <> 'deposit_in'::"public"."fund_movement_type") AND ("period_id" IS NOT NULL))))
);


ALTER TABLE "public"."fund_movements" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."period_items" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "period_id" "uuid" NOT NULL,
    "category_id" "uuid",
    "name" "text" NOT NULL,
    "planned_amount" numeric(14,2) DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "period_items_planned_amount_check" CHECK (("planned_amount" >= (0)::numeric))
);


ALTER TABLE "public"."period_items" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."periods" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "name" "text" NOT NULL,
    "kind" "public"."period_kind" DEFAULT 'monthly'::"public"."period_kind" NOT NULL,
    "start_date" "date" NOT NULL,
    "end_date" "date" NOT NULL,
    "budget" numeric(14,2) DEFAULT 0 NOT NULL,
    "status" "public"."period_status" DEFAULT 'open'::"public"."period_status" NOT NULL,
    "closed_at" timestamp with time zone,
    "remainder_amount" numeric(14,2),
    "remainder_sent_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "periods_budget_check" CHECK (("budget" >= (0)::numeric)),
    CONSTRAINT "periods_check" CHECK (("end_date" >= "start_date")),
    CONSTRAINT "periods_name_check" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 60)))
);


ALTER TABLE "public"."periods" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."period_summary" WITH ("security_invoker"='true') AS
 SELECT "p"."id",
    "p"."user_id",
    "p"."name",
    "p"."kind",
    "p"."start_date",
    "p"."end_date",
    "p"."budget",
    "p"."status",
    "p"."closed_at",
    "p"."remainder_amount",
    "p"."remainder_sent_at",
    "p"."created_at",
    COALESCE("e"."spent", (0)::numeric) AS "spent",
    COALESCE("f"."received", (0)::numeric) AS "transfers_in"
   FROM (("public"."periods" "p"
     LEFT JOIN ( SELECT "expenses"."period_id",
            "sum"("expenses"."amount") AS "spent"
           FROM "public"."expenses"
          WHERE ("expenses"."source" = 'period'::"public"."expense_source")
          GROUP BY "expenses"."period_id") "e" ON (("e"."period_id" = "p"."id")))
     LEFT JOIN ( SELECT "fund_movements"."period_id",
            "sum"("fund_movements"."amount") AS "received"
           FROM "public"."fund_movements"
          WHERE ("fund_movements"."type" = 'replenishment_out'::"public"."fund_movement_type")
          GROUP BY "fund_movements"."period_id") "f" ON (("f"."period_id" = "p"."id")));


ALTER VIEW "public"."period_summary" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "display_name" "text",
    "currency_code" "text" DEFAULT 'USD'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."template_items" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "template_id" "uuid" NOT NULL,
    "category_id" "uuid",
    "name" "text" NOT NULL,
    "planned_amount" numeric(14,2) DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "template_items_name_check" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 60))),
    CONSTRAINT "template_items_planned_amount_check" CHECK (("planned_amount" >= (0)::numeric))
);


ALTER TABLE "public"."template_items" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."templates" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "name" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "templates_name_check" CHECK ((("char_length"("name") >= 1) AND ("char_length"("name") <= 60)))
);


ALTER TABLE "public"."templates" OWNER TO "postgres";


ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_id_user_id_key" UNIQUE ("id", "user_id");



ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_user_id_name_key" UNIQUE ("user_id", "name");



ALTER TABLE ONLY "public"."expenses"
    ADD CONSTRAINT "expenses_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."fund_movements"
    ADD CONSTRAINT "fund_movements_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."period_items"
    ADD CONSTRAINT "period_items_id_user_id_key" UNIQUE ("id", "user_id");



ALTER TABLE ONLY "public"."period_items"
    ADD CONSTRAINT "period_items_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."periods"
    ADD CONSTRAINT "periods_id_user_id_key" UNIQUE ("id", "user_id");



ALTER TABLE ONLY "public"."periods"
    ADD CONSTRAINT "periods_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."periods"
    ADD CONSTRAINT "periods_user_id_daterange_excl" EXCLUDE USING "gist" ("user_id" WITH =, "daterange"("start_date", "end_date", '[]'::"text") WITH &&);



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."template_items"
    ADD CONSTRAINT "template_items_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."templates"
    ADD CONSTRAINT "templates_id_user_id_key" UNIQUE ("id", "user_id");



ALTER TABLE ONLY "public"."templates"
    ADD CONSTRAINT "templates_pkey" PRIMARY KEY ("id");



CREATE INDEX "expenses_period_id_idx" ON "public"."expenses" USING "btree" ("period_id");



CREATE INDEX "expenses_user_id_idx" ON "public"."expenses" USING "btree" ("user_id") WHERE ("source" = 'fund'::"public"."expense_source");



CREATE INDEX "expenses_user_id_spent_on_idx" ON "public"."expenses" USING "btree" ("user_id", "spent_on");



CREATE INDEX "fund_movements_user_id_created_at_idx" ON "public"."fund_movements" USING "btree" ("user_id", "created_at" DESC);



CREATE UNIQUE INDEX "fund_one_initial_per_user" ON "public"."fund_movements" USING "btree" ("user_id") WHERE ("deposit_kind" = 'initial'::"text");



CREATE UNIQUE INDEX "fund_one_remainder_per_period" ON "public"."fund_movements" USING "btree" ("user_id", "period_id") WHERE ("type" = 'remainder_in'::"public"."fund_movement_type");



CREATE INDEX "period_items_period_id_idx" ON "public"."period_items" USING "btree" ("period_id");



CREATE INDEX "template_items_template_id_idx" ON "public"."template_items" USING "btree" ("template_id");



CREATE OR REPLACE TRIGGER "trg_expenses_guard" BEFORE INSERT OR DELETE OR UPDATE ON "public"."expenses" FOR EACH ROW EXECUTE FUNCTION "public"."expenses_guard"();



CREATE OR REPLACE TRIGGER "trg_period_items_guard" BEFORE INSERT OR DELETE OR UPDATE ON "public"."period_items" FOR EACH ROW EXECUTE FUNCTION "public"."period_items_guard"();



CREATE OR REPLACE TRIGGER "trg_periods_guard" BEFORE UPDATE ON "public"."periods" FOR EACH ROW EXECUTE FUNCTION "public"."periods_guard"();



ALTER TABLE ONLY "public"."categories"
    ADD CONSTRAINT "categories_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."expenses"
    ADD CONSTRAINT "expenses_category_id_user_id_fkey" FOREIGN KEY ("category_id", "user_id") REFERENCES "public"."categories"("id", "user_id") ON DELETE SET NULL ("category_id");



ALTER TABLE ONLY "public"."expenses"
    ADD CONSTRAINT "expenses_period_id_user_id_fkey" FOREIGN KEY ("period_id", "user_id") REFERENCES "public"."periods"("id", "user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."expenses"
    ADD CONSTRAINT "expenses_planned_item_id_user_id_fkey" FOREIGN KEY ("planned_item_id", "user_id") REFERENCES "public"."period_items"("id", "user_id") ON DELETE SET NULL ("planned_item_id");



ALTER TABLE ONLY "public"."expenses"
    ADD CONSTRAINT "expenses_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."fund_movements"
    ADD CONSTRAINT "fund_movements_period_id_user_id_fkey" FOREIGN KEY ("period_id", "user_id") REFERENCES "public"."periods"("id", "user_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."fund_movements"
    ADD CONSTRAINT "fund_movements_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."period_items"
    ADD CONSTRAINT "period_items_category_id_user_id_fkey" FOREIGN KEY ("category_id", "user_id") REFERENCES "public"."categories"("id", "user_id") ON DELETE SET NULL ("category_id");



ALTER TABLE ONLY "public"."period_items"
    ADD CONSTRAINT "period_items_period_id_user_id_fkey" FOREIGN KEY ("period_id", "user_id") REFERENCES "public"."periods"("id", "user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."period_items"
    ADD CONSTRAINT "period_items_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."periods"
    ADD CONSTRAINT "periods_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."template_items"
    ADD CONSTRAINT "template_items_category_id_user_id_fkey" FOREIGN KEY ("category_id", "user_id") REFERENCES "public"."categories"("id", "user_id") ON DELETE SET NULL ("category_id");



ALTER TABLE ONLY "public"."template_items"
    ADD CONSTRAINT "template_items_template_id_user_id_fkey" FOREIGN KEY ("template_id", "user_id") REFERENCES "public"."templates"("id", "user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."template_items"
    ADD CONSTRAINT "template_items_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."templates"
    ADD CONSTRAINT "templates_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE "public"."categories" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "categories_delete" ON "public"."categories" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "categories_insert" ON "public"."categories" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "categories_select" ON "public"."categories" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "categories_update" ON "public"."categories" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."expenses" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "expenses_delete" ON "public"."expenses" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "expenses_insert" ON "public"."expenses" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "expenses_select" ON "public"."expenses" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "expenses_update" ON "public"."expenses" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."fund_movements" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "fund_movements_select" ON "public"."fund_movements" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."period_items" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "period_items_delete" ON "public"."period_items" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "period_items_insert" ON "public"."period_items" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "period_items_select" ON "public"."period_items" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "period_items_update" ON "public"."period_items" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."periods" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "periods_delete" ON "public"."periods" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "periods_insert" ON "public"."periods" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "periods_select" ON "public"."periods" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "periods_update" ON "public"."periods" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles_select" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "id"));



CREATE POLICY "profiles_update" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "id"));



ALTER TABLE "public"."template_items" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "template_items_delete" ON "public"."template_items" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "template_items_insert" ON "public"."template_items" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "template_items_select" ON "public"."template_items" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "template_items_update" ON "public"."template_items" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."templates" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "templates_delete" ON "public"."templates" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "templates_insert" ON "public"."templates" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "templates_select" ON "public"."templates" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "templates_update" ON "public"."templates" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."add_bucket_expense"("p_period_id" "uuid", "p_item_id" "uuid", "p_amount" numeric, "p_note" "text", "p_date" "date", "p_category_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."add_bucket_expense"("p_period_id" "uuid", "p_item_id" "uuid", "p_amount" numeric, "p_note" "text", "p_date" "date", "p_category_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."add_bucket_expense"("p_period_id" "uuid", "p_item_id" "uuid", "p_amount" numeric, "p_note" "text", "p_date" "date", "p_category_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."add_period_item"("p_period_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_increase_budget" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."add_period_item"("p_period_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_increase_budget" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."add_period_item"("p_period_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_increase_budget" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."annual_by_category"("p_year" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."annual_by_category"("p_year" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."annual_by_category"("p_year" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."annual_monthly"("p_year" integer) TO "anon";
GRANT ALL ON FUNCTION "public"."annual_monthly"("p_year" integer) TO "authenticated";
GRANT ALL ON FUNCTION "public"."annual_monthly"("p_year" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."close_period"("p_period_id" "uuid", "p_send_to_fund" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."close_period"("p_period_id" "uuid", "p_send_to_fund" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."close_period"("p_period_id" "uuid", "p_send_to_fund" boolean) TO "service_role";



GRANT ALL ON FUNCTION "public"."create_period"("p_name" "text", "p_kind" "public"."period_kind", "p_start" "date", "p_end" "date", "p_budget" numeric, "p_template_id" "uuid") TO "anon";
GRANT ALL ON FUNCTION "public"."create_period"("p_name" "text", "p_kind" "public"."period_kind", "p_start" "date", "p_end" "date", "p_budget" numeric, "p_template_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."create_period"("p_name" "text", "p_kind" "public"."period_kind", "p_start" "date", "p_end" "date", "p_budget" numeric, "p_template_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."delete_fund_movement"("p_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_fund_movement"("p_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."delete_fund_movement"("p_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."deposit_to_fund"("p_amount" numeric, "p_kind" "text", "p_note" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."deposit_to_fund"("p_amount" numeric, "p_kind" "text", "p_note" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."deposit_to_fund"("p_amount" numeric, "p_kind" "text", "p_note" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."expenses_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."expenses_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."expenses_guard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_fund_balance"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_fund_balance"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."get_fund_balance"() TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "service_role";



GRANT ALL ON FUNCTION "public"."period_items_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."period_items_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."period_items_guard"() TO "service_role";



GRANT ALL ON FUNCTION "public"."periods_guard"() TO "anon";
GRANT ALL ON FUNCTION "public"."periods_guard"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."periods_guard"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."private_fund_balance"("uid" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."private_fund_balance"("uid" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."reopen_period"("p_period_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."reopen_period"("p_period_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."reopen_period"("p_period_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."replenish_from_fund"("p_period_id" "uuid", "p_amount" numeric, "p_note" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."replenish_from_fund"("p_period_id" "uuid", "p_amount" numeric, "p_note" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."replenish_from_fund"("p_period_id" "uuid", "p_amount" numeric, "p_note" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."replenish_limits"("p_period_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."replenish_limits"("p_period_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."replenish_limits"("p_period_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."send_remainder_to_fund"("p_period_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."send_remainder_to_fund"("p_period_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."send_remainder_to_fund"("p_period_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."set_bucket_total"("p_period_id" "uuid", "p_item_id" "uuid", "p_total" numeric, "p_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_bucket_total"("p_period_id" "uuid", "p_item_id" "uuid", "p_total" numeric, "p_date" "date") TO "authenticated";
GRANT ALL ON FUNCTION "public"."set_bucket_total"("p_period_id" "uuid", "p_item_id" "uuid", "p_total" numeric, "p_date" "date") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_fund_movement"("p_id" "uuid", "p_amount" numeric, "p_note" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_fund_movement"("p_id" "uuid", "p_amount" numeric, "p_note" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_fund_movement"("p_id" "uuid", "p_amount" numeric, "p_note" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."update_period_item"("p_item_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_adjust_budget" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_period_item"("p_item_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_adjust_budget" boolean) TO "authenticated";
GRANT ALL ON FUNCTION "public"."update_period_item"("p_item_id" "uuid", "p_name" "text", "p_category_id" "uuid", "p_planned" numeric, "p_adjust_budget" boolean) TO "service_role";



GRANT ALL ON TABLE "public"."categories" TO "anon";
GRANT ALL ON TABLE "public"."categories" TO "authenticated";
GRANT ALL ON TABLE "public"."categories" TO "service_role";



GRANT ALL ON TABLE "public"."expenses" TO "anon";
GRANT ALL ON TABLE "public"."expenses" TO "authenticated";
GRANT ALL ON TABLE "public"."expenses" TO "service_role";



GRANT ALL ON TABLE "public"."fund_movements" TO "anon";
GRANT ALL ON TABLE "public"."fund_movements" TO "authenticated";
GRANT ALL ON TABLE "public"."fund_movements" TO "service_role";



GRANT ALL ON TABLE "public"."period_items" TO "anon";
GRANT ALL ON TABLE "public"."period_items" TO "authenticated";
GRANT ALL ON TABLE "public"."period_items" TO "service_role";



GRANT ALL ON TABLE "public"."periods" TO "anon";
GRANT ALL ON TABLE "public"."periods" TO "authenticated";
GRANT ALL ON TABLE "public"."periods" TO "service_role";



GRANT ALL ON TABLE "public"."period_summary" TO "anon";
GRANT ALL ON TABLE "public"."period_summary" TO "authenticated";
GRANT ALL ON TABLE "public"."period_summary" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."template_items" TO "anon";
GRANT ALL ON TABLE "public"."template_items" TO "authenticated";
GRANT ALL ON TABLE "public"."template_items" TO "service_role";



GRANT ALL ON TABLE "public"."templates" TO "anon";
GRANT ALL ON TABLE "public"."templates" TO "authenticated";
GRANT ALL ON TABLE "public"."templates" TO "service_role";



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







