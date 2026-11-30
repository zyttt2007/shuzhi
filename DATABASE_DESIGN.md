# 蔬知 · 数据库设计说明（DATABASE_DESIGN.md）

> 配套文件：[supabase/schema.sql](supabase/schema.sql)（建表 + RLS）、[supabase/seed.sql](seed.sql)（36 种蔬菜种子数据）
> 本文件对应作业要求："对于数据库的设计要进行说明。如：表结构设计，主键外键，为什么这样设计等相关内容，要和前端内容设计联系起来。"

---

## 一、总体设计思路

- **后端**：Supabase（PostgreSQL 数据库 + Auth 用户认证 + Storage 对象存储 + Realtime 实时订阅）；
- **前端**：个人网站「蔬知」保持纯静态 HTML/CSS/JS，通过 `supabase-js` 直连 Supabase，
  不再依赖本地 `vegetables.json`，做到「前端不改架构，后端即插即用」；
- **数据库设计四原则**：

| 原则 | 含义 | 本项目的落地 |
|------|------|--------------|
| 一实体一表 | 每类业务对象独立成表，不混存 | 用户、分类、蔬菜、相克关系、收藏、答题记录各一表 |
| 关系用外键 | 表间关联用外键表达，由数据库保证一致性 | `vegetables.category_id`、`favorites.user_id` 等 |
| 多对多用桥表 | 两个实体互相"多对多"时必须用中间表 | `favorites`（用户↔蔬菜）、`food_conflicts`（蔬菜↔食物） |
| 权限用 RLS | 权限下沉到数据库，前端不写权限判断 | 公共数据只读、管理员可写、个人数据仅本人可见 |

---

## 二、ER 关系图

```mermaid
erDiagram
    auth_users      ||--|| profiles       : "1:1 主键复用"
    profiles        ||--o{ favorites      : "一个用户多条收藏"
    profiles        ||--o{ quiz_records   : "一个用户多条成绩"
    categories      ||--o{ vegetables     : "一个分类多种蔬菜"
    vegetables      ||--o{ food_conflicts : "一种蔬菜多条相克"
    vegetables      ||--o{ favorites      : "一种蔬菜被多人收藏"
    vegetables      ||--o{ quiz_records   : "一种蔬菜被多次出题"

    profiles {
        uuid id PK "= auth.users.id"
        text username "唯一"
        text role "admin/user"
    }
    categories {
        bigint id PK
        text name "唯一"
    }
    vegetables {
        bigint id PK
        bigint category_id FK
        text name "唯一"
        text fun_fact
    }
    food_conflicts {
        bigint id PK
        bigint veg_id FK
        bigint conflict_veg_id FK "自关联"
        text food_name
    }
    favorites {
        bigint id PK
        uuid user_id FK
        bigint veg_id FK
    }
    quiz_records {
        bigint id PK
        uuid user_id FK
        bigint veg_id FK
        int score
    }
```

`auth_users` 是 Supabase Auth 平台自带的系统表，业务侧不直接改，只通过 `profiles` 挂靠。

---

## 三、表结构详解

### 表 1 `profiles` —— 用户资料表

| 字段 | 类型 | 约束 | 说明 |
|------|------|------|------|
| `id` | uuid | **PK**，FK → `auth.users(id)` ON DELETE CASCADE | 直接复用 Auth 的用户 id |
| `username` | text | NOT NULL, UNIQUE | 用户名，唯一防重名 |
| `nickname` | text | default '' | 昵称 |
| `avatar_url` | text | default '' | 头像地址 |
| `role` | text | NOT NULL, CHECK IN ('admin','user') | 角色，决定能否进管理后台 |
| `created_at` | timestamptz | NOT NULL default now() | 注册时间 |

**为什么这样设计**：Supabase 的 `auth.users` 是平台托管的系统表，只该存登录凭证。
若把昵称、头像、角色塞进去，既污染系统表也难以升级。
因此业务字段另建 `profiles`，用**同一个主键**与 `auth.users` 形成"一对一"——
好处是 RLS 里可以直接用 `auth.uid() = id` 定位当前用户，不需要额外的关联查询。

### 表 2 `categories` —— 蔬菜分类表

