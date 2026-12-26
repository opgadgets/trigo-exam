-- Trigo পরীক্ষার অ্যাপ: সার্ভারের পুরো কাঠামো।
-- সব টেবিল গোপন schema-তে। অ্যাপ শুধু নিচের public.tx_* ফাংশন ডাকতে পারে।
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists trigo;
revoke all on schema trigo from public;

create table if not exists trigo.settings(k text primary key, v text not null);
create table if not exists trigo.users(
  id serial primary key, role text not null check (role in ('s','t','a')),
  code text not null unique, name text not null, class int, guardian text,
  pin text not null, device text, fails int not null default 0, lock_until timestamptz,
  active boolean not null default true, consent_at timestamptz, created timestamptz not null default now());
create table if not exists trigo.sessions(
  hash text primary key, user_id int not null references trigo.users on delete cascade,
  created timestamptz not null default now());
create table if not exists trigo.files(
  id uuid primary key default gen_random_uuid(), data bytea not null, created timestamptz not null default now());
create table if not exists trigo.exams(
  id serial primary key, title text not null, class int not null, subject text not null, chapter text not null default '',
  start_at timestamptz not null, mcq_min int not null default 0, gap_min int not null default 0, cq_min int not null default 0,
  mcq_file uuid references trigo.files, cq_file uuid references trigo.files, mcq_code text, cq_code text,
  key jsonb not null default '[]', cq jsonb not null default '{}', neg numeric not null default 0,
  published_at timestamptz, created_by int references trigo.users on delete set null, created timestamptz not null default now());
create table if not exists trigo.subs(
  id serial primary key, exam_id int not null references trigo.exams on delete cascade,
  user_id int not null references trigo.users on delete cascade, started_at timestamptz not null default now(),
  mcq jsonb, mcq_score numeric, mcq_client timestamptz, mcq_at timestamptz,
  page_count int, late boolean not null default false, cq_client timestamptz, cq_at timestamptz,
  claimed_by int references trigo.users on delete set null, marks jsonb not null default '{}', ann jsonb not null default '{}',
  cq_score numeric, marked_at timestamptz, viva numeric, unique(exam_id,user_id));
create table if not exists trigo.pages(
  sub_id int not null references trigo.subs on delete cascade, kind text not null check (kind in ('proof','final')),
  idx int not null check (idx between 0 and 39), data bytea not null, at timestamptz, primary key(sub_id,kind,idx));
create table if not exists trigo.events(
  id serial primary key, sub_id int not null references trigo.subs on delete cascade,
  uid text not null, kind text not null, sec int, note text, client_at timestamptz, at timestamptz not null default now(), unique(sub_id,uid));
create table if not exists trigo.questions(
  id serial primary key, lvl text not null check (lvl in ('s','h')), subject text not null, chapter text not null, topic text not null,
  q text not null, opts jsonb not null, ans int not null check (ans between 0 and 3), why text not null, source text not null default '',
  live boolean not null default true, created timestamptz not null default now(), unique(lvl,subject,q));
create table if not exists trigo.reports(
  id serial primary key, user_id int references trigo.users on delete set null, qkey text not null, body jsonb not null,
  done boolean not null default false, at timestamptz not null default now());
create table if not exists trigo.stats(
  user_id int not null references trigo.users on delete cascade, subject text not null, chapter text not null, topic text not null,
  n int not null default 0, ok int not null default 0, last timestamptz not null default now(), primary key(user_id,subject,chapter,topic));
create index if not exists pages_sub on trigo.pages(sub_id);
create index if not exists events_sub on trigo.events(sub_id);
insert into trigo.settings values('setup_key', upper(encode(extensions.gen_random_bytes(5),'hex'))) on conflict do nothing;

-- ভেতরের সাহায্যকারী
create or replace function trigo.who(p_token text, p_roles text) returns trigo.users
language plpgsql stable security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users;
begin
  select x.* into u from users x join sessions s on s.user_id=x.id
   where s.hash = encode(digest(coalesce(p_token,''),'sha256'),'hex') and x.active and s.created > now()-interval '180 days';
  if u.id is null then raise exception 'আবার লগইন করুন' using errcode='P0401'; end if;
  if position(u.role in p_roles)=0 then raise exception 'এই কাজের অনুমতি নেই'; end if;
  return u;
