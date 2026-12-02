-- TCG Value · base de datos en Supabase
-- Pega TODO este archivo en Supabase > SQL Editor > New query y pulsa Run. Se puede ejecutar más de una vez.
--
-- Diseño:
--  * Cada tienda es independiente: nadie ve datos de otra tienda (Row Level Security).
--  * Una persona puede pertenecer a una o varias tiendas (dueño o empleado).
--  * Los datos de la app (operaciones, stock, movimientos, clientes, gastos) se guardan como
--    registros JSON con su tienda, su id y la fecha del último cambio, para sincronizar
--    varios dispositivos sin perder nada.
--  * Nada se borra de verdad: un borrado es una marca. Y cada cambio guarda la versión anterior
--    en "historial", así queda la trazabilidad completa durante años.

create extension if not exists pgcrypto;

-- ============ tiendas y miembros ============
create table if not exists public.tiendas (
  id uuid primary key default gen_random_uuid(),
  nombre text not null check (length(trim(nombre)) > 0),
  plan text not null default 'starter',
  creada timestamptz not null default now()
);

create table if not exists public.miembros (
  tienda_id uuid not null references public.tiendas(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  rol text not null default 'dueño' check (rol in ('dueño','empleado')),
  creado timestamptz not null default now(),
  primary key (tienda_id, user_id)
);

create or replace function public.es_miembro(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.miembros where tienda_id = t and user_id = auth.uid())
$$;

create or replace function public.es_dueno(t uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.miembros where tienda_id = t and user_id = auth.uid() and rol = 'dueño')
$$;

alter table public.tiendas enable row level security;
alter table public.miembros enable row level security;

drop policy if exists tiendas_ver on public.tiendas;
create policy tiendas_ver on public.tiendas for select using (public.es_miembro(id));
drop policy if exists tiendas_editar on public.tiendas;
create policy tiendas_editar on public.tiendas for update using (public.es_dueno(id));

drop policy if exists miembros_ver on public.miembros;
create policy miembros_ver on public.miembros for select using (user_id = auth.uid() or public.es_miembro(tienda_id));

-- Crear una tienda: la crea y te hace dueño, todo de una vez.
create or replace function public.crear_tienda(nombre text) returns uuid
language plpgsql security definer set search_path = public as $$
declare t uuid;
begin
  if auth.uid() is null then raise exception 'Hay que iniciar sesión'; end if;
  insert into public.tiendas(nombre) values (trim(nombre)) returning id into t;
  insert into public.miembros(tienda_id, user_id, rol) values (t, auth.uid(), 'dueño');
  return t;
end $$;
revoke all on function public.crear_tienda(text) from public, anon;
grant execute on function public.crear_tienda(text) to authenticated;

-- ============ historial de cambios (trazabilidad) ============
create table if not exists public.historial (
  n bigserial primary key,
  tabla text not null,
  tienda_id uuid not null references public.tiendas(id) on delete cascade,
  registro_id text not null,
  data jsonb not null,
  deleted boolean not null,
  version_de timestamptz not null,
  por uuid,
  guardado timestamptz not null default now()
);
create index if not exists historial_registro on public.historial (tienda_id, tabla, registro_id);
alter table public.historial enable row level security;
drop policy if exists historial_ver on public.historial;
create policy historial_ver on public.historial for select using (public.es_miembro(tienda_id));
-- (sin políticas de insertar/editar/borrar: solo lo escribe el sistema)

create or replace function public.tocar() returns trigger
language plpgsql as $$
begin
  new.updated_at := clock_timestamp();
  new.updated_by := auth.uid();
  return new;
end $$;

create or replace function public.guardar_version() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.data is distinct from new.data or old.deleted is distinct from new.deleted then
    insert into public.historial(tabla, tienda_id, registro_id, data, deleted, version_de, por)
    values (tg_table_name, old.tienda_id, old.id, old.data, old.deleted, old.updated_at, old.updated_by);
  end if;
  return new;
end $$;

-- ============ datos de la app ============
do $$
declare t text;
begin
  foreach t in array array['operaciones','lotes','movimientos','clientes','gastos'] loop
    execute format($f$
      create table if not exists public.%1$I (
        tienda_id uuid not null references public.tiendas(id) on delete cascade,
        id text not null,
        data jsonb not null,
        deleted boolean not null default false,
        updated_at timestamptz not null default clock_timestamp(),
        updated_by uuid,
        primary key (tienda_id, id)
      );
      create index if not exists %1$s_cambios on public.%1$I (tienda_id, updated_at);
      alter table public.%1$I enable row level security;
      drop policy if exists ver on public.%1$I;
      create policy ver on public.%1$I for select using (public.es_miembro(tienda_id));
      drop policy if exists crear on public.%1$I;
      create policy crear on public.%1$I for insert with check (public.es_miembro(tienda_id));
      drop policy if exists cambiar on public.%1$I;
      create policy cambiar on public.%1$I for update using (public.es_miembro(tienda_id)) with check (public.es_miembro(tienda_id));
      drop trigger if exists tocar on public.%1$I;
      create trigger tocar before insert or update on public.%1$I for each row execute function public.tocar();
      drop trigger if exists version on public.%1$I;
      create trigger version before update on public.%1$I for each row execute function public.guardar_version();
    $f$, t);
  end loop;
end $$;

-- Los movimientos de stock son un registro contable: no se pueden marcar como borrados.
create or replace function public.movimiento_fijo() returns trigger
language plpgsql as $$
begin
  if new.deleted then raise exception 'Los movimientos de stock no se borran: se anulan'; end if;
  return new;
end $$;
drop trigger if exists fijo on public.movimientos;
create trigger fijo before insert or update on public.movimientos for each row execute function public.movimiento_fijo();