| 字段 | 类型 | 约束 | 说明 |
|------|------|------|------|
| `id` | bigserial | **PK** | 自增主键 |
| `name` | text | NOT NULL, UNIQUE | 分类名（瓜茄类、绿叶菜…） |
| `emoji` | text | default '' | 分类图标 |
| `sort_order` | int | default 0 | 排序号，控制筛选按钮顺序 |

**为什么这样设计**：如果把分类当作字符串直接写在 `vegetables` 表里，
同一分类会重复出现几十次，改名要改几十行，还容易写错（"绿叶菜" / "绿叶蔬菜"）。
独立成表后蔬菜表只存 `category_id`，**消除冗余**；
同时前端「分类筛选按钮」可以直接 `select` 这张表动态生成，**新增分类不用改任何前端代码**。

### 表 3 `vegetables` —— 蔬菜主表（信息管理核心）

| 字段 | 类型 | 约束 | 对应前端 |
|------|------|------|----------|
| `id` | bigserial | **PK** | 卡片/详情的唯一标识 |
| `category_id` | bigint | **FK** → `categories(id)`，NOT NULL，ON DELETE RESTRICT | 分类筛选 |
| `name` | text | NOT NULL, UNIQUE | 卡片标题、搜索 |
| `emoji` / `gradient` | text | default '' | 图片加载失败时的回退样式 |
| `image_path` | text | default '' | 卡片图片（仓库相对路径或 Storage 对象路径） |
| `alias` | text | default '' | 别名（详情弹窗） |
| `origin` / `season` | text | default '' | 产地、时令（详情 + 出题线索） |
| `description` | text | default '' | 简介（前端字段名 `desc`） |
| `nutrition` / `benefits` | **text[]** | default '{}' | 营养、功效清单（Postgres 数组，前端直接 `map` 渲染标签） |
| `compatible` | **text[]** | default '{}' | 相宜搭配清单（数组） |
| `tips` / `cooking` | text | default '' | 小贴士、做法 |
| `fun_fact` | text | default '' | **趣味冷知识**（详情弹窗亮点区块） |
| `created_by` | uuid | FK → `profiles(id)` ON DELETE SET NULL | 记录谁维护的数据 |
| `created_at` | timestamptz | NOT NULL default now() | 入库时间 |

**为什么这样设计**：
① 字段与前端「蔬知」的 `vegetables.json` **一一对应**，迁移时前端只换数据源、不改渲染逻辑；
② `ON DELETE RESTRICT` 让"还被蔬菜引用的分类"无法删除，**由数据库兜住完整性**，不靠前端自觉；
③ `created_by` 用 `SET NULL`，维护人注销后数据仍在（数据比人重要）。

### 表 4 `food_conflicts` —— 食物相克关系表

| 字段 | 类型 | 约束 | 说明 |
|------|------|------|------|
| `id` | bigserial | **PK** | — |
| `veg_id` | bigint | **FK** → `vegetables(id)` ON DELETE CASCADE | 主动方（哪种蔬菜） |
| `food_name` | text | NOT NULL | 相克的食物名 |
| `reason` | text | default '' | 相克原因（详情弹窗里展示） |
| `conflict_veg_id` | bigint | **FK** → `vegetables(id)` ON DELETE SET NULL | 若对方也是站内蔬菜则指向它 |
| — | — | UNIQUE(`veg_id`,`food_name`) | 同一条相克关系不允许重复登记 |

**为什么这样设计**：相克是典型的**多对多**（一种蔬菜和多种食物相克，一种食物也可能和多菜相克）。
如果塞进蔬菜表用逗号串存，前端就无法做"输入两种食材查关系"这种双向查询。
独立成关系表后，双向查询就是一次 `join`；
`conflict_veg_id` 是**自关联外键**——当相克方恰好也是站内蔬菜时（如"菠菜↔豆腐"），
可以精确指过去，前端就能反查出对方卡片。

### 表 5 `favorites` —— 收藏表（用户↔蔬菜 多对多桥表）

| 字段 | 类型 | 约束 | 说明 |
|------|------|------|------|
| `id` | bigserial | **PK** | — |
| `user_id` | uuid | **FK** → `profiles(id)` ON DELETE CASCADE | 谁收藏 |
| `veg_id` | bigint | **FK** → `vegetables(id)` ON DELETE CASCADE | 收藏了哪种蔬菜 |
| `created_at` | timestamptz | NOT NULL default now() | 收藏时间 |
| — | — | **UNIQUE(`user_id`,`veg_id`)** | 同一人同一种菜只能收藏一次 |