end $$;
create or replace function trigo.new_session(p_user int) returns text
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare t text := encode(gen_random_bytes(24),'hex');
begin
  insert into sessions(hash,user_id) values(encode(digest(t,'sha256'),'hex'),p_user); return t;
end $$;
create or replace function trigo.me(u trigo.users) returns jsonb language sql immutable as
$$ select jsonb_build_object('id',u.id,'role',u.role,'code',u.code,'name',u.name,'class',u.class) $$;
create or replace function trigo.bump(p_user int, p_subject text, p_chapter text, p_topic text, p_ok boolean) returns void
language sql security definer set search_path = trigo, pg_temp as $$
  insert into stats values(p_user,p_subject,p_chapter,coalesce(nullif(p_topic,''),p_chapter),1,p_ok::int,now())
  on conflict(user_id,subject,chapter,topic) do update set n=stats.n+1, ok=stats.ok+excluded.ok, last=now() $$;
create or replace function trigo.ends(e trigo.exams) returns timestamptz language sql immutable as
$$ select e.start_at + make_interval(mins => e.mcq_min + case when e.cq_min>0 then e.gap_min+e.cq_min else 0 end) $$;

-- সবার জন্য
create or replace function public.tx_time() returns jsonb language sql stable security definer set search_path = trigo, pg_temp as
$$ select jsonb_build_object('now', clock_timestamp(), 'ready', exists(select 1 from users where role='a')) $$;

create or replace function public.tx_setup(p_key text, p_name text, p_code text, p_pin text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users;
begin
  perform pg_advisory_xact_lock(771);
  if exists(select 1 from users where role='a') then return jsonb_build_object('error','অ্যাডমিন আগেই তৈরি হয়েছে'); end if;
  if upper(trim(p_key)) is distinct from (select v from settings where k='setup_key') then
    perform pg_sleep(1); return jsonb_build_object('error','সেটআপ কোড মেলেনি'); end if;
  if length(p_pin)<6 then return jsonb_build_object('error','অ্যাডমিনের পিন অন্তত ৬ অক্ষরের দিন'); end if;
  insert into users(role,code,name,pin) values('a',lower(trim(p_code)),trim(p_name),crypt(p_pin,gen_salt('bf',8))) returning * into u;
  return jsonb_build_object('token',new_session(u.id),'me',me(u));
end $$;

create or replace function public.tx_login(p_code text, p_pin text, p_device text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users;
begin
  select * into u from users where code=lower(trim(p_code)) and active for update;
  if u.id is null then return jsonb_build_object('error','আইডি বা পিন ঠিক নেই'); end if;
  if u.lock_until > now() then return jsonb_build_object('error','অনেকবার ভুল হয়েছে। ১০ মিনিট পরে চেষ্টা করুন'); end if;
  if u.pin <> crypt(p_pin,u.pin) then
    update users set fails=fails+1, lock_until=case when fails+1>=5 then now()+interval '10 minutes' end where id=u.id;
    if u.fails+1>=5 then update users set fails=0 where id=u.id; end if;
    return jsonb_build_object('error','আইডি বা পিন ঠিক নেই');
  end if;
  if u.role='s' and u.device is not null and u.device is distinct from p_device then
    return jsonb_build_object('error','এই আইডি অন্য ফোনে চালু আছে। স্যারকে ফোন বদলে দিতে বলো'); end if;
  if u.role='s' then delete from sessions where user_id=u.id; end if;
  update users set fails=0, lock_until=null, device=case when role='s' then p_device else device end where id=u.id;
  return jsonb_build_object('token',new_session(u.id),'me',me(u));
end $$;

create or replace function public.tx_logout(p_token text) returns void
language sql security definer set search_path = trigo, extensions, pg_temp as
$$ delete from sessions where hash=encode(digest(coalesce(p_token,''),'sha256'),'hex') $$;

create or replace function public.tx_questions(p_lvl text, p_subject text, p_chapter text) returns jsonb
language sql stable security definer set search_path = trigo, pg_temp as $$
  select coalesce(jsonb_agg(x),'[]') from (select jsonb_build_object('id','db'||id,'topic',topic,'q',q,'opts',opts,'ans',ans,'why',why) x
   from questions where live and lvl=p_lvl and subject=p_subject and chapter=p_chapter order by random() limit 60) t $$;
create or replace function public.tx_chapters() returns jsonb
language sql stable security definer set search_path = trigo, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('lvl',lvl,'s',subject,'c',chapter,'n',n)),'[]')
  from (select lvl,subject,chapter,count(*) n from questions where live group by 1,2,3) t $$;

