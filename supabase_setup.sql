-- Strawberry & Chocolate World — Supabase setup
-- Run the whole script in Supabase SQL Editor after enabling Anonymous Sign-Ins.
create extension if not exists pgcrypto;

create table if not exists public.play_rooms (
  id uuid primary key default gen_random_uuid(),
  room_code text not null unique,
  created_by uuid not null,
  mission text,
  created_at timestamptz not null default now()
);
create table if not exists public.play_room_members (
  room_id uuid not null references public.play_rooms(id) on delete cascade,
  user_id uuid not null,
  nickname text not null check (char_length(nickname) between 1 and 24),
  joined_at timestamptz not null default now(),
  primary key(room_id,user_id)
);
create table if not exists public.play_messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.play_rooms(id) on delete cascade,
  user_id uuid not null,
  nickname text not null,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create table if not exists public.play_memories (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.play_rooms(id) on delete cascade,
  user_id uuid not null,
  nickname text not null,
  body text not null check (char_length(body) between 1 and 700),
  created_at timestamptz not null default now()
);

alter table public.play_rooms enable row level security;
alter table public.play_room_members enable row level security;
alter table public.play_messages enable row level security;
alter table public.play_memories enable row level security;

create or replace function public.is_room_member(p_room_id uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from play_room_members where room_id=p_room_id and user_id=auth.uid()); $$;

create or replace function public.create_play_room(p_nickname text)
returns table(room_id uuid, room_code text)
language plpgsql security definer set search_path=public
as $$
declare v_id uuid; v_code text;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if char_length(trim(p_nickname)) not between 1 and 24 then raise exception 'Nickname must be 1-24 characters'; end if;
 loop
   v_code := upper(substr(encode(gen_random_bytes(8),'hex'),1,8));
   exit when not exists(select 1 from play_rooms where play_rooms.room_code=v_code);
 end loop;
 insert into play_rooms(room_code,created_by) values(v_code,auth.uid()) returning id into v_id;
 insert into play_room_members(room_id,user_id,nickname) values(v_id,auth.uid(),trim(p_nickname));
 return query select v_id,v_code;
end $$;

create or replace function public.join_play_room(p_room_code text,p_nickname text)
returns table(room_id uuid, room_code text)
language plpgsql security definer set search_path=public
as $$
declare v_id uuid; v_code text;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if char_length(trim(p_nickname)) not between 1 and 24 then raise exception 'Nickname must be 1-24 characters'; end if;
 select id,play_rooms.room_code into v_id,v_code from play_rooms where play_rooms.room_code=upper(trim(p_room_code));
 if v_id is null then raise exception 'Room not found'; end if;
 if (select count(*) from play_room_members where play_room_members.room_id=v_id)>=2
    and not exists(select 1 from play_room_members where play_room_members.room_id=v_id and user_id=auth.uid()) then
   raise exception 'This room already has two players';
 end if;
 insert into play_room_members(room_id,user_id,nickname) values(v_id,auth.uid(),trim(p_nickname))
 on conflict(room_id,user_id) do update set nickname=excluded.nickname;
 return query select v_id,v_code;
end $$;

create policy "members can read their rooms" on public.play_rooms for select to authenticated using (public.is_room_member(id));
create policy "members can update room mission" on public.play_rooms for update to authenticated using (public.is_room_member(id)) with check (public.is_room_member(id));
create policy "members can read members" on public.play_room_members for select to authenticated using (public.is_room_member(room_id));
create policy "members can read messages" on public.play_messages for select to authenticated using (public.is_room_member(room_id));
create policy "members can send own messages" on public.play_messages for insert to authenticated with check (public.is_room_member(room_id) and user_id=auth.uid());
create policy "members can read memories" on public.play_memories for select to authenticated using (public.is_room_member(room_id));
create policy "members can add own memories" on public.play_memories for insert to authenticated with check (public.is_room_member(room_id) and user_id=auth.uid());

grant usage on schema public to anon, authenticated;
grant select, update on public.play_rooms to authenticated;
grant select on public.play_room_members to authenticated;
grant select, insert on public.play_messages to authenticated;
grant select, insert on public.play_memories to authenticated;
grant execute on function public.create_play_room(text) to authenticated;
grant execute on function public.join_play_room(text,text) to authenticated;

-- Enable realtime for the shared tables.
do $$ begin
  alter publication supabase_realtime add table public.play_messages;
exception when duplicate_object then null;
when others then
  if sqlerrm not like '%already member%' then raise; end if;
end $$;
do $$ begin
  alter publication supabase_realtime add table public.play_memories;
exception when duplicate_object then null;
when others then
  if sqlerrm not like '%already member%' then raise; end if;
end $$;
do $$ begin
  alter publication supabase_realtime add table public.play_rooms;
exception when duplicate_object then null;
when others then
  if sqlerrm not like '%already member%' then raise; end if;
end $$;
