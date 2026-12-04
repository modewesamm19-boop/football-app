-- Open player slots for a confirmed pitch booking.

create table if not exists public.open_matches (
  id uuid primary key default gen_random_uuid(),
  booking_id text not null unique,
  organizer_id uuid not null references auth.users(id) on delete cascade,
  pitch_id bigint not null references public.pitches(id) on delete cascade,
  booking_date date not null,
  booking_time text not null,
  format smallint not null check (format in (5, 7)),
  price_per_player integer not null check (price_per_player > 0),
  status text not null default 'open' check (status in ('open', 'full', 'cancelled')),
  created_at timestamptz not null default now()
);

create table if not exists public.open_match_players (
  match_id uuid not null references public.open_matches(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null,
  position text,
  joined_at timestamptz not null default now(),
  primary key (match_id, user_id)
);

alter table public.open_matches enable row level security;
alter table public.open_match_players enable row level security;

grant select on public.open_matches to authenticated;
grant select on public.open_match_players to authenticated;

drop policy if exists open_matches_authenticated_read on public.open_matches;
create policy open_matches_authenticated_read
on public.open_matches for select to authenticated using (true);

drop policy if exists open_match_players_authenticated_read on public.open_match_players;
create policy open_match_players_authenticated_read
on public.open_match_players for select to authenticated using (true);

create or replace function public.create_open_match(p_booking_id text, p_format smallint)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_pitch_id bigint;
  v_booking_date date;
  v_booking_time text;
  v_player_name text;
  v_player_position text;
  v_match_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Sign in before creating a match.' using errcode = '28000';
  end if;
  if p_format not in (5, 7) then
    raise exception 'Choose a five or seven player lineup.' using errcode = '22023';
  end if;
  if exists (select 1 from public.open_matches where booking_id = p_booking_id) then
    raise exception 'This booking already has an open match.' using errcode = '23505';
  end if;

  select b.pitch_id, b.booking_date::date, left(b.booking_time::text, 5), pp.display_name, pp.position
    into v_pitch_id, v_booking_date, v_booking_time, v_player_name, v_player_position
  from public.bookings b
  join public.player_profiles pp on pp.id = b.user_id
  where b.id::text = p_booking_id
    and b.user_id = auth.uid()
    and b.status = 'approved'
    and b.booking_date::date >= current_date;

  if v_pitch_id is null then
    raise exception 'An upcoming confirmed booking and player profile are required.' using errcode = 'P0001';
  end if;

  insert into public.open_matches (
    booking_id, organizer_id, pitch_id, booking_date, booking_time,
    format, price_per_player, status
  ) values (
    p_booking_id, auth.uid(), v_pitch_id, v_booking_date, v_booking_time,
    p_format, ceil(20000::numeric / p_format)::integer, 'open'
  ) returning id into v_match_id;

  insert into public.open_match_players (match_id, user_id, display_name, position)
  values (v_match_id, auth.uid(), v_player_name, v_player_position);

  return v_match_id;
end;
$$;

create or replace function public.join_open_match(p_match_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_match public.open_matches%rowtype;
  v_player_name text;
  v_player_position text;
  v_count integer;
begin
  if auth.uid() is null then
    raise exception 'Sign in before joining a match.' using errcode = '28000';
  end if;

  select * into v_match
  from public.open_matches
  where id = p_match_id
  for update;

  if not found or v_match.status <> 'open' or v_match.booking_date < current_date then
    raise exception 'This match is no longer open.' using errcode = 'P0001';
  end if;
  if v_match.organizer_id = auth.uid() then
    raise exception 'You already organized this match.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.open_match_players where match_id = p_match_id and user_id = auth.uid()) then
    raise exception 'You already joined this match.' using errcode = '23505';
  end if;

  select display_name, position into v_player_name, v_player_position
  from public.player_profiles where id = auth.uid();
  if v_player_name is null then
    raise exception 'Complete your player profile before joining.' using errcode = 'P0001';
  end if;

  select count(*) into v_count from public.open_match_players where match_id = p_match_id;
  if v_count >= v_match.format then
    update public.open_matches set status = 'full' where id = p_match_id;
    raise exception 'This match is already full.' using errcode = 'P0001';
  end if;

  insert into public.open_match_players (match_id, user_id, display_name, position)
  values (p_match_id, auth.uid(), v_player_name, v_player_position);

  if v_count + 1 >= v_match.format then
    update public.open_matches set status = 'full' where id = p_match_id;
  end if;
end;
$$;

create or replace function public.leave_open_match(p_match_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_match public.open_matches%rowtype;
begin
  select * into v_match
  from public.open_matches
  where id = p_match_id
  for update;
  if not found or v_match.status not in ('open', 'full') then
    raise exception 'This match cannot be changed.' using errcode = 'P0001';
  end if;
  if v_match.organizer_id = auth.uid() then
    raise exception 'The organizer cannot leave their own match.' using errcode = 'P0001';
  end if;

  delete from public.open_match_players
  where match_id = p_match_id and user_id = auth.uid();
  if not found then
    raise exception 'You have not joined this match.' using errcode = 'P0001';
  end if;
  update public.open_matches set status = 'open' where id = p_match_id and status = 'full';
end;
$$;

create or replace function public.cancel_open_match(p_match_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.open_matches
  set status = 'cancelled'
  where id = p_match_id
    and organizer_id = auth.uid()
    and status in ('open', 'full');
  if not found then
    raise exception 'You cannot cancel this match.' using errcode = 'P0001';
  end if;
end;
$$;

revoke all on function public.create_open_match(text, smallint) from public;
revoke all on function public.join_open_match(uuid) from public;
revoke all on function public.leave_open_match(uuid) from public;
revoke all on function public.cancel_open_match(uuid) from public;
grant execute on function public.create_open_match(text, smallint) to authenticated;
grant execute on function public.join_open_match(uuid) to authenticated;
grant execute on function public.leave_open_match(uuid) to authenticated;
grant execute on function public.cancel_open_match(uuid) to authenticated;

notify pgrst, 'reload schema';