-- শিক্ষার্থী
create or replace function public.tx_my_exams(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'subject',e.subject,'chapter',e.chapter,'start',e.start_at,
    'mcq_min',e.mcq_min,'gap_min',e.gap_min,'cq_min',e.cq_min,'mcq_n',jsonb_array_length(e.key),'cq',e.cq,
    'mcq_file',e.mcq_file,'cq_file',e.cq_file,'published',e.published_at is not null,
    'sub',case when s.id is null then null else jsonb_build_object('id',s.id,'mcq',s.mcq_at is not null,'cq',s.cq_at is not null,'pages',s.page_count) end,
    'score',case when e.published_at is not null and s.id is not null then jsonb_build_object('mcq',s.mcq_score,'cq',s.cq_score) end) order by e.start_at desc)
   from exams e left join subs s on s.exam_id=e.id and s.user_id=u.id where e.class=u.class and e.start_at>now()-interval '200 days'),'[]');
end $$;

-- প্রশ্নপত্র আগেই নামে, কিন্তু কোড ছাড়া খোলে না
create or replace function public.tx_file(p_token text, p_id uuid) returns text
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'sta');
begin
  if u.role='s' and not exists(select 1 from exams where class=u.class and p_id in (mcq_file,cq_file)) then raise exception 'ফাইল পাওয়া যায়নি'; end if;
  return (select translate(encode(data,'base64'),E'\n','') from files where id=p_id);
end $$;

create or replace function public.tx_start(p_token text, p_exam int) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); e trigo.exams; s int;
begin
  select * into e from exams where id=p_exam and class=u.class;
  if e.id is null then raise exception 'পরীক্ষা পাওয়া যায়নি'; end if;
  if now() < e.start_at then raise exception 'পরীক্ষা এখনো শুরু হয়নি'; end if;
  insert into subs(exam_id,user_id) values(e.id,u.id) on conflict(exam_id,user_id) do update set exam_id=excluded.exam_id returning id into s;
  return jsonb_build_object('sub',s,'mcq_code',e.mcq_code,'cq_code',e.cq_code,'now',clock_timestamp());
end $$;

create or replace function trigo.mysub(u trigo.users, p_exam int) returns trigo.subs
language plpgsql security definer set search_path = trigo, pg_temp as $$
declare s trigo.subs; e trigo.exams;
begin
  select * into e from exams where id=p_exam and class=u.class;
  if e.id is null or now()<e.start_at then raise exception 'পরীক্ষা পাওয়া যায়নি'; end if;
  if e.published_at is not null then raise exception 'ফল প্রকাশ হয়ে গেছে, আর জমা নেওয়া যাবে না'; end if;
  insert into subs(exam_id,user_id) values(p_exam,u.id) on conflict(exam_id,user_id) do nothing;
  select * into s from subs where exam_id=p_exam and user_id=u.id for update;
  return s;
end $$;

create or replace function public.tx_events(p_token text, p_exam int, p_events jsonb) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); s trigo.subs := mysub(u,p_exam);
begin
  if jsonb_array_length(p_events)>200 then raise exception 'তথ্য বেশি বড়'; end if;
  insert into events(sub_id,uid,kind,sec,note,client_at)
   select s.id,left(x->>'uid',40),left(x->>'kind',20),(x->>'sec')::int,left(x->>'note',200),(x->>'at')::timestamptz from jsonb_array_elements(p_events) x
   on conflict(sub_id,uid) do update set sec=excluded.sec, note=coalesce(excluded.note,events.note);
end $$;

create or replace function public.tx_submit_mcq(p_token text, p_exam int, p_ans jsonb, p_at timestamptz) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); s trigo.subs := mysub(u,p_exam); e trigo.exams; i int; a text; sc numeric:=0;
begin
  if s.mcq_at is not null then return; end if;
  select * into e from exams where id=p_exam;
  for i in 0..jsonb_array_length(e.key)-1 loop
    a := p_ans->>i;
    if a is not null then
      if a = e.key->i->>'a' then sc:=sc+1; else sc:=sc-e.neg; end if;
    end if;
  end loop;
  update subs set mcq=p_ans, mcq_score=sc, mcq_client=p_at, mcq_at=now() where id=s.id;
