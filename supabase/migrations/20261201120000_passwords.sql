-- "Secret codes" are now called passwords on the site, with firmer rules for new ones:
-- at least 8 letters/numbers (after ignoring capitals and punctuation), not one of the passwords
-- people guess first, not your name. New ones are hashed with bcrypt cost 10 (was 8).
-- Existing passwords keep working as they are.

create or replace function private.set_code(p_member int, p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare c text := private.norm_code(p_code);
        flat text := replace(private.norm_code(p_code), ' ', '');
        n text := (select lower(name) from public.members where id = p_member);
begin
  if char_length(c) < 8 then raise exception 'Your password needs at least 8 letters or numbers.'; end if;
  if flat in ('password','password1','password12','password123','12345678','123456789','1234567890','87654321',
              'qwertyui','qwertyuiop','asdfghjk','iloveyou','iloveyou1','bookclub','bookclub1','abcdefgh','abcd1234',
              'letmein1','sunshine','princess','football','baseball','welcome1','superman','trustno1','starwars')
     or flat ~ '^(.)\1+$' then
    raise exception 'That password is too easy to guess. Try two or three silly words.';
  end if;
  if flat = replace(private.norm_code(n), ' ', '') then raise exception 'Your password can''t just be your name.'; end if;
  insert into private.member_secrets (member_id, code_hash)
       values (p_member, extensions.crypt(c, extensions.gen_salt('bf', 10)))
  on conflict (member_id) do update set code_hash = excluded.code_hash, failed_attempts = 0, locked_until = null,
                                        reset_hash = null, reset_expires = null;
  delete from private.logins where member_id = p_member;   -- a new password signs them out everywhere else
end $$;

create or replace function public.login(p_slug text, p_name text, p_code text) returns jsonb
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
    return jsonb_build_object('ok', false, 'error', 'You don''t have a password yet. Ask your club''s admin for a new-password link.');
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

create or replace function public.use_reset(p_slug text, p_reset text, p_code text) returns jsonb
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
  if v is null then raise exception 'That new-password link has expired or was already used. Ask your admin for another.'; end if;
  perform private.set_code(v, p_code);
  perform private.sign_in_as(v);
  select * into m from public.members where id = v;
  return to_jsonb(m);
end $$;

revoke execute on function private.set_code(int, text) from public, anon, authenticated;