**为什么这样设计**：这是**多对多**的标准解法——桥表。两个外键分别指向两端实体；
**联合唯一约束**把"不能重复收藏"这条业务规则**写进数据库**，
即使前端按钮被连点，数据库也会拒绝，个人中心列表永远不会出现重复项。
两个外键都用 `CASCADE`：用户注销或蔬菜下架时，收藏记录自动清理，不留孤儿数据。

### 表 6 `quiz_records` —— 答题成绩表

| 字段 | 类型 | 约束 | 说明 |
|------|------|------|------|
| `id` | bigserial | **PK** | — |
| `user_id` | uuid | **FK** → `profiles(id)` ON DELETE CASCADE | 谁答的 |
| `veg_id` | bigint | **FK** → `vegetables(id)` ON DELETE SET NULL | 这道题考的是哪种蔬菜 |
| `score` | int | NOT NULL default 0 | 本次得分 |
| `streak` | int | NOT NULL default 0 | 连击数 |
| `created_at` | timestamptz | NOT NULL default now() | 答题时间 |

**为什么这样设计**：作业达标线是"多次练习最高分达到 80 分"，需要能统计**历史最高分和练习次数**。
如果在 `profiles` 里放一个 `best_score` 字段，就只能看到当前值、无法回溯，也会产生并发覆盖问题。
改成**流水表**（每次答题一行）后，用聚合即可算出最高分与练习次数，
并且天然支持"答题趋势""错题统计"等后续扩展。
为方便前端，配套提供了：

- 视图 `v_user_best_score`：每个用户的最高分 + 练习次数；
- RPC 函数 `my_best_score()`：前端一次 `rpc` 调用即拿到当前用户成绩（**体现 Supabase 数据库函数能力**）。

---

## 四、主键 / 外键一览

| 表 | 主键 | 外键 | 级联策略 | 设计意图 |
|----|------|------|----------|----------|
| `profiles` | `id` (uuid) | `id` → `auth.users(id)` | CASCADE | 与登录凭证一一对应，注销即清资料 |
| `categories` | `id` | — | — | 独立维度表 |
| `vegetables` | `id` | `category_id` → `categories` | **RESTRICT** | 分类被引用时禁止删除，保证完整性 |
| | | `created_by` → `profiles` | SET NULL | 维护人注销后数据保留 |
| `food_conflicts` | `id` | `veg_id` → `vegetables` | CASCADE | 蔬菜删除，其相克记录一并清理 |
| | | `conflict_veg_id` → `vegetables` | SET NULL | 对方下架时关系降级为纯文本 |
| `favorites` | `id` | `user_id` → `profiles` | CASCADE | 用户注销清空收藏 |
| | | `veg_id` → `vegetables` | CASCADE | 蔬菜下架清空收藏 |
| `quiz_records` | `id` | `user_id` → `profiles` | CASCADE | 用户注销清空成绩 |
| | | `veg_id` → `vegetables` | SET NULL | 蔬菜下架不影响历史成绩 |

**RESTRICT / CASCADE / SET NULL 的取舍逻辑**：
删父行时，子数据"没有意义就该跟随删除"→ CASCADE；
"还有用但关联对象没了"→ SET NULL；
"删了会破坏其他数据"→ RESTRICT。

---

## 五、行级安全 RLS 策略

| 表 | 读 | 写 | 策略名 |
|----|----|----|--------|
| `profiles` | 所有人可读（展示昵称） | 仅本人可改自己资料 | `p_profiles_select` / `p_profiles_update` |
| `categories` | 所有人可读 | 仅管理员 | `p_categories_read` / `p_categories_write` |
| `vegetables` | 所有人可读 | 仅管理员 | `p_vegetables_read` / `p_vegetables_write` |
| `food_conflicts` | 所有人可读 | 仅管理员 | `p_conflicts_read` / `p_conflicts_write` |
| `favorites` | 仅本人 | 仅本人 | `p_fav_all` |
| `quiz_records` | 仅本人 | 仅本人 | `p_quiz_all` |

管理员判定用数据库函数 `public.is_admin()`：
查 `profiles` 里当前 `auth.uid()` 的 `role` 是否为 `admin`。
**把权限写进数据库**意味着：即使有人拿着 anon key 直接调 API 试图改蔬菜数据，也会被数据库拒绝——
这是单纯在前端写 `if (isAdmin)` 做不到的安全性。

