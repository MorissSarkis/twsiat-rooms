-- 042: daily bars for the alerts app, saved once per finished day.
-- Before: every call rebuilt ~420 days from 5-minute bars, which timed out when the app restarted.
-- Now: finished days are kept in alerts_daily_bars; a call only adds the days it is missing and builds today.
-- Requires 020. Safe to run more than once. The fill at the bottom can take a minute.

create table if not exists public.alerts_daily_bars (
  symbol text not null, day date not null,
  o double precision, h double precision, l double precision, c double precision,
  primary key (symbol, day));
alter table public.alerts_daily_bars enable row level security;      -- read only through the function below

create or replace function public.alerts_daily_fill(p_symbol text, p_days int default 450) returns void
language plpgsql security definer set search_path = public as $$
declare d0 date := (now() at time zone 'UTC')::date - least(greatest(p_days, 20), 450);
        last date;
begin
  select max(day) into last from alerts_daily_bars where symbol = p_symbol;
  insert into alerts_daily_bars (symbol, day, o, h, l, c)
  select p_symbol, (t at time zone 'UTC')::date,
         (array_agg(open order by t))[1], max(high), min(low), (array_agg(close order by t desc))[1]
  from prices_m5
  where symbol = p_symbol
    and t >= (greatest(d0, coalesce(last - 1, d0)))::timestamp at time zone 'UTC'           -- redo the last saved day too
    and t <  ((now() at time zone 'UTC')::date)::timestamp at time zone 'UTC'              -- finished days only
  group by 2
  on conflict (symbol, day) do update set o = excluded.o, h = excluded.h, l = excluded.l, c = excluded.c;
end $$;
revoke all on function public.alerts_daily_fill(text, int) from public, anon, authenticated;

create or replace function public.alerts_daily(p_token text, p_symbol text, p_days int default 400)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare d0 date := (now() at time zone 'UTC')::date - least(greatest(p_days, 20), 450);
begin
  perform alerts_check(p_token);
  perform alerts_daily_fill(p_symbol, p_days);
  return coalesce((
    select jsonb_agg(jsonb_build_array(day, o, h, l, c) order by day) from (
      select day, o, h, l, c from alerts_daily_bars where symbol = p_symbol and day >= d0
      union all
      select (t at time zone 'UTC')::date, (array_agg(open order by t))[1], max(high), min(low), (array_agg(close order by t desc))[1]
      from prices_m5
      where symbol = p_symbol and t >= ((now() at time zone 'UTC')::date)::timestamp at time zone 'UTC'
      group by 1
    ) d), '[]'::jsonb);
end $$;
revoke all on function public.alerts_daily(text, text, int) from public;
grant execute on function public.alerts_daily(text, text, int) to anon, authenticated;

-- fill every symbol once now (this is the slow part, done here instead of inside the app)
do $$ declare s text;
begin
  for s in select distinct symbol from prices_live loop
    perform public.alerts_daily_fill(s, 450);
  end loop;
end $$;

select count(distinct symbol) as symbols, count(*) as days_saved from public.alerts_daily_bars;
