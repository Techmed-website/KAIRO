-- Wrapped: build in batches so no single run is long (about 500 students; the heaviest takes ~1 s).
-- Each scheduler run (every 15 minutes) builds up to batch_size stories; when none are left the season is finished
-- (how rare each type is, the founder recap, built_at). The build starts 00:15 the day after period_end, so the
-- whole last day counts, and is done long before live_from at 06:00.

alter table cbt.recap_seasons add column if not exists batch_size int not null default 150 check (batch_size between 10 and 2000);
update cbt.recap_seasons set build_at = '2026-12-22 00:15+01' where key = 'wrapped-2026' and built_at is null;
update cbt.recap_seasons set build_at = '2027-03-10 00:15+01' where key = 'season-2027' and built_at is null;

create or replace function cbt.build_wrapped(p_season text, p_limit int default null) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare s cbt.recap_seasons; r record; n int := 0; v_left int;
begin
  -- the scheduler runs with no signed-in user; a signed-in caller must be an admin
  if auth.uid() is not null and not coalesce(cbt.is_admin(), false) then
    raise exception 'admins only' using errcode = '42501';
  end if;
  select * into s from cbt.recap_seasons where key = p_season;
  if s.key is null then raise exception 'unknown season %', p_season using errcode = 'P0002'; end if;
  -- students active in the period whose story was not built since this season's build started
  for r in select x.user_id from (
             select distinct t.user_id from cbt.attempts t join auth.users u on u.id = t.user_id
             join cbt.profiles p on p.id = t.user_id
             where t.status = 'final' and not coalesce(u.is_anonymous, false)
               and (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end) x
           where not exists (select 1 from cbt.wrapped w where w.season = p_season and w.user_id = x.user_id and w.built_at >= s.build_at)
           limit coalesce(p_limit, s.batch_size) loop
    if (cbt._wrapped_store(r.user_id, p_season)).user_id is not null then n := n + 1; end if;
  end loop;
  select count(*) into v_left from (
    select distinct t.user_id from cbt.attempts t join auth.users u on u.id = t.user_id join cbt.profiles p on p.id = t.user_id
    where t.status = 'final' and not coalesce(u.is_anonymous, false)
      and (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end) x
  where not exists (select 1 from cbt.wrapped w where w.season = p_season and w.user_id = x.user_id and w.built_at >= s.build_at);
  if v_left = 0 then
    update cbt.wrapped w set data = w.data || jsonb_build_object('type_share', x.share)
    from (select user_id, round(100.0 * count(*) over (partition by data ->> 'type') / count(*) over ())::int share
          from cbt.wrapped where season = p_season) x
    where w.season = p_season and w.user_id = x.user_id;
    insert into cbt.wrapped_founder (season, data) values (p_season, cbt._wrapped_founder_compute(p_season))
    on conflict (season) do update set data = excluded.data, built_at = now();
    update cbt.recap_seasons set built_at = now(), rows_built = (select count(*) from cbt.wrapped where season = p_season)
    where key = p_season;
  end if;
  return jsonb_build_object('season', p_season, 'built_now', n, 'left', v_left, 'finished', v_left = 0);
end $$;
drop function if exists cbt.build_wrapped(text);
