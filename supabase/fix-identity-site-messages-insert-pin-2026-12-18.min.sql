create or replace function public.site_messages_insert_pin() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    new."createdAt" := (extract(epoch from now()) * 1000)::bigint;
    new."read" := false;
  end if;
  return new;
end;
$$;
drop trigger if exists site_messages_insert_pin on public.site_messages;
create trigger site_messages_insert_pin before insert on public.site_messages for each row execute function public.site_messages_insert_pin();
select 'site-messages-pin-ok' as result;
select tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid where c.relname = 'site_messages' and not t.tgisinternal order by tgname;