end $$;

create or replace function public.tx_page(p_token text, p_exam int, p_kind text, p_idx int, p_b64 text, p_at timestamptz) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); s trigo.subs := mysub(u,p_exam);
begin
  if s.cq_at is not null then return; end if;
  if length(p_b64)>1600000 then raise exception 'ছবি বেশি বড়'; end if;
  insert into pages values(s.id,p_kind,p_idx,decode(p_b64,'base64'),p_at)
   on conflict(sub_id,kind,idx) do update set data=excluded.data, at=excluded.at where pages.kind='final';
end $$;

create or replace function public.tx_submit_cq(p_token text, p_exam int, p_pages int, p_late boolean, p_at timestamptz) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); s trigo.subs := mysub(u,p_exam);
begin
  if s.cq_at is not null then return; end if;
  if (select count(*) from pages where sub_id=s.id and kind='final' and idx<p_pages)<>p_pages then raise exception 'সব পাতা এখনো পৌঁছায়নি'; end if;
  update subs set page_count=p_pages, late=p_late, cq_client=p_at, cq_at=now() where id=s.id;
end $$;

create or replace function public.tx_result(p_token text, p_exam int) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); s trigo.subs; e trigo.exams;
begin
  select * into e from exams where id=p_exam and class=u.class and published_at is not null;
  if e.id is null then raise exception 'ফল এখনো প্রকাশ হয়নি'; end if;
  select * into s from subs where exam_id=e.id and user_id=u.id;
  return jsonb_build_object('key',e.key,'cq',e.cq,'mcq',s.mcq,'mcq_score',s.mcq_score,'marks',s.marks,'ann',s.ann,'cq_score',s.cq_score,
    'pages',coalesce(s.page_count,0),'sub',s.id,'mcq_code',e.mcq_code,'cq_code',e.cq_code,'mcq_file',e.mcq_file,'cq_file',e.cq_file);
end $$;

create or replace function public.tx_page_get(p_token text, p_sub int, p_kind text, p_idx int) returns text
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'sta');
begin
  if u.role='s' and not exists(select 1 from subs where id=p_sub and user_id=u.id) then raise exception 'অনুমতি নেই'; end if;
  return (select translate(encode(data,'base64'),E'\n','') from pages where sub_id=p_sub and kind=p_kind and idx=p_idx);
end $$;

create or replace function public.tx_practice_done(p_token text, p_subject text, p_chapter text, p_rows jsonb) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s'); x jsonb;
begin
  if jsonb_array_length(p_rows)>60 then raise exception 'তথ্য বেশি বড়'; end if;
  for x in select * from jsonb_array_elements(p_rows) loop
    perform bump(u.id,left(p_subject,60),left(p_chapter,80),left(x->>'t',80),(x->>'ok')::boolean); end loop;
end $$;
create or replace function public.tx_my_stats(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'s');
begin return coalesce((select jsonb_agg(jsonb_build_object('s',subject,'c',chapter,'t',topic,'n',n,'ok',ok,'last',last) order by ok::numeric/n, n desc) from stats where user_id=u.id),'[]'); end $$;
create or replace function public.tx_report(p_token text, p_qkey text, p_body jsonb) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'sta');
begin
  if length(p_body::text)>4000 or (select count(*) from reports where user_id=u.id and at>now()-interval '1 day')>=30 then raise exception 'আজ আর জানানো যাবে না'; end if;
  insert into reports(user_id,qkey,body) values(u.id,left(p_qkey,80),p_body);
end $$;