---

## 六、用到的 Supabase 功能清单

| Supabase 功能 | 在本项目中的用途 |
|---------------|------------------|
| **Auth 认证** | 邮箱注册 / 登录 / 登出，会话持久化 |
| **Postgres 数据库** | 6 张表、外键约束、UNIQUE 约束、CHECK 约束、索引 |
| **Database Functions / RPC** | `my_best_score()` 成绩统计函数；`is_admin()` 权限判定 |
| **Views 视图** | `v_user_best_score` 用户最高分视图 |
| **Database Triggers** | `on_auth_user_created` 注册即自动建 `profiles` 资料 |
| **Row Level Security** | 6 张表的细粒度权限控制 |
| **Storage 对象存储** | `vegetable-images` 桶，管理员在后台直接上传蔬菜图片 |
| **Realtime 实时订阅** | 详情弹窗评论区实时刷新（可选加分项） |

---

## 七、与前端设计的联系（作业要求"要和前端内容设计联系起来"）

| 前端功能 | 数据来源 | 说明 |
|----------|----------|------|
| 首页搜索联想 | `vegetables`（`name` / `alias`） | 原前端读本地 JSON，现改为读数据库 |
| 蔬菜卡片列表 | `vegetables` + `categories` | 图片用 `image_path`，失败回退 `emoji`+`gradient` |
| 分类筛选按钮 | `categories` | 按钮由表动态生成，新增分类无需改码 |
| 详情弹窗 | `vegetables` + `food_conflicts` | 冷知识 `fun_fact`、相克列表由关系表查出 |
| 食物相克查询 | `food_conflicts` | 支持"蔬菜↔蔬菜"自关联精确匹配 |
| 趣味问答游戏 | `vegetables`（出题）+ `quiz_records`（写成绩） | 答完一题写一条流水，聚合算最高分 |
| 记忆翻牌游戏 | 前端静态 | 通关可选写入 `quiz_records` |
| 登录 / 注册 | Supabase **Auth** + `profiles` 触发器 | 注册后自动生成资料行 |
| 我的收藏 | `favorites` | 卡片"收藏"按钮写库，个人中心读库 |
| 我的成绩 | `v_user_best_score` / `rpc my_best_score()` | 展示最高分与练习次数，判断是否达 80 分 |
| 管理后台 | `vegetables` / `categories` / `food_conflicts` CRUD + **Storage** | 权限由 `is_admin()` + RLS 把关 |

---

## 八、部署与初始化步骤

1. 在 [supabase.com](https://supabase.com) 新建项目，记下 **Project URL** 与 **anon key**；
2. 打开 **SQL Editor**，粘贴执行 `supabase/schema.sql`（建表 + RLS + Storage 桶）；
3. 再执行 `supabase/seed.sql`（导入 6 个分类、36 种蔬菜、99 条相克关系）；
4. 打开 **Authentication → Sign In / Providers → Email**，**关闭 "Confirm email"**（本站用「用户名@shuzhi.local」这种内部邮箱注册，收不到确认邮件，必须关掉否则注册后无法登录）；
5. 在前端 `supabase/config.js` 里填入 URL 与 anon key；
6. 打开网站注册一个账号，然后在 SQL Editor 执行一次：
   ```sql
   update public.profiles set role = 'admin' where username = '你的用户名';
   ```
   该账号即成为管理员，可进入管理后台维护数据；
7. 在 **Storage** 里确认 `vegetable-images` 桶已创建且为 **Public**（schema.sql 已自动创建，管理员后台上传的图片才能被前端直接访问）。

---

## 九、设计小结（为什么这套设计能撑起"信息管理系统"）

- **用户管理**：用 Supabase Auth 做认证，`profiles` 做业务资料与角色，二者一对一，职责清晰；
- **信息管理**：`vegetables` 是主实体，`categories` 是维度，`food_conflicts` 是关系，构成完整的增删改查模型；
- **用户↔内容**：`favorites`、`quiz_records` 两张桥表/流水表把"人对内容的行为"沉淀成数据，让系统从"看板"变成"系统"；
- **完整性有保障**：外键 + 唯一约束 + CHECK 约束 + RLS，四道防线全部落在数据库层，前端只负责展示。
