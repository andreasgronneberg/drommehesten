-- Drømmehesten: vennegrupper, besøk, utfordringer og ukens baner.
-- Tabellene ligger i et eget skjema som nettet ikke når. Alt går gjennom funksjonene nederst.
create schema if not exists spill;
revoke all on schema spill from public;

create table spill.grupper(
  id uuid primary key default gen_random_uuid(),
  kode text not null unique,
  navn text not null,
  leder uuid,
  laget timestamptz not null default now());
create table spill.spillere(
  id uuid primary key default gen_random_uuid(),
  gruppe uuid not null references spill.grupper on delete cascade,
  navn text not null,
  hem text not null,
  profil jsonb not null default '{}',
  sist timestamptz not null default now(),
  laget timestamptz not null default now());
create unique index on spill.spillere(gruppe, lower(navn));
alter table spill.grupper add foreign key (leder) references spill.spillere on delete set null deferrable initially deferred;
create table spill.baner(
  id uuid primary key default gen_random_uuid(),
  gruppe uuid not null references spill.grupper on delete cascade,
  fra uuid references spill.spillere on delete cascade,
  uke date,
  gren text not null check (gren in ('spr','dre','fel')),
  klasse int not null check (klasse between 0 and 5),
  lik boolean not null default true,
  seed int not null default floor(random()*2000000000)::int,
  frist timestamptz not null,
  laget timestamptz not null default now(),
  unique(gruppe, uke, gren));
create index on spill.baner(gruppe, frist);
create table spill.ritt(
  bane uuid not null references spill.baner on delete cascade,
  spiller uuid not null references spill.spillere on delete cascade,
  forsok int not null default 0,
  levert int not null default 0,
  poeng numeric(6,2),
  tid numeric(6,2),
  hest text,
  naar timestamptz,
  primary key(bane, spiller));
create index on spill.ritt(spiller);
alter table spill.grupper enable row level security;
alter table spill.spillere enable row level security;
alter table spill.baner enable row level security;
alter table spill.ritt enable row level security;

create function spill.hash(t text) returns text language sql immutable set search_path='' as
$$ select encode(sha256(convert_to(t,'UTF8')),'hex') $$;
create function spill.vask(t text, n int) returns text language sql immutable set search_path='' as
$$ select left(btrim(regexp_replace(regexp_replace(coalesce(t,''),'[^[:alnum:]æøåÆØÅéÉäÄöÖüÜ \-]','','g'),'\s+',' ','g')),n) $$;
create function spill.jeg(p_id uuid, p_hem text) returns spill.spillere language plpgsql stable set search_path='' as $$
declare s spill.spillere; begin
  select * into s from spill.spillere where id=p_id and hem=spill.hash(p_hem);
  if s.id is null then raise exception 'DH:ukjent'; end if; return s; end $$;
create function spill.nyspiller(p_gruppe uuid, p_navn text, p_hem text) returns uuid language plpgsql set search_path='' as $$
declare n text:=spill.vask(p_navn,14); i uuid; begin
  if length(n)<2 then raise exception 'DH:navn'; end if;
  if length(coalesce(p_hem,''))<32 or length(p_hem)>100 then raise exception 'DH:feil'; end if;
  if (select count(*) from spill.spillere where gruppe=p_gruppe)>=30 then raise exception 'DH:full'; end if;
  insert into spill.spillere(gruppe,navn,hem) values(p_gruppe,n,spill.hash(p_hem)) returning id into i; return i;
exception when unique_violation then raise exception 'DH:opptatt'; end $$;

create function public.dh_ny_gruppe(p_gruppe text, p_navn text, p_hem text) returns jsonb language plpgsql security definer set search_path='' as $$
declare k text; g uuid; i uuid; a text:='ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea; begin
  perform pg_advisory_xact_lock(7301);
  if (select count(*) from spill.grupper)>=20 then raise exception 'DH:grupper'; end if;
  if length(spill.vask(p_gruppe,24))<2 then raise exception 'DH:gruppenavn'; end if;
  b:=decode(replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),'hex');
  select string_agg(substr(a,1+get_byte(b,q)%31,1),'' order by q) into k from unnest(array[0,1,2,3,4,5,16,17]) q;
  insert into spill.grupper(kode,navn) values(k,spill.vask(p_gruppe,24)) returning id into g;
  i:=spill.nyspiller(g,p_navn,p_hem); update spill.grupper set leder=i where id=g;
  return jsonb_build_object('id',i); end $$;

create function public.dh_bli_med(p_kode text, p_navn text, p_hem text) returns jsonb language plpgsql security definer set search_path='' as $$
declare g uuid; begin
  select id into g from spill.grupper where kode=upper(regexp_replace(coalesce(p_kode,''),'[^A-Za-z0-9]','','g'));
  if g is null then perform pg_sleep(1); return jsonb_build_object('feil','kode'); end if;
  return jsonb_build_object('id',spill.nyspiller(g,p_navn,p_hem)); end $$;

create function public.dh_meld(p_id uuid, p_hem text, p_profil jsonb) returns void language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); begin
  if jsonb_typeof(p_profil)<>'object' or octet_length(p_profil::text)>24000 then raise exception 'DH:feil'; end if;
  update spill.spillere set profil=p_profil, sist=now() where id=s.id; end $$;