-- টিচার
create or replace function public.tx_users(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta');
begin return coalesce((select jsonb_agg(me(x)||jsonb_build_object('guardian',case when x.role='s' then x.guardian end,'phone_set',x.device is not null,'consent',x.consent_at is not null) order by x.role desc,x.class,x.name)
  from users x where x.active and (x.role='s' or u.role='a')),'[]'); end $$;
create or replace function public.tx_user_save(p_token text, p jsonb) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); r text := coalesce(p->>'role','s'); c text := lower(trim(p->>'code')); n trigo.users;
begin
  if r<>'s' and u.role<>'a' then raise exception 'টিচার যোগ করতে পারেন শুধু অ্যাডমিন'; end if;
  if r not in ('s','t') then raise exception 'ভুল ধরন'; end if;
  if length(trim(p->>'name'))<2 then raise exception 'নাম দিন'; end if;
  if length(coalesce(p->>'pin',''))<4 then raise exception 'পিন অন্তত ৪ অক্ষরের দিন'; end if;
  if r='s' and (p->>'class')::int not between 9 and 12 then raise exception 'শ্রেণি বাছুন'; end if;
  if coalesce(c,'')='' then select 'ta'||(coalesce(max(id),0)+1001) into c from users; end if;
  if exists(select 1 from users where code=c) then raise exception 'এই আইডি আগে থেকেই আছে'; end if;
  insert into users(role,code,name,class,guardian,pin,consent_at) values(r,c,trim(p->>'name'),case when r='s' then (p->>'class')::int end,nullif(trim(p->>'guardian'),''),
    crypt(p->>'pin',gen_salt('bf',8)),case when (p->>'consent')::boolean then now() end) returning * into n;
  return me(n);
end $$;
create or replace function public.tx_user_do(p_token text, p_id int, p_do text, p_val text) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); x trigo.users;
begin
  select * into x from users where id=p_id;
  if x.role<>'s' and u.role<>'a' and x.id<>u.id then raise exception 'অনুমতি নেই'; end if;
  if p_do='phone' then update users set device=null where id=p_id; delete from sessions where user_id=p_id;
  elsif p_do='pin' then
    if length(p_val) < (case when x.role='s' then 4 else 6 end) then raise exception 'পিন ছোট হয়েছে'; end if;
    update users set pin=crypt(p_val,gen_salt('bf',8)),fails=0,lock_until=null where id=p_id; delete from sessions where user_id=p_id and user_id<>u.id;
  elsif p_do='class' then update users set class=p_val::int where id=p_id and role='s' and p_val::int between 9 and 12;
  elsif p_do='remove' then
    if x.role='a' then raise exception 'অ্যাডমিন বাদ দেওয়া যাবে না'; end if;
    update users set active=false, code=code||'-x'||id where id=p_id; delete from sessions where user_id=p_id;
  end if;
end $$;

create or replace function public.tx_exam_save(p_token text, p jsonb, p_mcq text, p_cq text) returns int
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); f1 uuid; f2 uuid; r int;
begin
  if length(coalesce(p_mcq,''))>7500000 or length(coalesce(p_cq,''))>7500000 then raise exception 'PDF ৫ MB-এর মধ্যে রাখুন'; end if;
  if length(trim(p->>'title'))<2 then raise exception 'পরীক্ষার নাম দিন'; end if;
  if (p->>'mcq_min')::int>0 and (p_mcq is null or jsonb_array_length(p->'key')=0) then raise exception 'MCQ-র PDF ও উত্তরমালা দিন'; end if;
  if (p->>'cq_min')::int>0 and p_cq is null then raise exception 'লিখিত প্রশ্নের PDF দিন'; end if;
  if (p->>'mcq_min')::int=0 and (p->>'cq_min')::int=0 then raise exception 'MCQ বা লিখিত, অন্তত একটা অংশ দিন'; end if;
  if (p->>'start')::timestamptz < now()-interval '5 minutes' then raise exception 'শুরুর সময় পেরিয়ে গেছে'; end if;
  if p_mcq is not null then insert into files(data) values(decode(p_mcq,'base64')) returning id into f1; end if;
  if p_cq is not null then insert into files(data) values(decode(p_cq,'base64')) returning id into f2; end if;
  insert into exams(title,class,subject,chapter,start_at,mcq_min,gap_min,cq_min,mcq_file,cq_file,mcq_code,cq_code,key,cq,neg,created_by)
   values(trim(p->>'title'),(p->>'class')::int,p->>'subject',coalesce(p->>'chapter',''),(p->>'start')::timestamptz,(p->>'mcq_min')::int,(p->>'gap_min')::int,(p->>'cq_min')::int,
     f1,f2,p->>'mcq_code',p->>'cq_code',p->'key',p->'cq',coalesce((p->>'neg')::numeric,0),u.id) returning id into r;
  return r;
