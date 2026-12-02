-- Many clubs: anyone can start their own book club at /c/<address>.
--
-- * Every club's things (members, shelf, votes, chat, log, likes, the look) carry a club_id.
-- * Clubs are private: only a club's members can read its rows (the old "anyone can read" is gone).
-- * Signing in: every browser gets a Supabase Auth user (an anonymous one for now; email sign-in can
--   upgrade the same user later). Typing your name + secret code links that user to your member row
--   (private.logins), and the database checks that link with auth.uid().
-- * Joining: the admin shares an invite link (/c/<address>?join=<code>); people pick a name + code.
-- * The original club (ours) becomes club #1 at /c/book-club. Its members keep their codes, and a
--   browser that was signed in the old way gets moved over without typing anything (claim_old_session).

create extension if not exists pgcrypto with schema extensions;

-- ---------- the one-club functions go (all replaced below) ----------
drop function public.login(text, text);
drop function public.me(text);
drop function public.logout(text);
drop function public.setup_profile(text, text, text);
drop function public.set_vote(text, bigint, int);
drop function public.add_note(text, bigint, text);
drop function public.send_message(text, text);
drop function public.withdraw_book(text);
drop function public.member_for_token(text);
drop function public.add_book_internal(smallint, text, text, text, text, int, text, text);
drop function public.approve_book(text, bigint, int);
drop function public.pull_book(text, bigint);
drop function public.close_round(text);
drop function public.set_member_code(text, text);
drop function public.smash_like(text, int);
drop function public.archive_love_notes();
drop function public.set_look(text, text, text, text, text, text);
drop function private.member_id_for(text);
drop function private.open_round();
drop function private.require_admin(text);
drop function private.member_name(smallint);
drop function private.add_log(smallint, text, text);
drop function private.sys_msg(smallint, text);

