-- Simple Sync: end-to-end encrypted sync storage for Simple Browser (PC + iPhone).
-- The server only ever sees opaque ids, clocks and AES-GCM ciphertext.
-- No direct table access: RLS on, no policies. Clients use the four sync_* functions.

create schema if not exists sync_private;
revoke all on schema sync_private from public, anon, authenticated;

create sequence if not exists sync_private.rev_seq;

create table public.sync_spaces (
  id          text primary key check (id ~ '^[0-9a-f]{32}$'),
  token_hash  bytea not null,
  bytes_used  bigint not null default 0,
  item_count  int    not null default 0,
  created_at  timestamptz not null default now(),
  last_seen   timestamptz not null default now()
);

create table public.sync_items (
  space_id    text   not null references public.sync_spaces(id) on delete cascade,
  item_id     text   not null check (item_id ~ '^[0-9a-f]{64}$'),
  clock       bigint not null check (clock > 0),
  rev         bigint not null,
  blob        bytea  not null check (octet_length(blob) between 29 and 65536),
  updated_at  timestamptz not null default now(),
  primary key (space_id, item_id)
);
create index sync_items_space_rev on public.sync_items (space_id, rev);
create index sync_spaces_last_seen on public.sync_spaces (last_seen);
create index sync_spaces_created on public.sync_spaces (created_at);

alter table public.sync_spaces enable row level security;
alter table public.sync_items  enable row level security;
revoke all on public.sync_spaces, public.sync_items from anon, authenticated;

-- ---------------------------------------------------------------- helpers (not exposed)

-- Checks the space id + token; locks the space for this transaction so revs commit in order.
create function sync_private.auth(p_space text, p_token text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  h bytea;
begin
  if p_space is null or p_space !~ '^[0-9a-f]{32}$' or p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    raise exception 'sync:invalid';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('sync:' || p_space, 0));
  select token_hash into h from public.sync_spaces where id = p_space;
  if h is null then
    raise exception 'sync:unknown';
  end if;
  if h <> sha256(decode(p_token, 'hex')) then
    raise exception 'sync:forbidden';
  end if;
  update public.sync_spaces set last_seen = now()
   where id = p_space and last_seen < now() - interval '1 hour';
end;
$$;
revoke all on function sync_private.auth(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------- public API

-- Creates the space on first use, otherwise checks the token. Returns {rev, created}.
create function public.sync_open(p_space text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  created boolean := false;
  r bigint;
begin
  if p_space is null or p_space !~ '^[0-9a-f]{32}$' or p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    raise exception 'sync:invalid';
  end if;

  -- Housekeeping: spaces nobody used for 180 days go away (no pg_cron on this project).
  delete from public.sync_spaces
   where id in (select id from public.sync_spaces
                 where last_seen < now() - interval '180 days' limit 20);

  if not exists (select 1 from public.sync_spaces where id = p_space) then
    if (select count(*) from public.sync_spaces where created_at > now() - interval '1 day') >= 30 then
      raise exception 'sync:limit';
    end if;
    if (select coalesce(sum(bytes_used), 0) from public.sync_spaces) >= 200 * 1024 * 1024 then
      raise exception 'sync:quota';
    end if;
    insert into public.sync_spaces (id, token_hash)
    values (p_space, sha256(decode(p_token, 'hex')))
    on conflict (id) do nothing;
    created := found;
  end if;

  perform sync_private.auth(p_space, p_token);
  select coalesce(max(rev), 0) into r from public.sync_items where space_id = p_space;
  return jsonb_build_object('rev', r, 'created', created);
end;
$$;

-- Items with rev > p_since, oldest first. Returns {items:[{id,clock,rev,blob}], more, rev}.
create function public.sync_pull(p_space text, p_token text, p_since bigint, p_limit int default 500)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  lim int := least(greatest(coalesce(p_limit, 500), 1), 500);
  rows jsonb;
  n int;
  top bigint;
begin
  perform sync_private.auth(p_space, p_token);
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', item_id, 'clock', clock, 'rev', rev,
           'blob', translate(encode(blob, 'base64'), E'\n', '')) order by rev), '[]'::jsonb),
         count(*), max(rev)
    into rows, n, top
    from (select item_id, clock, rev, blob from public.sync_items
           where space_id = p_space and rev > coalesce(p_since, 0)
           order by rev limit lim) t;
  return jsonb_build_object('items', rows, 'more', n = lim,
                            'rev', coalesce(top, coalesce(p_since, 0)));
end;
$$;

-- Writes items [{id, clock, blob(base64)}] (at most 200). An item is only replaced by a
-- newer clock. Returns {accepted:[id], rejected:[id]}.
create function public.sync_push(p_space text, p_token text, p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  it jsonb;
  ok text[] := '{}';
  bad text[] := '{}';
  v_id text;
  v_clock bigint;
  v_blob bytea;
  got text;
  used bigint;
  cnt int;
begin
  perform sync_private.auth(p_space, p_token);
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then
    raise exception 'sync:invalid';
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    v_id := it ->> 'id';
    v_clock := (it ->> 'clock')::bigint;
    v_blob := decode(it ->> 'blob', 'base64');
    if v_id is null or v_id !~ '^[0-9a-f]{64}$' or v_clock is null or v_clock <= 0
       or v_blob is null or octet_length(v_blob) not between 29 and 65536 then
      raise exception 'sync:invalid';
    end if;
    got := null;
    insert into public.sync_items as s (space_id, item_id, clock, rev, blob)
    values (p_space, v_id, v_clock, nextval('sync_private.rev_seq'), v_blob)
    on conflict (space_id, item_id) do update
       set clock = excluded.clock, rev = excluded.rev, blob = excluded.blob, updated_at = now()
     where s.clock < excluded.clock
    returning item_id into got;
    if got is null then bad := bad || v_id; else ok := ok || v_id; end if;
  end loop;

  select coalesce(sum(octet_length(blob)), 0), count(*) into used, cnt
    from public.sync_items where space_id = p_space;
  if used > 10 * 1024 * 1024 or cnt > 20000 then
    raise exception 'sync:quota';
  end if;
  update public.sync_spaces set bytes_used = used, item_count = cnt where id = p_space;

  return jsonb_build_object('accepted', to_jsonb(ok), 'rejected', to_jsonb(bad));
end;
$$;

-- Deletes the space and everything in it.
create function public.sync_forget(p_space text, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform sync_private.auth(p_space, p_token);
  delete from public.sync_spaces where id = p_space;
  return jsonb_build_object('ok', true);
end;
$$;

revoke all on function public.sync_open(text, text) from public;
revoke all on function public.sync_pull(text, text, bigint, int) from public;
revoke all on function public.sync_push(text, text, jsonb) from public;
revoke all on function public.sync_forget(text, text) from public;
grant execute on function public.sync_open(text, text) to anon, authenticated;
grant execute on function public.sync_pull(text, text, bigint, int) to anon, authenticated;
grant execute on function public.sync_push(text, text, jsonb) to anon, authenticated;
grant execute on function public.sync_forget(text, text) to anon, authenticated;