end $$;
create or replace function public.tx_exams(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta');
begin return coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'class',e.class,'subject',e.subject,'chapter',e.chapter,'start',e.start_at,'ends',ends(e),
   'mcq_min',e.mcq_min,'gap_min',e.gap_min,'cq_min',e.cq_min,'mcq_n',jsonb_array_length(e.key),'cq',e.cq,'mcq_code',e.mcq_code,'cq_code',e.cq_code,'published',e.published_at is not null,
   'subs',(select count(*) from subs where exam_id=e.id),'cqs',(select count(*) from subs where exam_id=e.id and cq_at is not null),
   'marked',(select count(*) from subs where exam_id=e.id and marked_at is not null)) order by e.start_at desc) from exams e),'[]'); end $$;
create or replace function public.tx_exam(p_token text, p_exam int) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); e trigo.exams;
begin
  select * into e from exams where id=p_exam;
  return jsonb_build_object('key',e.key,'rows',coalesce((select jsonb_agg(jsonb_build_object('user',x.id,'name',x.name,'code',x.code,'guardian',x.guardian,'sub',s.id,'started',s.started_at,
    'mcq',s.mcq_at is not null,'mcq_score',s.mcq_score,'cq',s.cq_at is not null,'pages',s.page_count,'late',s.late,'by',s.claimed_by,'by_name',(select name from users where id=s.claimed_by),
    'cq_score',s.cq_score,'marked',s.marked_at is not null,'viva',s.viva,
    'events',(select coalesce(jsonb_agg(jsonb_build_object('k',v.kind,'sec',v.sec,'note',v.note,'at',v.client_at) order by v.client_at),'[]') from events v where v.sub_id=s.id)) order by x.name)
   from users x left join subs s on s.user_id=x.id and s.exam_id=e.id where x.role='s' and x.class=e.class and (x.active or s.id is not null)),'[]'));
end $$;
create or replace function public.tx_exam_do(p_token text, p_exam int, p_do text) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'a'); e trigo.exams; s trigo.subs; i int;
begin
  select * into e from exams where id=p_exam for update;
  if p_do='publish' then
    if e.published_at is not null then return; end if;
    if now()<ends(e) then raise exception 'পরীক্ষা এখনো শেষ হয়নি'; end if;
    if exists(select 1 from subs where exam_id=e.id and cq_at is not null and marked_at is null) then raise exception 'সব খাতা এখনো কাটা হয়নি'; end if;
    for s in select * from subs where exam_id=e.id and mcq is not null loop
      for i in 0..jsonb_array_length(e.key)-1 loop
        perform bump(s.user_id,e.subject,e.chapter,e.key->i->>'t',coalesce(s.mcq->>i = e.key->i->>'a',false)); end loop;
    end loop;
    delete from pages where kind='proof' and sub_id in (select id from subs where exam_id=e.id);
    update exams set published_at=now() where id=e.id;
  elsif p_do='delete' then
    delete from exams where id=e.id; delete from files where id in (e.mcq_file,e.cq_file);
  end if;
end $$;

-- খাতা: সব টিচার এক তালিকা থেকে নেন, নাম লুকানো
create or replace function public.tx_scripts(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta');
begin return coalesce((select jsonb_agg(jsonb_build_object('sub',s.id,'exam',e.id,'title',e.title,'class',e.class,'subject',e.subject,'cq',e.cq,'pages',s.page_count,'late',s.late,
   'by',s.claimed_by,'by_name',(select name from users where id=s.claimed_by),'marked',s.marked_at is not null,'score',s.cq_score,'n',rn) order by e.start_at desc,rn)
  from (select *,row_number() over(partition by exam_id order by md5(id::text||exam_id)) rn from subs where cq_at is not null) s join exams e on e.id=s.exam_id where e.published_at is null),'[]'); end $$;
create or replace function public.tx_script(p_token text, p_sub int) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta');
begin return (select jsonb_build_object('sub',s.id,'marks',s.marks,'ann',s.ann,'by',s.claimed_by,'by_name',(select name from users where id=s.claimed_by),'marked',s.marked_at is not null,
   'pages',s.page_count,'late',s.late,'cq',e.cq,'title',e.title,'cq_file',e.cq_file,'cq_code',e.cq_code,'published',e.published_at is not null,
   'proofs',(select count(*) from pages where sub_id=s.id and kind='proof')) from subs s join exams e on e.id=s.exam_id where s.id=p_sub); end $$;
create or replace function public.tx_claim(p_token text, p_sub int, p_on boolean) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); s trigo.subs;
begin
  select * into s from subs where id=p_sub for update;
  if p_on then
    if s.claimed_by is not null and s.claimed_by<>u.id and u.role<>'a' then raise exception 'খাতাটি অন্য একজন টিচার নিয়েছেন'; end if;
    update subs set claimed_by=u.id where id=p_sub;
  elsif s.claimed_by=u.id or u.role='a' then update subs set claimed_by=null where id=p_sub; end if;
