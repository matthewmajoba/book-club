-- Real passwords. New ones need: at least 10 characters, a capital letter, a lowercase letter and a
-- number, and can't be an easy-to-guess one (Password1, Summer2024!, B00kclub...) or include your name.
-- They're matched exactly (capitals count); only spaces at the very start or end are ignored.
--
-- Passwords made before this (our friends' two-word ones) were saved lowercased with punctuation
-- turned into spaces, so they keep being checked that way: member_secrets.code_v = 1 (old) or 2 (new).
-- The rules here match js/pw.js.

alter table private.member_secrets add column code_v smallint not null default 1;

-- what's wrong with a new password (null if nothing)
create function private.password_problem(p_code text, p_name text) returns text
language plpgsql immutable set search_path = '' as $$
declare t text := btrim(coalesce(p_code, ''));
        flat text := lower(regexp_replace(btrim(coalesce(p_code, '')), '[^a-zA-Z0-9]', '', 'g'));
        letters text; core text; nm text := lower(regexp_replace(coalesce(p_name, ''), '[^a-zA-Z0-9]', '', 'g'));
        weak text[] := string_to_array('password passw pass qwerty qwertyuiop asdf asdfgh asdfghjkl zxcv zxcvbn abc abcd abcde abcdef '
          || 'abcdefg abcdefgh iloveyou love letmein welcome admin monkey dragon master hello login guest test secret changeme '
          || 'sunshine princess football baseball soccer summer winter spring autumn fall book books bookclub reading reader '
          || 'library god jesus', ' ');
begin
  if char_length(t) < 10 then return 'Your password needs at least 10 characters.'; end if;
  if char_length(t) > 64 then return 'Keep your password under 64 characters.'; end if;
  if t !~ '[A-Z]' then return 'Add a capital letter to your password.'; end if;
  if t !~ '[a-z]' then return 'Add a lowercase letter to your password.'; end if;
  if t !~ '[0-9]' then return 'Add a number to your password.'; end if;
  letters := regexp_replace(flat, '[0-9]', '', 'g');
  core := translate(regexp_replace(regexp_replace(flat, '[0-9]+$', ''), '^[0-9]+', ''), '013457', 'oieast');
  if char_length(nm) >= 3 and position(nm in flat) > 0 then
    return 'Your password can''t include your name. Try three words and a number, like Purple-Teapot-Garden-7.';
  end if;
  if flat ~ '^(.)\1+$' or flat ~ '^[0-9]+$' or letters = any(weak) or core = any(weak) then
    return 'That password is too easy to guess. Try three words and a number, like Purple-Teapot-Garden-7.';
  end if;
  return null;
end $$;

create or replace function private.set_code(p_member int, p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare problem text := private.password_problem(p_code, (select name from public.members where id = p_member));
begin
  if problem is not null then raise exception '%', problem; end if;
  insert into private.member_secrets (member_id, code_hash, code_v)
       values (p_member, extensions.crypt(btrim(p_code), extensions.gen_salt('bf', 10)), 2)
  on conflict (member_id) do update set code_hash = excluded.code_hash, code_v = 2, failed_attempts = 0, locked_until = null,
                                        reset_hash = null, reset_expires = null;
  delete from private.logins where member_id = p_member;   -- a new password signs them out everywhere else
end $$;

create or replace function public.login(p_slug text, p_name text, p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c public.clubs; m public.members; s private.member_secrets; given text;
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
  -- old passwords (code_v 1) were saved lowercased with punctuation as spaces; new ones exactly
  given := case when s.code_v = 1 then private.norm_code(p_code) else btrim(coalesce(p_code, '')) end;
  if s.code_hash <> extensions.crypt(given, s.code_hash) then
    update private.member_secrets
       set failed_attempts = case when failed_attempts + 1 >= 5 then 0 else failed_attempts + 1 end,
           locked_until   = case when failed_attempts + 1 >= 5 then now() + interval '10 minutes' else null end
     where member_id = m.id;
    return jsonb_build_object('ok', false, 'error', format('Nope. The real %s would know that. (Capital letters count.)', m.name));
  end if;
  update private.member_secrets set failed_attempts = 0, locked_until = null where member_id = m.id;
  perform private.sign_in_as(m.id);
  return jsonb_build_object('ok', true, 'member', to_jsonb(m));
end $$;

revoke execute on function private.password_problem(text, text), private.set_code(int, text) from public, anon, authenticated;
