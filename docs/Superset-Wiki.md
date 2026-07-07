# Apache Superset 数据平台 — 操作手册

> 版本: Superset 6.0.0  
> 数据源: ClickHouse  
> 认证方式: LDAP + 自定义行级权限(RLS)

---

## 目录

- [1. 平台概述](#1-平台概述)
- [2. 快速入门：从数据到看板](#2-快速入门从数据到看板)
- [3. 行级权限控制（RLS）](#3-行级权限控制rls)
- [4. 用户与角色管理](#4-用户与角色管理)
- [5. 常见问题](#5-常见问题)

---

## 1. 平台概述

### 1.1 架构

```
用户浏览器
     │
     ▼
  ┌──────────────────────────────────────────┐
  │           Superset Web (8088)             │
  │  ┌─────────┐ ┌──────────┐ ┌───────────┐  │
  │  │ Chart   │ │ Dashboard│ │ SQL Lab   │  │
  │  └────┬────┘ └────┬─────┘ └─────┬─────┘  │
  └───────┼───────────┼─────────────┼────────┘
          │           │             │
          ▼           ▼             ▼
  ┌──────────┐ ┌──────────┐ ┌──────────────────┐
  │ PostgreSQL│ │  Redis   │ │   ClickHouse     │
  │ (元数据)  │ │ (缓存)   │ │   (业务数据)     │
  └──────────┘ └──────────┘ └──────────────────┘
                                      │
                              ┌───────┴───────┐
                              │  RLS 映射表    │
                              │ user_group_map │
                              │ group_rls_map  │
                              │ user_rls_map   │
                              └───────────────┘
```

> [此处插入架构图]

### 1.2 核心概念

| 概念 | 说明 |
|------|------|
| **DataSet（数据集）** | 数据源的 SQL 查询定义，图表的底层数据来源 |
| **Chart（图表）** | 基于数据集创建的可视化（柱状图、折线图、表格等） |
| **Dashboard（看板）** | 多个图表的组合页面 |
| **SQL Lab** | 在线 SQL 查询工具 |
| **RLS** | 行级权限控制，不同用户看到同一数据集的不同数据行 |

### 1.3 登录方式

| 地址 | 说明 |
|------|------|
| http://localhost:8088 | Superset Web |
| http://localhost:8080 | LDAP 管理后台 |

**预设账号：**

| 用户名 | 密码 | 角色 | 说明 |
|--------|------|------|------|
| `admin` | `admin` | Admin | 管理员，拥有全部权限 |
| `alice` | `alice123` | Admin | 管理员 |
| `superset_admin` | `admin123` | Admin | 管理员 |
| `bob` | `bob123` | Gamma | 普通用户 |

---

## 2. 快速入门：从数据到看板

### 2.1 前提条件

在 ClickHouse 中已有业务数据表，如：

```sql
-- 示例表
CREATE TABLE dws_visitation_daily (
    visit_date    Date,
    region_name   String,
    store_code    String,
    visit_count   Int32,
    department    String
) ENGINE = MergeTree()
ORDER BY (visit_date, region_name);
```

### 2.2 添加数据库连接

**操作路径：**
```
Data → Databases → ＋ Database
```

**填写连接信息：**

> [此处插入添加数据库截图]

| 字段 | 填写内容 |
|------|---------|
| Database Name | ClickHouse（自定义） |
| SQL Alchemy URI | `clickhouse://default:password@host:8123/database_name` |

点击 **Test Connection** 验证连接成功后保存。

### 2.3 创建数据集（DataSet）

**操作路径：**
```
Data → Datasets → ＋ DataSet
```

> [此处插入创建数据集截图]

**方式一：直接输入 SQL（推荐）**

选择 ClickHouse 数据库后，在 SQL 编辑框中输入：

```sql
SELECT * FROM dws_visitation_daily
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

> 其中 `{{ rls_filter('表标识') }}` 是行级权限过滤函数，会自动根据登录用户追加 WHERE 条件。
> 不加此函数则没有行级权限控制，所有用户看到相同数据。

**方式二：从表自动创建**

选择 ClickHouse → 选择数据库 → 选择表 → 创建

### 2.4 创建图表（Chart）

**操作路径：**
```
Charts → ＋ Chart
```

> [此处插入创建图表步骤截图]

1. 选择刚创建的数据集
2. 选择图表类型（表格 / 柱状图 / 折线图 等）
3. 配置维度和指标

| 概念 | 说明 | 示例 |
|------|------|------|
| **维度（Dimension）** | 分组的字段 | `region_name`、`visit_date` |
| **指标（Metric）** | 聚合计算的字段 | `SUM(visit_count)` |
| **筛选条件（Filters）** | 固定过滤 | `visit_date > '2024-01-01'` |

4. 点击 **Run** 预览
5. 点击 **Save** 保存

### 2.5 创建看板（Dashboard）

**操作路径：**
```
Dashboards → ＋ Dashboard
```

> [此处插入创建看板截图]

1. 输入看板名称
2. 进入看板后点击 **Edit Dashboard**
3. 点击 **＋ Charts** 选择已有图表加入
4. 拖拽调整布局
5. 点击 **Save** 保存

### 2.6 看板布局建议

| 要素 | 建议 |
|------|------|
| 顶部 | 关键指标（KPI）卡片 |
| 中部 | 趋势图、分布图 |
| 底部 | 明细数据表格 |
| 筛选器 | 全局时间范围、区域筛选 |

> [此处插入看板布局截图]

---

## 3. 行级权限控制（RLS）

### 3.1 为什么要用 RLS

**场景：** 不同部门的用户登录 Superset 后，看到的是自己部门的数据。

- HR 部门经理 Alice → 只能看到 HR 相关数据
- IT 部门经理 Bob → 只能看到 IT 相关数据
- Admin → 看到全部数据

**解决方案：** 通过 Jinja 模板函数 `rls_filter()`，在查询 SQL 中动态追加 WHERE 条件。

### 3.2 实现原理

```
用户 Alice 登录 Superset
        │
        ▼
打开 Dashboard → 执行 SQL 查询
        │
        ▼
Jinja 模板渲染:
  {{ rls_filter('dws_visitation_daily') }}
        │
        ▼
rls_filter() 查询 ClickHouse RLS 映射表
        │
        ├── user_group_map_it  →  Alice 属于 HR_Team 组
        ├── group_rls_map_it   →  HR_Team 能看到 region = 'SH','BJ'
        └── user_rls_map_it    →  Alice 个人额外能看到 region = 'EXTRA'
        │
        ▼
生成最终 SQL:
  SELECT * FROM dws_visitation_daily
  WHERE 1=1 AND region_name IN ('SH','BJ','EXTRA')
        │
        ▼
Alice 只看到 SH / BJ / EXTRA 的数据，看不到其他区域
```

> [此处插入 RLS 流程图]

### 3.3 RLS 权限组成

RLS 权限由两部分**叠加**组成：

```
用户最终权限 = 所在组的权限 + 个人额外权限
```

| 类型 | 存储表 | 说明 | 适用场景 |
|------|--------|------|---------|
| **组权限** | `user_group_map_xx` + `group_rls_map_xx` | 按组批量管理 | 80% 的用户 |
| **个人权限** | `user_rls_map_xx` | 按个人例外管理 | 20% 的特殊用户 |

### 3.4 配置组权限

**第一步：建表（一次性的，运维已执行）**

```sql
CREATE TABLE superset.user_group_map_it (
    username   String,
    group_name String
) ENGINE = MergeTree() ORDER BY (username, group_name);

CREATE TABLE superset.group_rls_map_it (
    group_name String,
    dataset    String,
    dimension  String,
    value      String
) ENGINE = MergeTree() ORDER BY (group_name, dataset, dimension);
```

**第二步：新建组并添加用户**

```sql
-- HR_Team 组包含 Alice 和 Bob
INSERT INTO superset.user_group_map_it VALUES
    ('alice', 'HR_Team'),
    ('bob', 'HR_Team');
```

**第三步：配置该组能看什么数据**

```sql
-- HR_Team 能看到 region_name 为 'SH' 和 'BJ' 的数据
INSERT INTO superset.group_rls_map_it VALUES
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'SH'),
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'BJ');
```

### 3.5 配置个人例外权限

如果 Alice 在组权限之外还需要多看一个区域：

```sql
INSERT INTO superset.user_rls_map_it VALUES
    ('alice', 'dws_visitation_daily', 'region_name', 'EXTRA');
```

此时 Alice 可以看到：`SH` + `BJ` + `EXTRA`  
Bob 只能看到：`SH` + `BJ`

### 3.6 权限生效规则

```
新增用户:   INSERT INTO user_group_map_it → 立即生效
新增权限:   INSERT INTO group_rls_map_it → 5分钟内生效
删除权限:   删除数据 + 执行清除缓存脚本 → 立即生效
用户离职:   DELETE FROM user_group_map_it → 5分钟内生效
个人例外:   INSERT INTO user_rls_map_it → 立即生效
```

### 3.7 清除缓存

修改 RLS 权限后，执行清除缓存脚本，Dashboard 将立即生效：

```bash
# Docker Compose 环境
bash clear-rls-cache.sh

# K8s 环境
bash k8s/clear-rls-cache.sh
```

> [此处插入执行清除缓存截图]

### 3.8 数据集 SQL 必须加模板函数

RLS 生效的前提是 dataset 的 SQL 中包含 `{{ rls_filter('表标识') }}`：

```sql
-- ✅ 正确：有 RLS 过滤
SELECT * FROM dws_visitation_daily
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}

-- ❌ 错误：没有 RLS 过滤，所有用户看到相同数据
SELECT * FROM dws_visitation_daily
```

### 3.9 多表 JOIN 时的 RLS

```sql
SELECT * FROM dws_visitation_daily d
LEFT JOIN dim_store s ON d.store_code = s.store_code
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

`user_rls_map` 中的 `dimension` 字段带别名：

| username | dataset | dimension | value |
|----------|---------|-----------|-------|
| alice | dws_visitation_daily | **d.region_name** | SH |
| alice | dws_visitation_daily | **s.store_type** | VIP |

### 3.10 维度多值

一个维度可以配置多个值：

```sql
-- 配置
INSERT INTO superset.group_rls_map_it VALUES
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'SH'),
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'BJ'),
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'BW');

-- 效果：SQL 中自动生成
AND region_name IN ('BJ', 'BW', 'SH')
```

---

## 4. 用户与角色管理

### 4.1 快速新建用户

```bash
# Git Bash 执行
./quick-auth.sh \
  --username alice \
  --password alice123 \
  --first-name Alice \
  --last-name Wang \
  --email alice@example.org \
  --role IT_User
```

脚本自动完成：
1. LDAP 创建用户
2. Superset 创建角色（从 Gamma 克隆权限）
3. 绑定用户到角色
4. 重启 Superset

### 4.2 角色说明

| 角色 | 权限范围 | 适用人群 |
|------|---------|---------|
| **Admin** | 全部权限，包括用户管理、数据库管理 | 系统管理员 |
| **Gamma** | 只能查看已有的看板和图表 | 业务人员 |
| **自定义角色** | 复制 Gamma + SQL Lab + 看板管理 | 部门数据分析师 |

### 4.3 批量管理 RLS

推荐用组管理，避免逐用户配置：

```
80% 的用户 → 通过 user_group_map 配置组权限 → 一条规则影响整个组
20% 的用户 → 通过 user_rls_map 配置个人例外 → 特殊处理
```

---

## 5. 常见问题

### Q1: 用户登录后看到所有数据，RLS 没生效

**原因：** dataset SQL 中没有加 `{{ rls_filter('xxx') }}` 模板函数。

**解决：** 编辑 dataset，在 WHERE 后面加上模板函数，保存后重新查询。

### Q2: 修改 RLS 权限后 Dashboard 还是旧数据

**原因：** Redis 缓存未清除，Dashboard 读取的是缓存数据。

**解决：**
```bash
bash clear-rls-cache.sh
```

### Q3: 新增用户后无法登录

**原因：** 用户不存在于 LDAP 中，或 Superset 角色未同步。

**解决：** 用 `quick-auth.sh` 重新创建用户，或确认 LDAP 组映射正确。

### Q4: 筛选框只有部分值

当筛选框的值显示不全时，可能是 `rls_filter` 限制了用户能看到的维度范围，这是正确的行为——用户只能看到自己有权限的数据。

### Q5: 数据缓存时间

| 类型 | 超时时间 | 说明 |
|------|---------|------|
| 元数据缓存 | 5分钟 | 数据库结构、表信息 |
| 查询缓存 | 5分钟 | 图表/Dashboard 数据 |

修改 RLS 权限后，最长等待 5 分钟 Dashboard 自动更新。如需立即生效，执行清除缓存脚本。