end $$;
create or replace function public.tx_mark(p_token text, p_sub int, p_marks jsonb, p_ann jsonb, p_done boolean) returns numeric
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); s trigo.subs; e trigo.exams; t numeric; k text; v numeric; m numeric;
begin
  select * into s from subs where id=p_sub for update; select * into e from exams where id=s.exam_id;
  if e.published_at is not null then raise exception 'ফল প্রকাশ হয়ে গেছে'; end if;
  if s.claimed_by is distinct from u.id then raise exception 'আগে “আমি কাটব” চাপুন'; end if;
  if length(p_ann::text)>1500000 then raise exception 'দাগ বেশি হয়ে গেছে'; end if;
  for k,v in select key,(value->>'v')::numeric from jsonb_each(p_marks) loop
    m := (e.cq->'parts'->>split_part(k,'-',2)::int)::numeric;
    if m is null or split_part(k,'-',1)::int not between 0 and (e.cq->>'n')::int-1 or v<0 or v>m then raise exception 'নম্বর সীমার বাইরে'; end if;
  end loop;
  select coalesce(sum((value->>'v')::numeric),0) into t from jsonb_each(p_marks);
  if t>(e.cq->>'full')::numeric then raise exception 'মোট নম্বর পূর্ণমানের বেশি হয়ে গেছে'; end if;
  update subs set marks=p_marks, ann=p_ann, cq_score=t, marked_at=case when p_done then now() end where id=p_sub;
  return t;
end $$;
create or replace function public.tx_viva(p_token text, p_sub int, p_v numeric) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); begin update subs set viva=p_v where id=p_sub; end $$;
create or replace function public.tx_reports(p_token text) returns jsonb
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta');
begin return jsonb_build_object('rows',coalesce((select jsonb_agg(jsonb_build_object('id',id,'key',qkey,'body',body,'at',at) order by at desc) from reports where not done),'[]'),
  'bank',(select count(*) from questions where live),'mb',round(pg_database_size(current_database())/1048576.0)); end $$;
create or replace function public.tx_report_do(p_token text, p_id int, p_off boolean) returns void
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); k text;
begin
  update reports set done=true where id=p_id returning qkey into k;
  if p_off and k like 'db%' then update questions set live=false where id=substr(k,3)::int; end if;
end $$;
create or replace function public.tx_bank_add(p_token text, p_rows jsonb) returns int
language plpgsql security definer set search_path = trigo, extensions, pg_temp as $$
declare u trigo.users := who(p_token,'ta'); n int;
begin
  insert into questions(lvl,subject,chapter,topic,q,opts,ans,why,source)
   select x->>'lvl',x->>'subject',x->>'chapter',x->>'topic',x->>'q',x->'opts',(x->>'ans')::int,x->>'why',coalesce(x->>'source','') from jsonb_array_elements(p_rows) x
   where jsonb_array_length(x->'opts')=4 and length(x->>'why')>5 on conflict do nothing;
  get diagnostics n = row_count; return n;
end $$;

-- কেবল tx_* ফাংশন খোলা, বাকি সব বন্ধ
revoke all on all tables in schema trigo from public;
revoke all on all functions in schema trigo from public;
do $$ declare f record; begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  for f in select oid::regprocedure p from pg_proc where pronamespace='public'::regnamespace and proname like 'tx\_%' loop
    execute format('revoke all on function %s from public',f.p); execute format('grant execute on function %s to anon',f.p); end loop;
end $$;
notify pgrst, 'reload schema';
