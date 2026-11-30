-- =============================================================================
-- 蔬知 · 蔬菜信息管理系统  ——  Supabase / PostgreSQL 建表脚本（DDL + RLS）
-- 用法：Supabase 控制台 → SQL Editor → 新建查询 → 全文粘贴 → Run
-- 数据填充见同目录 seed.sql（36 种蔬菜），执行完本文件后再执行 seed.sql
--
-- 数据库设计说明（表结构 / 主键外键 / 为什么这样设计 / 与前端映射）
-- 详见项目根目录 DATABASE_DESIGN.md
-- =============================================================================

create extension if not exists "pgcrypto";

-- -----------------------------------------------------------------------------
-- 表 1  profiles  用户资料表
-- 设计理由：Supabase Auth 的 auth.users 由平台托管，只存登录凭证；
--          业务字段（昵称、头像、角色）另建表"一对一"挂靠，避免污染系统表。
--           主键 id 直接复用 auth.users.id —— 这样"用户表"与"登录凭证"天然一一对应，
--           也方便 RLS 里用 auth.uid() 直接定位当前用户。
-- -----------------------------------------------------------------------------
create table if not exists public.profiles (
    id         uuid primary key references auth.users(id) on delete cascade,
    username   text unique not null,                      -- 用户名唯一，防重名
    nickname   text default '',
    avatar_url text default '',
    role       text not null default 'user'
               check (role in ('admin', 'user')),         -- 角色决定能否进管理后台
    created_at timestamptz not null default now()
);

comment on table  public.profiles is '用户资料表：与 auth.users 一对一，存业务字段与角色';
comment on column public.profiles.role is 'admin=管理员可维护蔬菜数据；user=普通用户只读+收藏';

-- -----------------------------------------------------------------------------
-- 表 2  categories  蔬菜分类表
-- 设计理由：分类独立成表，蔬菜表只存 category_id，消除"分类字符串"重复存储；
--           前端「分类筛选按钮」直接由本表生成，增删分类不用改代码。
-- -----------------------------------------------------------------------------
create table if not exists public.categories (
    id         bigserial primary key,
    name       text unique not null,
    emoji      text default '',
    sort_order int default 0
);

-- -----------------------------------------------------------------------------
-- 表 3  vegetables  蔬菜主表（信息管理的核心实体）
-- 设计理由：一实体一表；category_id 外键指向分类表保证"分类必须已存在"；
--           ON DELETE RESTRICT 防止误删仍被引用的分类；图片只存 Storage 路径。
-- -----------------------------------------------------------------------------
create table if not exists public.vegetables (
    id          bigserial primary key,
    category_id bigint not null references public.categories(id)
                on update cascade on delete restrict,
    name        text unique not null,
    emoji       text default '',
    gradient    text default '',
    image_path  text default '',                          -- 指向 Storage 桶中的图片
    alias       text default '',
    origin      text default '',
    season      text default '',
    description text default '',                          -- 对应前端字段 desc
    nutrition   text[] default '{}',                      -- 营养清单：Postgres 数组，前端直接渲染
    benefits    text[] default '{}',                      -- 功效清单：同上
    compatible  text[] default '{}',                      -- 相宜搭配清单：同上
    tips        text default '',
    cooking     text default '',
    fun_fact    text default '',                          -- 前端详情弹窗的"趣味冷知识"
    created_by  uuid references public.profiles(id) on delete set null,
    created_at  timestamptz not null default now()
);

comment on column public.vegetables.image_path is 'Supabase Storage 对象路径，前端拼接公开 URL 使用';

-- -----------------------------------------------------------------------------
-- 表 4  food_conflicts  食物相克关系表
-- 设计理由：相克是"蔬菜 ↔ 食物"的多对多关系，用关系表承载；
--           对方若也是站内蔬菜则用 conflict_veg_id 自关联外键，否则只记 food_name；
--           联合唯一约束防止同一条相克关系被重复登记。
-- -----------------------------------------------------------------------------
create table if not exists public.food_conflicts (
    id              bigserial primary key,
    veg_id          bigint not null references public.vegetables(id) on delete cascade,
    food_name       text not null,
    reason          text default '',
    conflict_veg_id bigint references public.vegetables(id) on delete set null,
    unique (veg_id, food_name)
);

-- -----------------------------------------------------------------------------
-- 表 5  favorites  收藏表（用户 ↔ 蔬菜 多对多桥表）
-- 设计理由：一个用户可收藏多种蔬菜，一种蔬菜可被多人收藏 → 必须用桥表；
--           unique(user_id, veg_id) 保证"同一用户同一蔬菜"只收藏一次。
-- -----------------------------------------------------------------------------
create table if not exists public.favorites (
    id         bigserial primary key,
    user_id    uuid   not null references public.profiles(id) on delete cascade,
    veg_id     bigint not null references public.vegetables(id) on delete cascade,
    created_at timestamptz not null default now(),
    unique (user_id, veg_id)
);

