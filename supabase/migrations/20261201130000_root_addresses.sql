-- Clubs now live right at /<address> (no more /c/). A few addresses are kept for the site's own
-- pages, so no club can take them.

create function private.slug_reserved(p_slug text) returns boolean
language sql immutable as $$
  select lower(trim(coalesce(p_slug, ''))) = any (array[
    'about','account','accounts','admin','api','app','assets','auth','blog','c','club','clubs','contact',
    'credits','css','dashboard','docs','faq','favicon','help','home','img','index','join','js','login',
    'logout','manifest','new','pricing','privacy','register','reset','robots','settings','signin','signout',
    'signup','site','sitemap','start','static','store','stores','support','terms','www'])
$$;

create function private.check_slug() returns trigger
language plpgsql as $$
begin
  if private.slug_reserved(new.slug) then
    raise exception 'That address is saved for the site itself. Try a different one.';
  end if;
  return new;
end $$;

create trigger clubs_slug_not_reserved before insert or update of slug on public.clubs
  for each row execute function private.check_slug();

create or replace function public.slug_free(p_slug text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not private.slug_reserved(p_slug)
     and not exists (select 1 from public.clubs where slug = lower(trim(coalesce(p_slug, ''))))
$$;

revoke execute on function private.slug_reserved(text), private.check_slug() from public, anon, authenticated;
