-- กองกลางแผนก (แยกจากตารางใบยืม/ส่งเวร) — วางทั้งไฟล์ใน Supabase > SQL Editor แล้วกด Run
create extension if not exists pgcrypto with schema extensions;

create table if not exists or_fund (
  id int primary key default 1 check (id = 1),
  view_hash text not null,
  admin_hash text not null,
  data jsonb not null default '{}'::jsonb,
  rev int not null default 0,
  updated_at timestamptz not null default now()
);
-- ไม่มีใครอ่าน/แก้ตารางตรง ๆ ได้ ต้องผ่านฟังก์ชันที่เช็กรหัสเท่านั้น
alter table or_fund enable row level security;
revoke all on or_fund from anon, authenticated;

create or replace function fund_setup(p_view text, p_admin text) returns text
language plpgsql security definer set search_path = public, extensions as $$
begin
  if length(p_view) < 6 or length(p_admin) < 8 or p_view = p_admin then
    raise exception 'รหัสดูต้องยาว 6 ตัวขึ้นไป รหัสคนดูแลเงิน 8 ตัวขึ้นไป และห้ามซ้ำกัน';
  end if;
  insert into or_fund (id, view_hash, admin_hash)
  values (1, crypt(p_view, gen_salt('bf')), crypt(p_admin, gen_salt('bf')))
  on conflict (id) do update set view_hash = excluded.view_hash, admin_hash = excluded.admin_hash;
  return 'ตั้งรหัสเรียบร้อย';
end $$;

create or replace function fund_get(p_code text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare f or_fund; is_admin boolean;
begin
  select * into f from or_fund where id = 1;
  if not found then raise exception 'NOSETUP'; end if;
  is_admin := f.admin_hash = crypt(p_code, f.admin_hash);
  if not is_admin and f.view_hash <> crypt(p_code, f.view_hash) then
    perform pg_sleep(1); raise exception 'BADCODE';
  end if;
  return jsonb_build_object('data', f.data, 'rev', f.rev, 'admin', is_admin);
end $$;

create or replace function fund_save(p_code text, p_data jsonb, p_rev int) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare f or_fund;
begin
  select * into f from or_fund where id = 1 for update;
  if not found then raise exception 'NOSETUP'; end if;
  if f.admin_hash <> crypt(p_code, f.admin_hash) then perform pg_sleep(1); raise exception 'BADCODE'; end if;
  if f.rev <> p_rev then raise exception 'STALE'; end if;
  if octet_length(p_data::text) > 1000000 then raise exception 'TOOBIG'; end if;
  update or_fund set data = p_data, rev = rev + 1, updated_at = now() where id = 1;
  return f.rev + 1;
end $$;

revoke all on function fund_setup(text, text) from public, anon, authenticated;
revoke all on function fund_get(text) from public;
revoke all on function fund_save(text, jsonb, int) from public;
grant execute on function fund_get(text) to anon, authenticated;
grant execute on function fund_save(text, jsonb, int) to anon, authenticated;
notify pgrst, 'reload schema';

-- ขั้นสุดท้าย: เปิด New query ใหม่ แล้วรันบรรทัดนี้โดยเปลี่ยนเป็นรหัสของจริง (อย่าบันทึกรหัสจริงลง GitHub)
-- select fund_setup('รหัสสำหรับสมาชิกดู', 'รหัสคนดูแลเงิน');