-- -----------------------------------------------------------------------------
-- 表 6  quiz_records  答题成绩表
-- 设计理由：每次答题写一条流水，用聚合（视图/RPC）算"最高分 / 练习次数"，
--           而不是在用户表存一个"最高分"字段 —— 流水表可回溯、可扩展统计。
-- -----------------------------------------------------------------------------
create table if not exists public.quiz_records (
    id         bigserial primary key,
    user_id    uuid not null references public.profiles(id) on delete cascade,
    veg_id     bigint references public.vegetables(id) on delete set null,
    score      int  not null default 0,
    streak     int  not null default 0,
    created_at timestamptz not null default now()
);

-- 索引：外键列 + 高频过滤列
create index if not exists idx_veg_category on public.vegetables(category_id);
create index if not exists idx_fav_user     on public.favorites(user_id);
create index if not exists idx_quiz_user    on public.quiz_records(user_id);

-- 视图：每个用户的最高分与练习次数（对应个人中心"我的成绩"）
create or replace view public.v_user_best_score as
select p.id as user_id,
       p.username,
       coalesce(max(q.score), 0) as best_score,
       count(q.id)               as practice_count
from public.profiles p
left join public.quiz_records q on q.user_id = p.id
group by p.id, p.username;

-- RPC 函数：当前登录用户的成绩统计（前端直接 rpc('my_best_score') 调用，体现 Supabase 函数能力）
create or replace function public.my_best_score()
returns table (best_score int, practice_count bigint)
language sql
security definer
set search_path = public
as $$
    select coalesce(max(score), 0)::int, count(*)
    from public.quiz_records
    where user_id = auth.uid();
$$;

-- 触发器：注册新用户时自动在 profiles 建一条资料行
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.profiles (id, username, nickname)
    values (new.id,
            coalesce(new.raw_user_meta_data->>'username', split_part(new.email, '@', 1)),
            coalesce(new.raw_user_meta_data->>'nickname', ''))
    on conflict (id) do nothing;
    return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

-- =============================================================================
-- 行级安全 RLS：公共数据只读、管理员可写；个人数据仅本人可读写
-- =============================================================================
alter table public.profiles      enable row level security;
alter table public.categories    enable row level security;
alter table public.vegetables    enable row level security;
alter table public.food_conflicts enable row level security;
alter table public.favorites     enable row level security;
alter table public.quiz_records  enable row level security;

-- 管理员判定辅助函数
create or replace function public.is_admin()
returns boolean
language sql
security definer
set search_path = public
as $$
    select exists (select 1 from public.profiles
                   where id = auth.uid() and role = 'admin');
$$;

-- profiles：本人可读写，其他登录用户可读昵称（用于展示）
drop policy if exists p_profiles_select on public.profiles;
create policy p_profiles_select on public.profiles
    for select using (true);

drop policy if exists p_profiles_update on public.profiles;
create policy p_profiles_update on public.profiles
    for update using (auth.uid() = id) with check (auth.uid() = id);

-- categories / vegetables / food_conflicts：所有人可读，仅管理员可写
drop policy if exists p_categories_read on public.categories;
create policy p_categories_read on public.categories for select using (true);
drop policy if exists p_categories_write on public.categories;
create policy p_categories_write on public.categories
    for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_vegetables_read on public.vegetables;
create policy p_vegetables_read on public.vegetables for select using (true);
drop policy if exists p_vegetables_write on public.vegetables;
create policy p_vegetables_write on public.vegetables
    for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists p_conflicts_read on public.food_conflicts;
create policy p_conflicts_read on public.food_conflicts for select using (true);
drop policy if exists p_conflicts_write on public.food_conflicts;
create policy p_conflicts_write on public.food_conflicts
    for all using (public.is_admin()) with check (public.is_admin());

-- favorites / quiz_records：仅本人可读写（auth.uid() 直接对应 profiles.id）
drop policy if exists p_fav_all on public.favorites;
create policy p_fav_all on public.favorites
    for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists p_quiz_all on public.quiz_records;
create policy p_quiz_all on public.quiz_records
    for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- =============================================================================
-- Storage：蔬菜图片桶（前端管理员上传图片用）
-- =============================================================================
insert into storage.buckets (id, name, public)
values ('vegetable-images', 'vegetable-images', true)
on conflict (id) do nothing;

drop policy if exists p_storage_read on storage.objects;
create policy p_storage_read on storage.objects
    for select using (bucket_id = 'vegetable-images');

drop policy if exists p_storage_write on storage.objects;
create policy p_storage_write on storage.objects
    for insert with check (bucket_id = 'vegetable-images' and public.is_admin());

-- =============================================================================
-- 完成后请继续执行 seed.sql 导入 36 种蔬菜与分类数据
-- =============================================================================
