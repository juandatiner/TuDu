-- Cupones de descuento (mockup: "¿Tienes un cupón?" en el pago).
-- El descuento lo pone tudu: sale de su comisión, nunca del neto del aliado.
create table if not exists public.coupons (
  id bigint generated always as identity primary key,
  code text not null unique check (code = upper(code) and code ~ '^[A-Z0-9_-]{3,20}$'),
  kind text not null check (kind in ('percent', 'fixed')),
  value integer not null check (value > 0),
  max_discount integer check (max_discount is null or max_discount > 0),
  min_amount integer not null default 0,
  max_uses integer check (max_uses is null or max_uses > 0),
  uses integer not null default 0,
  first_service_only boolean not null default false,
  expires_at timestamptz,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint coupons_percent_range check (kind <> 'percent' or value <= 100)
);

create table if not exists public.coupon_redemptions (
  id bigint generated always as identity primary key,
  coupon_id bigint not null references public.coupons(id) on delete cascade,
  user_email text not null,
  service_request_id bigint not null unique references public.services_in_search(id) on delete cascade,
  discount integer not null,
  created_at timestamptz not null default now(),
  unique (coupon_id, user_email)
);

alter table public.services_in_search
  add column if not exists coupon_id bigint references public.coupons(id),
  add column if not exists discount integer not null default 0;

alter table public.coupons enable row level security;
alter table public.coupon_redemptions enable row level security;