-- ---------- clubs ----------
create table public.clubs (
  id int generated always as identity primary key,
  slug text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$'),
  invite_code text not null,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index clubs_created_by on public.clubs (created_by);
alter table public.clubs enable row level security;   -- no policies: read through the functions below
revoke all on public.clubs from anon, authenticated;

-- random codes without look-alike letters (no i, l, o, 0, 1)
create function private.rand_code(n int) returns text
language sql volatile set search_path = '' as $$
  select string_agg(substr('abcdefghjkmnpqrstuvwxyz23456789', 1 + (get_byte(x.b, i) % 31), 1), '' order by i)
    from (select extensions.gen_random_bytes(n) as b) x, generate_series(0, n - 1) i
$$;

-- our club: Love Notes have been saved since 2026-11-15, so that's its birthday
insert into public.clubs (slug, invite_code, created_at)
values ('book-club', private.rand_code(10), timestamptz '2026-11-15 12:00:00 America/Los_Angeles');

-- ---------- every club thing gets a club_id (existing rows belong to club #1) ----------
do $$
declare t text; c int := (select id from public.clubs where slug = 'book-club');
begin
  foreach t in array array['members','rounds','books','votes','notes','messages','log','saying_likes','love_notes'] loop
    execute format('alter table public.%I add column club_id int references public.clubs(id) on delete cascade', t);
    execute format('update public.%I set club_id = %s', t, c);
    execute format('alter table public.%I alter column club_id set not null', t);
  end loop;
end $$;

-- member ids get room to grow (smallint tops out at 32,767 members across every club)
alter table public.members alter column id type int;
alter table private.member_secrets alter column member_id type int;
alter table private.sessions alter column member_id type int;
alter table public.books alter column member_id type int;
alter table public.votes alter column member_id type int;
alter table public.notes alter column member_id type int;
alter table public.messages alter column member_id type int;
alter table public.log alter column member_id type int;
alter table public.saying_likes alter column member_id type int;

-- names are unique inside a club (not across clubs); colors are handed out by setup_profile
alter table public.members drop constraint members_name_key;
alter table public.members drop constraint members_color_key;
create unique index members_club_name on public.members (club_id, lower(name));
alter table public.members add column removed_at timestamptz;   -- the admin took them out of the club

-- one open shelf per club; a club with no page limit has max_pages = null
drop index public.rounds_one_open;
create unique index rounds_one_open on public.rounds (club_id) where status = 'open';
alter table public.rounds alter column max_pages drop not null;
alter table public.rounds alter column max_pages drop default;

alter table public.love_notes drop constraint love_notes_pkey;
alter table public.love_notes add primary key (club_id, day);

create index books_club on public.books (club_id, status);
create index votes_club on public.votes (club_id);
create index notes_book on public.notes (book_id);
create index messages_club on public.messages (club_id, created_at desc);
create index log_club on public.log (club_id, created_at desc);
create index saying_likes_club on public.saying_likes (club_id, day);

-- the look: one row per club
alter table public.club_look add column club_id int references public.clubs(id) on delete cascade;
update public.club_look set club_id = (select id from public.clubs where slug = 'book-club');
alter table public.club_look drop constraint club_look_pkey;
alter table public.club_look drop column id;
alter table public.club_look alter column club_id set not null;
alter table public.club_look add primary key (club_id);
alter table public.club_look alter column tagline set default '';

-- ---------- who is signed in as whom ----------
-- one row per (browser's auth user, member). A browser can be in several clubs at once.
create table private.logins (
  user_id uuid not null references auth.users(id) on delete cascade,
  member_id int not null references public.members(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, member_id)
);
create index logins_member on private.logins (member_id);

-- a one-time "pick a new code" link the admin can hand someone who forgot theirs
alter table private.member_secrets add column reset_hash text;
alter table private.member_secrets add column reset_expires timestamptz;

-- ---------- helpers ----------
create function private.uid() returns uuid
language plpgsql stable set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Your browser isn''t signed in yet. Refresh the page and try again.'; end if;
  return auth.uid();
end $$;

-- the member this browser is signed in as in a club (null if none)
create function private.my_member(p_club int) returns int
language sql stable security definer set search_path = '' as $$
  select m.id from private.logins l join public.members m on m.id = l.member_id
   where l.user_id = auth.uid() and m.club_id = p_club and m.removed_at is null
   order by l.created_at desc limit 1
$$;

-- used by every read rule: is this browser a member of that club?
create function private.is_member(p_club int) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.logins l join public.members m on m.id = l.member_id
                  where l.user_id = (select auth.uid()) and m.club_id = p_club and m.removed_at is null)
$$;

create function private.me(p_club int) returns int
language plpgsql stable security definer set search_path = '' as $$
declare v int := private.my_member(p_club);
begin
  if v is null then raise exception 'You need to sign in first.'; end if;
  return v;
end $$;

create function private.require_admin(p_club int) returns int
language plpgsql stable security definer set search_path = '' as $$
declare v int := private.me(p_club);
begin
  if not (select is_admin from public.members where id = v) then raise exception 'That''s an admin thing.'; end if;
  return v;
end $$;

create function private.open_round(p_club int) returns public.rounds
language plpgsql stable security definer set search_path = '' as $$
declare r public.rounds;
begin
  select * into r from public.rounds where club_id = p_club and status = 'open';
  if not found then raise exception 'The shelf is closed right now.'; end if;
  return r;
end $$;

-- secret codes: lowercase letters and numbers, everything else is a space
create or replace function private.norm_code(p text) returns text
language sql immutable as $$
  select trim(regexp_replace(lower(coalesce(p,'')), '[^a-z0-9]+', ' ', 'g'))
$$;

create function private.check_name(p text) returns text
language plpgsql immutable as $$
declare v text := regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g');
begin
  if v = '' then raise exception 'Type your name first.'; end if;
  if char_length(v) > 24 then raise exception 'Keep your name to 24 characters or fewer.'; end if;
  return v;
end $$;

create function private.set_code(p_member int, p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare c text := private.norm_code(p_code); n text := (select lower(name) from public.members where id = p_member);
begin
  if char_length(c) < 6 then raise exception 'Make your secret code at least 6 letters long (two silly words work great).'; end if;
  if c = private.norm_code(n) then raise exception 'Your secret code can''t just be your name.'; end if;
  insert into private.member_secrets (member_id, code_hash)
       values (p_member, extensions.crypt(c, extensions.gen_salt('bf', 8)))
  on conflict (member_id) do update set code_hash = excluded.code_hash, failed_attempts = 0, locked_until = null,
                                        reset_hash = null, reset_expires = null;
  delete from private.logins where member_id = p_member;   -- a new code signs them out everywhere else
end $$;

-- link this browser to a member (and drop any other member it was signed in as in the same club)
create function private.sign_in_as(p_member int) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.uid(); c int := (select club_id from public.members where id = p_member);
begin
  delete from private.logins l using public.members m
   where l.user_id = u and m.id = l.member_id and m.club_id = c and m.id <> p_member;
  insert into private.logins (user_id, member_id) values (u, p_member) on conflict do nothing;
end $$;

create function private.member_name(p_id int) returns text
language sql stable security definer set search_path = '' as $$
  select name from public.members where id = p_id;
$$;

create function private.add_log(p_club int, p_member int, p_kind text, p_text text) returns void
language sql security definer set search_path = '' as $$
  insert into public.log (club_id, member_id, kind, text) values (p_club, p_member, p_kind, p_text);
$$;

create function private.sys_msg(p_club int, p_member int, p_text text) returns void
language sql security definer set search_path = '' as $$
  insert into public.messages (club_id, member_id, kind, body) values (p_club, p_member, 'system', left(p_text, 500));
$$;

create function private.club_by_slug(p_slug text) returns public.clubs
language plpgsql stable security definer set search_path = '' as $$
declare c public.clubs;
begin
  select * into c from public.clubs where slug = lower(trim(coalesce(p_slug, '')));
  if not found then raise exception 'There''s no club at that address.'; end if;
  return c;
end $$;

-- ---------- read rules: a club's things are for its members only ----------
do $$
declare t text;
begin
  foreach t in array array['members','rounds','books','votes','notes','messages','log','saying_likes','love_notes','club_look'] loop
    execute format('drop policy "anyone can read" on public.%I', t);
    execute format('create policy "club members can read" on public.%I for select to authenticated using (private.is_member(club_id))', t);
    execute format('revoke insert, update, delete, truncate on public.%I from anon, authenticated', t);
  end loop;
end $$;
-- (facts and sayings stay readable by everyone: they're the same for every club)

-- the "who's here" room is a private Realtime channel per club, topic "club:<id>"
create policy "club members hear their room" on realtime.messages for select to authenticated
  using (case when realtime.topic() ~ '^club:[0-9]{1,9}$' then private.is_member(substr(realtime.topic(), 6)::int) else false end);
create policy "club members talk in their room" on realtime.messages for insert to authenticated
  with check (case when realtime.topic() ~ '^club:[0-9]{1,9}$' then private.is_member(substr(realtime.topic(), 6)::int) else false end);

-- ---------- finding a club ----------
-- what anyone with the address sees: the club's name + look, and who you are there (if you are)
create function public.club_by_slug(p_slug text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', c.id, 'slug', c.slug, 'created_at', c.created_at,
    'look', to_jsonb(l) - 'updated_at',
    'me', (select to_jsonb(m) from public.members m where m.id = private.my_member(c.id)))
  from public.clubs c join public.club_look l on l.club_id = c.id
  where c.slug = lower(trim(coalesce(p_slug, '')))
$$;

-- the clubs this browser is signed in to (for the welcome page)
create function public.my_clubs() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('slug', c.slug, 'club_name', lk.club_name, 'name', m.name,
                                               'color', m.color, 'font', m.font) order by l.created_at desc), '[]'::jsonb)
    from private.logins l
    join public.members m on m.id = l.member_id and m.removed_at is null
    join public.clubs c on c.id = m.club_id
    join public.club_look lk on lk.club_id = c.id
   where l.user_id = auth.uid()
$$;

create function public.slug_free(p_slug text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.clubs where slug = lower(trim(coalesce(p_slug, ''))))
$$;

-- ---------- starting a club ----------
create function public.create_club(p_club_name text, p_slug text, p_your_name text, p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare u uuid := private.uid(); s text := lower(trim(coalesce(p_slug, ''))); c public.clubs; m public.members;
begin
  if (select count(*) from public.clubs where created_by = u) >= 5 then
    raise exception 'You''ve already started 5 clubs from this browser. That''s a lot of reading!';
  end if;
  if (select count(*) from public.clubs where created_at > now() - interval '1 hour') >= 40 then
    raise exception 'Lots of clubs are starting right now. Try again in a little while.';
  end if;
  if s !~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$' then
    raise exception 'The address can use lowercase letters, numbers and dashes, 3 to 40 of them.';
  end if;
  if exists (select 1 from public.clubs where slug = s) then
    raise exception 'Another club already has that address. Try a different one.';
  end if;
  insert into public.clubs (slug, invite_code, created_by) values (s, private.rand_code(10), u) returning * into c;
  insert into public.club_look (club_id, club_name, tagline) values (c.id, private.clean(p_club_name, 40), 'a cozy little book club');
  insert into public.rounds (club_id, name, max_pages) values (c.id, 'Shelf 1', null);
  insert into public.members (club_id, name, is_admin) values (c.id, private.check_name(p_your_name), true) returning * into m;
  perform private.set_code(m.id, p_code);
  perform private.sign_in_as(m.id);
  return jsonb_build_object('slug', c.slug, 'member', to_jsonb(m));
end $$;

-- ---------- joining with an invite link ----------
create function public.join_club(p_slug text, p_invite text, p_name text, p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clubs := private.club_by_slug(p_slug); n text := private.check_name(p_name); m public.members;
        back boolean;
begin
  perform private.uid();
  if c.invite_code <> lower(trim(coalesce(p_invite, ''))) then
    raise exception 'That invite link doesn''t work anymore. Ask your club for a new one.';
  end if;
  select * into m from public.members where club_id = c.id and lower(name) = lower(n);
  back := found;
  if back and m.removed_at is null then
    raise exception 'Someone in this club already goes by %. Add a last initial?', m.name;
  end if;
  if (select count(*) from public.members where club_id = c.id and removed_at is null) >= 50 then
    raise exception 'This club is full (50 members).';
  end if;
  if back then    -- they were taken out before and are coming back: same member, same history
    update public.members set removed_at = null where id = m.id returning * into m;
  else
    insert into public.members (club_id, name) values (c.id, n) returning * into m;
  end if;
  perform private.set_code(m.id, p_code);
  perform private.sign_in_as(m.id);
  return to_jsonb(m);
end $$;

-- ---------- signing in and out ----------
-- Returns {ok, member} or {ok:false, error}. Never raises on a wrong code, so the failed-attempt counter is saved.
create function public.login(p_slug text, p_name text, p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clubs; m public.members; s private.member_secrets;
begin
  perform private.uid();
  select * into c from public.clubs where slug = lower(trim(coalesce(p_slug, '')));
  if not found then return jsonb_build_object('ok', false, 'error', 'There''s no club at that address.'); end if;
  select * into m from public.members
   where club_id = c.id and removed_at is null and lower(name) = lower(regexp_replace(trim(coalesce(p_name, '')), '\s+', ' ', 'g'));
  if not found then return jsonb_build_object('ok', false, 'error', 'Nobody in this club goes by that name. Check the spelling?'); end if;
  select * into s from private.member_secrets where member_id = m.id for update;
  if not found or s.code_hash is null then
    return jsonb_build_object('ok', false, 'error', 'You don''t have a code yet. Ask your club''s admin for a new-code link.');
  end if;
  if s.locked_until is not null and s.locked_until > now() then
    return jsonb_build_object('ok', false, 'error', 'Too many wrong guesses. Try again in a few minutes.');
  end if;
  if s.code_hash <> extensions.crypt(private.norm_code(p_code), s.code_hash) then
    update private.member_secrets
       set failed_attempts = case when failed_attempts + 1 >= 5 then 0 else failed_attempts + 1 end,
           locked_until   = case when failed_attempts + 1 >= 5 then now() + interval '10 minutes' else null end
     where member_id = m.id;
    return jsonb_build_object('ok', false, 'error', format('Nope. The real %s would know that.', m.name));
  end if;
  update private.member_secrets set failed_attempts = 0, locked_until = null where member_id = m.id;
  perform private.sign_in_as(m.id);
  return jsonb_build_object('ok', true, 'member', to_jsonb(m));
end $$;

create function public.logout(p_club int) returns void
language sql security definer set search_path = '' as $$
  delete from private.logins l using public.members m
   where l.user_id = auth.uid() and m.id = l.member_id and m.club_id = p_club;
$$;

-- a browser that was signed in before clubs existed: link it to the same member, no typing needed
create function public.claim_old_session(p_token text) returns text
language plpgsql security definer set search_path = '' as $$
declare s private.sessions; slug text;
begin
  perform private.uid();
  delete from private.sessions where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
  returning * into s;
  if s.member_id is null then return null; end if;
  if exists (select 1 from public.members where id = s.member_id and removed_at is null) then
    perform private.sign_in_as(s.member_id);
  end if;
  select c.slug into slug from public.members m join public.clubs c on c.id = m.club_id where m.id = s.member_id;
  return slug;
end $$;

-- the admin's "pick a new code" link: who is it for?
create function public.reset_who(p_slug text, p_reset text) returns text
language sql stable security definer set search_path = '' as $$
  select m.name from private.member_secrets s
    join public.members m on m.id = s.member_id and m.removed_at is null
    join public.clubs c on c.id = m.club_id
   where c.slug = lower(trim(coalesce(p_slug, '')))
     and s.reset_hash = encode(extensions.digest(coalesce(p_reset, ''), 'sha256'), 'hex')
     and s.reset_expires > now()
$$;

create function public.use_reset(p_slug text, p_reset text, p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v int; m public.members;
begin
  perform private.uid();
  select s.member_id into v from private.member_secrets s
    join public.members m2 on m2.id = s.member_id and m2.removed_at is null
    join public.clubs c on c.id = m2.club_id
   where c.slug = lower(trim(coalesce(p_slug, '')))
     and s.reset_hash = encode(extensions.digest(coalesce(p_reset, ''), 'sha256'), 'hex')
     and s.reset_expires > now();
  if v is null then raise exception 'That new-code link has expired or was already used. Ask your admin for another.'; end if;
  perform private.set_code(v, p_code);
  perform private.sign_in_as(v);
  select * into m from public.members where id = v;
  return to_jsonb(m);
end $$;

-- ---------- first-time setup: color + font ----------
create function public.setup_profile(p_club int, p_color text, p_font text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club); was_done boolean; m public.members;
        palette text[] := array['#ff6b6b','#ff9f43','#ffd166','#c5e063','#7bd88f','#4fd1c5','#6ec6ff',
                                '#8fa8ff','#b99cff','#e58cff','#ff8fb8','#ffb38a','#f4e1b0','#d9b38c'];
begin
  if not (p_color = any(palette)) then raise exception 'Pick one of the colors on the list.'; end if;
  if p_font not in ('Lobster','Special Elite','IM Fell English SC','UnifrakturMaguntia','Henny Penny',
                    'Fredericka the Great','Homemade Apple','Amatic SC','Mountains of Christmas','Creepster') then
    raise exception 'Pick one of the fonts on the list.';
  end if;
  -- colors are first come, first served, until a big club has used them all up
  if exists (select 1 from public.members where club_id = p_club and id <> v and removed_at is null and color = p_color)
     and (select count(distinct color) from public.members
           where club_id = p_club and id <> v and removed_at is null and color = any(palette)) < array_length(palette, 1) then
    raise exception 'Someone just grabbed that color. Pick another!';
  end if;
  select setup_done into was_done from public.members where id = v;
  update public.members set color = p_color, font = p_font, setup_done = true where id = v returning * into m;
  if not was_done then
    perform private.add_log(p_club, v, 'join', format('%s joined the club', m.name));
  end if;
  return to_jsonb(m);
end $$;

-- ---------- voting: 3 bookmarks per person, max 2 on one book ----------
create function public.set_vote(p_club int, p_book_id bigint, p_points int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club); r public.rounds := private.open_round(p_club);
        b public.books; used int; old int;
begin
  if p_points < 0 or p_points > 2 then raise exception 'You can put 0, 1 or 2 🔖 on a book.'; end if;
  select * into b from public.books where id = p_book_id;
  if not found or b.round_id <> r.id or b.status <> 'active' then
    raise exception 'That book is not up for votes right now.';
  end if;
  select coalesce(sum(points),0) into used from public.votes
   where member_id = v and round_id = r.id and book_id <> p_book_id;
  if used + p_points > 3 then
    raise exception 'You only get 3 🔖. Take one back from another book first.';
  end if;
  select points into old from public.votes where member_id = v and book_id = p_book_id;
  if p_points = 0 then
    delete from public.votes where member_id = v and book_id = p_book_id;
  else
    insert into public.votes (club_id, round_id, member_id, book_id, points) values (p_club, r.id, v, p_book_id, p_points)
    on conflict (member_id, book_id) do update set points = excluded.points;
  end if;
  if coalesce(old,0) <> p_points then
    perform private.add_log(p_club, v, 'vote', case
      when p_points = 0 then format('%s took their bookmark out of %s', private.member_name(v), b.title)
      when p_points = 2 then format('%s put a BIG VOTE (🔖🔖) in %s', private.member_name(v), b.title)
      else format('%s put a 🔖 in %s', private.member_name(v), b.title) end);
  end if;
end $$;

-- ---------- notes + chat ----------
create function public.add_note(p_club int, p_book_id bigint, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club);
begin
  if not exists (select 1 from public.books where id = p_book_id and club_id = p_club) then raise exception 'No such book.'; end if;
  insert into public.notes (club_id, book_id, member_id, body) values (p_club, p_book_id, v, private.clean(p_body));
end $$;

create function public.send_message(p_club int, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club);
begin
  insert into public.messages (club_id, member_id, body) values (p_club, v, private.clean(p_body));
end $$;

-- ---------- returning your pick early ----------
create function public.withdraw_book(p_club int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club); r public.rounds := private.open_round(p_club); b public.books;
begin
  select * into b from public.books where round_id = r.id and member_id = v and status in ('active','pending');
  if not found then raise exception 'You have nothing on the shelf to return.'; end if;
  update public.books set status = 'withdrawn', ended_at = now() where id = b.id;
  delete from public.votes where book_id = b.id;
  update public.members set late_fees = late_fees + 1 where id = v;
  perform private.add_log(p_club, v, 'withdraw', format('%s returned %s early (+1 late fee)', private.member_name(v), b.title));
  perform private.sys_msg(p_club, v, format('📕 %s returned %s early. Tsk tsk. +1 late fee.', private.member_name(v), b.title));
end $$;

-- ---------- called only by the books server function (after it looks the book up on Open Library) ----------
create function public.member_for_user(p_user uuid, p_club int) returns int
language sql stable security definer set search_path = '' as $$
  select m.id from private.logins l join public.members m on m.id = l.member_id
   where l.user_id = p_user and m.club_id = p_club and m.removed_at is null
   order by l.created_at desc limit 1
$$;

create function public.add_book_internal(p_club int, p_member int, p_key text, p_title text, p_author text,
                                         p_cover text, p_pages int, p_status text, p_from text default null)
returns public.books
language plpgsql security definer set search_path = '' as $$
declare r public.rounds := private.open_round(p_club); b public.books; what text;
begin
  if not exists (select 1 from public.members where id = p_member and club_id = p_club and removed_at is null) then
    raise exception 'You need to sign in first.';
  end if;
  begin
    insert into public.books (club_id, round_id, member_id, ol_key, title, author, cover_url, pages, pages_source, status, from_title)
    values (p_club, r.id, p_member, p_key, private.clean(p_title, 200), nullif(left(trim(coalesce(p_author,'')), 200), ''),
            p_cover, p_pages, case when p_pages is null then null else 'openlibrary' end, p_status,
            nullif(left(trim(coalesce(p_from,'')), 200), ''))
    returning * into b;
  exception when unique_violation then
    raise exception 'You already have a book on the shelf. Return it first (late fee!).';
  end;
  what := case when b.from_title is null then b.title else format('"%s" (from %s)', b.title, b.from_title) end;
  if p_status = 'pending' then
    perform private.add_log(p_club, p_member, 'suggest', format('%s suggested %s (needs a page count check)', private.member_name(p_member), what));
    perform private.sys_msg(p_club, p_member, format('📖 %s suggested %s. It needs a quick page count check first.', private.member_name(p_member), what));
  else
    perform private.add_log(p_club, p_member, 'suggest', case when b.pages is null
      then format('%s put %s on the shelf', private.member_name(p_member), what)
      else format('%s put %s on the shelf (~%s pages)', private.member_name(p_member), what, b.pages) end);
    perform private.sys_msg(p_club, p_member, format('📖 %s put %s on the shelf!', private.member_name(p_member), what));
  end if;
  return b;
end $$;

-- ---------- admin: the shelf ----------
create function public.approve_book(p_club int, p_book_id bigint, p_pages int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); r public.rounds := private.open_round(p_club); b public.books;
begin
  select * into b from public.books where id = p_book_id and club_id = p_club and status = 'pending';
  if not found then raise exception 'That book is not waiting for a check.'; end if;
  if p_pages is null or p_pages <= 0 then raise exception 'Enter how many pages it has.'; end if;
  if r.max_pages is not null and p_pages > r.max_pages + round(r.max_pages * 0.2) then
    update public.books set status = 'pulled', pages = p_pages, pages_source = 'admin', ended_at = now() where id = b.id;
    perform private.add_log(p_club, v, 'pull', format('%s is too long (%s pages), back to the library it goes', b.title, p_pages));
    perform private.sys_msg(p_club, v, format('🚫 %s is too long (%s pages). Pick something else!', b.title, p_pages));
  else
    update public.books set status = 'active', pages = p_pages, pages_source = 'admin' where id = b.id;
    perform private.add_log(p_club, v, 'approve', format('%s passed the page check (%s pages)', b.title, p_pages));
    perform private.sys_msg(p_club, v, format('✅ %s passed the page check and is on the shelf!', b.title));
  end if;
end $$;

create function public.pull_book(p_club int, p_book_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); b public.books;
begin
  select * into b from public.books where id = p_book_id and club_id = p_club and status in ('active','pending');
  if not found then raise exception 'That book is not on the shelf.'; end if;
  update public.books set status = 'pulled', ended_at = now() where id = b.id;
  delete from public.votes where book_id = b.id;
  perform private.add_log(p_club, v, 'pull', format('%s was taken off the shelf', b.title));
end $$;

create function public.close_round(p_club int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); r public.rounds := private.open_round(p_club); w record; n int;
begin
  select b.id, b.title, b.member_id, coalesce(sum(vt.points),0) marks into w
    from public.books b left join public.votes vt on vt.book_id = b.id
   where b.round_id = r.id and b.status = 'active'
   group by b.id order by marks desc, b.created_at asc limit 1;
  if w.id is null then raise exception 'There are no books on the shelf to pick from.'; end if;
  update public.books set status = 'won', ended_at = now() where id = w.id;
  update public.books set status = 'lost', ended_at = now() where round_id = r.id and status in ('active','pending');
  update public.rounds set status = 'closed', closed_at = now(), winner_book_id = w.id where id = r.id;
  select count(*) + 1 into n from public.rounds where club_id = p_club;
  insert into public.rounds (club_id, name, max_pages) values (p_club, format('Shelf %s', n), r.max_pages);
  perform private.add_log(p_club, v, 'round', format('We''re reading %s (picked by %s) 📚', w.title, private.member_name(w.member_id)));
  perform private.sys_msg(p_club, v, format('📚 WE HAVE A WINNER: %s! The shelf is cleared, start picking again.', w.title));
end $$;

-- page limit for picks: a number (10 to 2000) or null for any length. Books already on the shelf stay.
create function public.set_page_limit(p_club int, p_pages int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); r public.rounds := private.open_round(p_club);
begin
  if p_pages is not null and (p_pages < 10 or p_pages > 2000) then raise exception 'Pick a page limit between 10 and 2000, or no limit.'; end if;
  if r.max_pages is not distinct from p_pages then return; end if;
  update public.rounds set max_pages = p_pages where id = r.id;
  perform private.sys_msg(p_club, v, case when p_pages is null then '📏 New rule: picks can be any length.'
                                          else format('📏 New rule: picks have to be under %s pages.', p_pages) end);
end $$;

-- ---------- admin: the look ----------
create function public.set_look(p_club int, p_name text, p_tagline text,
                                p_colorway text, p_wallpaper text, p_frame text) returns public.club_look
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); r public.club_look;
begin
  update public.club_look set
    club_name = private.clean(p_name, 40),
    tagline   = left(trim(coalesce(p_tagline, '')), 80),
    colorway  = lower(trim(p_colorway)),
    wallpaper = lower(trim(p_wallpaper)),
    frame     = lower(trim(p_frame)),
    updated_at = now()
  where club_id = p_club
  returning * into r;
  return r;
end $$;

-- ---------- admin: members ----------
create function public.club_admin(p_club int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club);
begin
  return (select jsonb_build_object('slug', slug, 'invite_code', invite_code) from public.clubs where id = p_club);
end $$;

-- a new invite link; the old one stops working
create function public.new_invite(p_club int) returns text
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); code text := private.rand_code(10);
begin
  update public.clubs set invite_code = code where id = p_club;
  return code;
end $$;

-- a one-time link (good for 7 days) for someone who forgot their code
create function public.make_reset_link(p_club int, p_member int) returns text
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); tok text := private.rand_code(16);
begin
  if not exists (select 1 from public.members where id = p_member and club_id = p_club and removed_at is null) then
    raise exception 'That person isn''t in this club.';
  end if;
  insert into private.member_secrets (member_id, reset_hash, reset_expires)
       values (p_member, encode(extensions.digest(tok, 'sha256'), 'hex'), now() + interval '7 days')
  on conflict (member_id) do update set reset_hash = excluded.reset_hash, reset_expires = excluded.reset_expires;
  return tok;
end $$;

create function public.remove_member(p_club int, p_member int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club); m public.members; r public.rounds;
begin
  if p_member = v then raise exception 'You can''t take yourself out of the club.'; end if;
  select * into m from public.members where id = p_member and club_id = p_club and removed_at is null;
  if not found then raise exception 'That person isn''t in this club.'; end if;
  update public.members set removed_at = now(), is_admin = false where id = m.id;
  delete from private.logins where member_id = m.id;
  delete from private.member_secrets where member_id = m.id;
  select * into r from public.rounds where club_id = p_club and status = 'open';
  if found then
    delete from public.votes where round_id = r.id and member_id = m.id;
    delete from public.votes where book_id in (select id from public.books where round_id = r.id and member_id = m.id and status in ('active','pending'));
    update public.books set status = 'pulled', ended_at = now() where round_id = r.id and member_id = m.id and status in ('active','pending');
  end if;
  perform private.add_log(p_club, v, 'leave', format('%s is no longer in the club', m.name));
end $$;

create function public.set_admin(p_club int, p_member int, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club);
begin
  if not exists (select 1 from public.members where id = p_member and club_id = p_club and removed_at is null) then
    raise exception 'That person isn''t in this club.';
  end if;
  if not p_on and not exists (select 1 from public.members where club_id = p_club and removed_at is null and is_admin and id <> p_member) then
    raise exception 'The club needs at least one admin.';
  end if;
  update public.members set is_admin = p_on where id = p_member;
end $$;

-- deleting a club takes everything with it; the admin has to type the club's address to do it
create function public.delete_club(p_club int, p_confirm text) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.require_admin(p_club);
begin
  if (select slug from public.clubs where id = p_club) <> lower(trim(coalesce(p_confirm, ''))) then
    raise exception 'Type the club''s address exactly to delete it.';
  end if;
  delete from public.clubs where id = p_club;
end $$;

-- ---------- Daily Reading likes ----------
create function public.smash_like(p_club int, p_count int) returns int
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club);
        d date := private.club_today();
        c int := least(greatest(coalesce(p_count, 0), 0), 40);
        total int;
begin
  if c > 0 then
    insert into public.saying_likes (club_id, day, member_id, n) values (p_club, d, v, c)
    on conflict (day, member_id) do update set n = least(public.saying_likes.n + excluded.n, 5000);
  end if;
  select coalesce(sum(n), 0) into total from public.saying_likes where club_id = p_club and day = d;
  return total;
end $$;

-- files every finished day since the club started that isn't saved yet
create function public.archive_love_notes(p_club int) returns void
language plpgsql security definer set search_path = '' as $$
declare v int := private.me(p_club);
        since date := (select (created_at at time zone 'America/Los_Angeles')::date from public.clubs where id = p_club);
begin
  insert into public.love_notes (club_id, day, body, likes)
  select p_club, g::date, private.saying_for(g::date),
         coalesce((select sum(n) from public.saying_likes l where l.club_id = p_club and l.day = g::date), 0)
    from generate_series(since, private.club_today() - 1, interval '1 day') g
  on conflict (club_id, day) do nothing;
end $$;

-- ---------- who can call what ----------
revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;
grant usage on schema private to authenticated;            -- for the read rules' private.is_member()
grant execute on function private.is_member(int) to authenticated;
grant execute on function public.club_by_slug(text), public.slug_free(text), public.reset_who(text, text) to anon, authenticated;
grant execute on function
  public.my_clubs(), public.create_club(text, text, text, text), public.join_club(text, text, text, text),
  public.login(text, text, text), public.logout(int), public.claim_old_session(text), public.use_reset(text, text, text),
  public.setup_profile(int, text, text), public.set_vote(int, bigint, int), public.add_note(int, bigint, text),
  public.send_message(int, text), public.withdraw_book(int),
  public.approve_book(int, bigint, int), public.pull_book(int, bigint), public.close_round(int), public.set_page_limit(int, int),
  public.set_look(int, text, text, text, text, text),
  public.club_admin(int), public.new_invite(int), public.make_reset_link(int, int), public.remove_member(int, int),
  public.set_admin(int, int, boolean), public.delete_club(int, text),
  public.smash_like(int, int), public.archive_love_notes(int)
to authenticated;
grant execute on function
  public.member_for_user(uuid, int),
  public.add_book_internal(int, int, text, text, text, text, int, text, text)
to service_role;