create function public.dh_hent(p_id uuid, p_hem text) returns jsonb language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); g spill.grupper; u date:=date_trunc('week',now() at time zone 'Europe/Oslo')::date; begin
  select * into g from spill.grupper where id=s.gruppe;
  insert into spill.baner(gruppe,uke,gren,klasse,lik,frist)
    select g.id,u,q,1+(extract(week from u)::int%2),true,(u+7)::timestamp at time zone 'Europe/Oslo' from unnest(array['spr','dre','fel']) q
    on conflict do nothing;
  delete from spill.baner where gruppe=g.id and frist<now()-interval '60 days';
  update spill.spillere set sist=now() where id=s.id;
  return jsonb_build_object('gruppe',g.navn,'leder',g.leder=s.id,'kode',case when g.leder=s.id then g.kode end,'uke',u,'naa',now(),
   'spillere',(select jsonb_agg(jsonb_build_object('id',id,'navn',navn,'sist',sist,'leder',id=g.leder,'kort',profil->'kort') order by laget) from spill.spillere where gruppe=g.id),
   'baner',(select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'fra',b.fra,'uke',b.uke,'gren',b.gren,'klasse',b.klasse,'lik',b.lik,'seed',b.seed,'frist',b.frist,
      'forsok',coalesce((select forsok from spill.ritt r where r.bane=b.id and r.spiller=s.id),0),
      'ritt',(select coalesce(jsonb_agg(jsonb_build_object('id',r.spiller,'p',r.poeng,'t',r.tid,'hest',r.hest) order by r.poeng,r.tid),'[]') from spill.ritt r where r.bane=b.id and r.poeng is not null)) order by b.laget desc),'[]')
      from spill.baner b where b.gruppe=g.id and b.frist>now()-interval '8 days')); end $$;

create function public.dh_besok(p_id uuid, p_hem text, p_venn uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); begin
  return (select jsonb_build_object('navn',navn,'sist',sist,'profil',profil) from spill.spillere where id=p_venn and gruppe=s.gruppe); end $$;

create function public.dh_utfordre(p_id uuid, p_hem text, p_gren text, p_klasse int, p_lik boolean, p_dager int) returns jsonb language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); i uuid; begin
  perform pg_advisory_xact_lock(hashtext(s.id::text));
  if (select count(*) from spill.baner where fra=s.id and frist>now())>=3 then raise exception 'DH:mange'; end if;
  if (select count(*) from spill.baner where fra=s.id and laget>now()-interval '1 day')>=6 then raise exception 'DH:mange'; end if;
  insert into spill.baner(gruppe,fra,gren,klasse,lik,frist) values(s.gruppe,s.id,p_gren,p_klasse,coalesce(p_lik,true),now()+make_interval(days=>greatest(1,least(7,coalesce(p_dager,3))))) returning id into i;
  return jsonb_build_object('id',i); end $$;

-- et ritt må startes før det kan leveres, og hver bane gir tre forsøk
create function public.dh_start(p_id uuid, p_hem text, p_bane uuid) returns int language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); f int; begin
  if not exists(select 1 from spill.baner where id=p_bane and gruppe=s.gruppe and frist>now()) then raise exception 'DH:frist'; end if;
  insert into spill.ritt(bane,spiller,forsok) values(p_bane,s.id,1)
    on conflict(bane,spiller) do update set forsok=spill.ritt.forsok+1 where spill.ritt.forsok<3 returning forsok into f;
  if f is null then raise exception 'DH:brukt'; end if; return f; end $$;

create function public.dh_lever(p_id uuid, p_hem text, p_bane uuid, p_poeng numeric, p_tid numeric, p_hest text) returns boolean language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); r spill.ritt; begin
  if p_poeng is null or p_tid is null or not(p_poeng between 0 and 999) or not(p_tid between 0 and 999) then raise exception 'DH:feil'; end if;
  select * into r from spill.ritt where bane=p_bane and spiller=s.id for update;
  if r.bane is null or r.levert>=r.forsok then raise exception 'DH:feil'; end if;
  if not exists(select 1 from spill.baner where id=p_bane and frist>now()-interval '15 minutes') then raise exception 'DH:frist'; end if;
  if r.poeng is null or (p_poeng,p_tid)<(r.poeng,r.tid,r.naar) then
    update spill.ritt set levert=forsok,poeng=round(p_poeng,2),tid=round(p_tid,2),hest=spill.vask(p_hest,16),naar=now() where bane=p_bane and spiller=s.id; return true;
  end if;
  update spill.ritt set levert=forsok where bane=p_bane and spiller=s.id; return false; end $$;

-- sletter alt om spilleren. Lederen kan også ta ut andre
create function public.dh_ut(p_id uuid, p_hem text, p_hvem uuid) returns void language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); begin
  if p_hvem<>s.id and not exists(select 1 from spill.grupper where id=s.gruppe and leder=s.id) then raise exception 'DH:feil'; end if;
  delete from spill.spillere where id=p_hvem and gruppe=s.gruppe;
  if not exists(select 1 from spill.spillere where gruppe=s.gruppe) then delete from spill.grupper where id=s.gruppe;
  else update spill.grupper g set leder=(select id from spill.spillere where gruppe=g.id order by laget limit 1) where g.id=s.gruppe and (leder is null or leder=p_hvem); end if; end $$;

-- ny gruppekode, så den gamle slutter å virke
create function public.dh_nykode(p_id uuid, p_hem text) returns text language plpgsql security definer set search_path='' as $$
declare s spill.spillere:=spill.jeg(p_id,p_hem); k text; a text:='ABCDEFGHJKMNPQRSTUVWXYZ23456789'; b bytea:=decode(replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),'hex'); begin
  select string_agg(substr(a,1+get_byte(b,q)%31,1),'' order by q) into k from unnest(array[0,1,2,3,4,5,16,17]) q;
  update spill.grupper set kode=k where id=s.gruppe and leder=s.id; if not found then raise exception 'DH:feil'; end if; return k; end $$;

do $$ declare f regprocedure; begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='spill' or (n.nspname='public' and p.proname like 'dh\_%') loop
    execute format('revoke all on function %s from public',f); end loop;
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'dh\_%' loop
    execute format('grant execute on function %s to anon',f); end loop; end $$;
