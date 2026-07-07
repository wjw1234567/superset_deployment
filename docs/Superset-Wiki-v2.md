# Apache Superset 数据平台 — 完整操作手册

> **版本:** Superset 6.0.0  
> **数据源:** ClickHouse  
> **认证:** LDAP + 自定义 SecurityManager  
> **行级权限:** 组级 + 个人级 RLS  
> **部署方式:** Docker Compose / Kubernetes  

---

## 目录

- [第一章 平台概述](#第一章-平台概述)
- [第二章 快速入门：从数据到看板](#第二章-快速入门从数据到看板)
- [第三章 行级权限控制 RLS](#第三章-行级权限控制-rls)
- [第四章 用户与角色管理](#第四章-用户与角色管理)
- [第五章 系统管理](#第五章-系统管理)
- [第六章 常见问题与故障排查](#第六章-常见问题与故障排查)

---

## 第一章 平台概述

### 1.1 系统架构

```
                        ┌─────────────────────────────────────┐
                        │         用户浏览器                    │
                        │  https://superset.company.com        │
                        └─────────────┬───────────────────────┘
                                      │
                                      ▼
                        ┌─────────────────────────────────────┐
                        │         Nginx Ingress                │
                        │     (SSL / 域名 / 负载均衡)          │
                        └─────────────┬───────────────────────┘
                                      │
                                      ▼
               ┌─────────────────────────────────────────────────┐
               │              Superset Web (Gunicorn)            │
               │  ┌──────────┐ ┌───────────┐ ┌───────────────┐  │
               │  │  Charts  │ │ Dashboards│ │   SQL Lab     │  │
               │  └────┬─────┘ └─────┬─────┘ └───────┬───────┘  │
               │       │             │               │           │
               │  ┌────▼─────────────▼───────────────▼───────┐   │
               │  │        Jinja 模板引擎                      │   │
               │  │  {{ rls_filter('表名') }}                  │   │
               │  │  {{ cache_key_wrapper(...) }}              │   │
               │  └────────────────┬──────────────────────────┘   │
               └───────────────────┼──────────────────────────────┘
                                   │
         ┌─────────────────────────┼─────────────────────────────┐
         │                         │                             │
         ▼                         ▼                             ▼
 ┌───────────────┐       ┌───────────────┐       ┌─────────────────┐
 │  PostgreSQL   │       │    Redis      │       │   ClickHouse    │
 │  16 (元数据)  │       │  7 (缓存)     │         │  (业务数据)       │
 │  superset-postgres │  │  superset-redis│      │                 │
 │  :5432        │       │  :6379        │       │  :8123          │
 └───────────────┘       └───────────────┘       └────────┬────────┘
                                                          │
                                              ┌───────────┴───────────┐
                                              │    RLS 映射表         │
                                              │  user_group_map_xx    │
                                              │  group_rls_map_xx     │
                                              │  user_rls_map_xx      │
                                              └───────────────────────┘
```

> [此处插入完整架构图]

### 1.2 组件说明

| 组件 | 用途 | 访问方式 |
|------|------|---------|
| **Superset Web** | BI 可视化平台 | 端口 8088，通过浏览器访问 |
| **Superset Worker** | 异步查询处理（SQL Lab + 报表） | 无外部端口 |
| **PostgreSQL** | Superset 元数据库（用户、角色、图表定义） | 端口 5432 |
| **Redis** | 缓存 + Celery 消息队列 | 端口 6379 |
| **ClickHouse** | 业务数据仓库 + RLS 映射表 | 端口 8123 (HTTP) / 9000 (Native) |
| **OpenLDAP** | 用户认证源 | 端口 389 |
| **phpLDAPadmin** | LDAP Web 管理界面 | 端口 8080 |

### 1.3 核心概念

| 概念 | 说明 |
|------|------|
| **Database** | 数据库连接（ClickHouse / MySQL / PostgreSQL 等） |
| **DataSet** | 数据集，基于 Database 的 SQL 查询定义 |
| **Chart** | 图表，基于 DataSet 创建的可视化 |
| **Dashboard** | 看板，多个 Chart 的组合 |
| **SQL Lab** | 在线 SQL 编辑器和查询工具 |
| **Virtual Dataset** | 虚拟数据集，基于 SQL 的视图 |
| **Physical Dataset** | 物理数据集，基于表的直接映射 |
| **Jinja Template** | Superset 内置模板引擎，支持动态 SQL |
| **RLS** | Row-Level Security，行级权限控制 |
| **Native Filter** | 原生筛选器，Dashboard 级别的全局筛选 |
| **Cache** | 查询结果缓存，存储在 Redis 中 |

### 1.4 用户认证流程

```
用户输入账号密码
       │
       ▼
Superset 发送认证请求到 LDAP
       │
       ▼
LDAP 验证用户名密码
       │
       ▼
认证成功 → LDAP 返回用户属性（含 memberOf 组信息）
       │
       ▼
Flask-AppBuilder 根据 AUTH_ROLES_MAPPING 分配 Superset 角色
       │
       ├── LDAP 组 superset_admins → Admin 角色
       ├── LDAP 组 superset_users → Gamma 角色
       └── LDAP 组 IT → IT_User 角色
       │
       ▼
用户登录成功，拥有对应角色的权限
```

### 1.5 访问地址

| 服务 | 地址 | 备注 |
|------|------|------|
| Superset | http://localhost:8088 | 主平台 |
| LDAP 管理 | http://localhost:8080 | 后台管理用户 |
| ClickHouse | http://localhost:8123/play | 数据库管理 |

### 1.6 预设账号

| 用户名              | 密码         | LDAP 组          | Superset 角色            | 说明       |
|------------------|------------|-----------------|------------------------|----------|
| `admin`          | `admin`    | superset_admins | Admin                  | 系统管理员    |
| `Alex`           | `Aelx`     | IT              | Alpha,sql_lab,IT_Admin | IT Admin |
| `ming`           | `ming`     | IT              | Gamma,IT_User          | IT User  |

---

## 第二章 快速入门：从数据到看板

### 2.1 前提条件

#### 2.1.1 数据已就绪

ClickHouse 中已有业务数据表：

```sql
-- 访客明细表（示例）
CREATE TABLE dws_visitation_daily (
    date                         Date,
    region_type Nullable(String),
    region_id                    String,
    region_name Nullable(String),
    gender                       Int8,
    Age_range                    String,
    profile_type                 Int64,
    member_tier                  String,
    visitor_num                  UInt64,
) ENGINE = MergeTree()
ORDER BY (date, region_name);
```

#### 2.1.2 可用数据集列表

| 表名 | 说明 | 更新频率 | 数据量级 |
|------|------|---------|---------|
| dws_visitation_daily | 访客日明细 | T+1 | 百万级 |
| dim_store | 门店信息 | 实时 | 万级 |
| dim_region | 区域信息 | 实时 | 千级 |

---

### 2.2 添加数据库连接

#### 2.2.1 操作步骤

**路径:** 顶部菜单 → **Data** → **Databases** → 右上角 **＋ Database**



**填写信息：**

| 字段 | 说明 | 示例值 |
|------|------|--------|
| **Database Name** | 自定义名称 | `ClickHouse 生产库` |
| **SQL Alchemy URI** | 连接字符串 | `clickhouse://default:密码@host:8123/default` |

**点击 "Test Connection" 验证连接。**

> [此处插入测试连接成功截图]

**常见问题：**

| 错误 | 原因 | 解决 |
|------|------|------|
| `Can't connect` | 网络不通 | 确认 ClickHouse 地址和端口是否正确 |
| `Authentication failed` | 密码错误 | 确认用户名密码 |
| `Code: 60` | 表不存在 | 确认数据库名和表名 |

---

### 2.3 创建数据集（DataSet）

#### 2.3.1 方式一：SQL 数据集（推荐）


**路径:** 顶部菜单 → **Data** → **Datasets** → 右上角 **＋ DataSet**

**步骤：**

1. 选择数据库：`ClickHouse 生产库`
2. 输入数据集名称：`dws_visitation_daily`
3. 在 SQL 编辑框中输入：

```sql
SELECT *
FROM dws_visitation_daily
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

> **说明：** `{{ rls_filter('表标识') }}` 是行级权限控制模板函数。
> - 有权限控制时，自动生成 `AND region IN ('SH','BJ')` 等过滤条件
> - 没配置 RLS 时，返回空字符串，不影响查询
> - **不写此函数则没有行级权限控制**

4. 点击 **Create Dataset** 保存


#### 2.3.2 方式二：表数据集（快速）

**路径:** Data → Datasets → ＋ DataSet → 选择表

适用于不需要 RLS 过滤的简单场景，如维度表。

#### 2.3.3 编辑数据集 SQL

> [此处插入编辑数据集截图]

**路径:** Data → Datasets → 点击数据集名称 → **Edit**

可修改字段定义、SQL 查询、缓存策略等。

---

### 2.4 创建图表（Chart）

#### 2.4.1 操作步骤

> [此处插入创建图表截图]

**路径:** 顶部菜单 → **Charts** → 右上角 **＋ Chart**

**步骤：**

| 步骤 | 操作 | 截图 |
|------|------|------|
| **1** | 选择数据集 | [截图] |
| **2** | 选择图表类型 | [截图] |
| **3** | 配置维度和指标 | [截图] |
| **4** | 预览并保存 | [截图] |

#### 2.4.2 图表类型说明

| 图表类型 | 适用场景 | 维度要求 | 指标要求 |
|---------|---------|---------|---------|
| **表格** | 明细数据查看 | 1-N 列 | 0-N |
| **柱状图** | 分类对比 | 1 维 | 1-N |
| **折线图** | 趋势分析 | 1 时间维 | 1-N |
| **饼图** | 占比分析 | 1 维 | 1 |
| **透视表** | 交叉分析 | 2 维 | 1-N |
| **箱线图** | 分布分析 | 1 维 | 1 |
| **热力图** | 密度分析 | 2 维 | 1 |

#### 2.4.3 配置示例

**场景：按区域统计访客数**

| 配置项 | 值 |
|--------|-----|
| Time Range | Last Month |
| Metrics | `COUNT(visit_date)`, `SUM(visit_count)` |
| Series | `region_name` |
| Filters | `visit_count > 0` |

> [此处插入图表配置截图]

**点击 Run 预览 → Save 保存**

---

### 2.5 创建看板（Dashboard）

#### 2.5.1 操作步骤

> [此处插入创建看板截图]

**路径:** 顶部菜单 → **Dashboards** → 右上角 **＋ Dashboard**

**步骤：**

| 步骤 | 操作 | 截图 |
|------|------|------|
| **1** | 输入名称 → 创建 | [截图] |
| **2** | Edit Dashboard | [截图] |
| **3** | ＋ Charts → 选择图表 | [截图] |
| **4** | 拖拽布局 → Save | [截图] |

#### 2.5.2 看板布局示例

```
┌──────────────────────────────────────────────────────┐
│  [全局筛选器: 时间范围] [区域筛选] [部门筛选]         │
├─────────────────┬──────────────────┬─────────────────┤
│  Total Visitors  │  Total Revenue   │  Active Stores  │
│     123,456      │   ¥9,876,543     │        89       │
├─────────────────┴──────────────────┴─────────────────┤
│  访客趋势（折线图）                                    │
│  ┌────────────────────────────────────────────────┐  │
│  │  ▁▃▅▇▆▄▂▁▃▅▇▆▄▂                              │  │
│  └────────────────────────────────────────────────┘  │
├─────────────────────┬───────────────────────────────┤
│  区域分布（柱状图）    │  门店排行（表格）              │
│  ┌──────────┐       │  ┌─────┬──────┬──────┐      │
│  │ ██ ████  │       │  │ S01 │ 1234 │ 3.2% │      │
│  │ ██ ██ ██ │       │  │ S02 │ 1089 │ 2.8% │      │
│  └──────────┘       │  └─────┴──────┴──────┘      │
└─────────────────────┴───────────────────────────────┘
```

> [此处插入看板布局截图]

#### 2.5.3 看板管理（常用）

| 操作 | 路径 |
|------|------|
| **设置自动刷新** | Edit → Auto Refresh → 设置间隔 |
| **添加筛选器** | Edit → Native Filters → ＋ Filter |
| **分享给用户** | 看板 → ⋯ → Share → 添加用户 |
| **导出看板** | ⋯ → Export Dashboard |
| **嵌入外部系统** | ⋯ → Share → Embedded |

---

### 2.6 筛选器的使用

#### 2.6.1 Native Filter（原生筛选器）


**添加路径:** Edit Dashboard → Native Filters → ＋ Filter

**配置示例：**

| 配置项 | 说明 | 示例值 |
|--------|------|--------|
| **Column** | 筛选字段 | `region_name` |
| **Filter Type** | 筛选器类型 | Value |
| **Default Value** | 默认值 | 全选 |

**注意：** Native Filter 的取值列表受 RLS 控制——用户只能看到自己有权限的值。修改 RLS 后需要清除缓存才能刷新筛选器选项。

#### 2.6.2 Dashboard 级别的筛选器联动

一个筛选器可以影响多个 Chart：

```
Dashboard
├── Native Filter: 区域（region_name）
│   └── 影响以下 Chart:
│       ├── 访客趋势（折线图）
│       ├── 区域分布（柱状图）
│       └── 门店排行（表格）
├── Native Filter: 时间范围
│   └── 影响全部 Chart
└── Native Filter: 部门
    └── 影响部分 Chart
```

---

## 第三章 行级权限控制 RLS

### 3.1 为什么需要 RLS

**业务场景：** 不同部门/角色的人员查看 Dashboard 时，只能看到自己权限范围内的数据。

**示例：**
- IT 部门经理 Alex → 看到 IT 相关数据 (`region_name = 'BW'`)
- HR 部门经理 Bob → 看到 HR 相关数据 (`region_name = 'CASINO'`)
- 系统管理员 Admin → 看到全部数据（不限制）

**传统方案的问题：**
- 为每个部门建一套独立 Dashboard → N 套看板，维护量大
- Superset 内置 RLS → 按用户配规则，批量管理困难
- 无权限控制 → 数据不安全

**我们的方案：**
一套 Dashboard + Jinja 模板函数 = 不同用户看到不同数据

---

### 3.2 实现原理

```
用户查询数据时：
                 ┌──────────────────────────┐
                 │  Dataset SQL              │
                 │  SELECT * FROM table      │
                 │  WHERE 1=1 {{ rls_filter }}│
                 └────────┬─────────────────┘
                          │ Jinja 模板渲染
                          ▼
                 ┌──────────────────────────┐
                 │  rls_filter() 函数调用     │
                 │  1. 获取当前登录用户名     │
                 │  2. 查询 RLS 映射表        │
                 └────────┬─────────────────┘
                          │
        ┌─────────────────┼─────────────────┐
        │                 │                 │
        ▼                 ▼                 ▼
 ┌────────────┐   ┌────────────┐   ┌────────────┐
 │ 个人规则表   │   │  组关系表   │   │  组规则表   │
 │user_rls_map│   │user_group  │   │group_rls   │
 │            │   │_map        │   │_map        │
 └────────────┘   └────────────┘   └────────────┘
        │                 │                 │
        └─────────────────┼─────────────────┘
                          │ UNION ALL 合并
                          ▼
                 ┌──────────────────────────┐
                 │  最终 SQL:                 │
                 │  WHERE 1=1                │
                 │  AND region IN ('SH','BJ')│
                 └──────────────────────────┘
```

### ldap创建user命令并同步到superset的List user

./quick-auth.sh \
    --username Alex \
    --password Alex \
    --first-name Lao \
    --last-name Alex \
    --email Alex@example.org \
    --ldap-group IT_admin \
    --role IT_admin


### 3.3 权限数据模型

#### 3.3.1 三层权限结构

```
第一层: 系统预设角色（Superset 内置）
  └── Admin: 全部权限，不受 RLS 限制
  └── Gamma: 基础查看权限，受 RLS 限制

第二层: LDAP 组 → Superset 角色映射
  └── IT Admin → IT Admin
  └── IT User →  IT User

第三层: 自定义 RLS（每个部门独立管理）
  └── 组级规则: user_group_map + group_rls_map
  └── 个人规则: user_rls_map
```

#### 3.3.2 权限叠加规则

```
最终用户看到的数据行 = 个人规则 + 组规则（UNION 合并，不互斥）

示例:
  Alex 的个人规则: region_name IN ('CASINO')
  Alex 所在组规则 (IT_Team): region_name IN ('BW', 'GM MF P2L alias')
  
  最终 Alex 能看到: region IN ('CASINO', 'BW', 'GM MF P2L alias')
```

### 3.4 每部门三张表

每个部门在 ClickHouse 中拥有三张独立的 RLS 映射表：

```sql
-- ========== IT 部门 ==========

-- 1. 用户-组关系表
CREATE TABLE superset.user_group_map_it (
    username   String,
    group_name String
) ENGINE = MergeTree()
ORDER BY (username, group_name);

-- 2. 组级规则表
CREATE TABLE superset.group_rls_map_it (
    group_name String,
    dataset    String,
    dimension  String,
    value      String
) ENGINE = MergeTree()
ORDER BY (group_name, dataset, dimension);

-- 3. 个人例外规则表
CREATE TABLE superset.user_rls_map_it (
    username   String,
    dataset    String,
    dimension  String,
    value      String
) ENGINE = MergeTree()
ORDER BY (username, dataset, dimension);
```

### 3.5 配置步骤

#### 3.5.1 创建组

**场景：** 部门内有 10 个人需要看到相同的数据范围

**Step 1: 建组 + 加人**

```sql
insert into superset.user_group_map_it (username,group_name) values
('Alex','it_group'),
('ming','it_group'),
('bob','hr_group'),

;
```

**Step 2: 配置组权限**

```sql
-- it_group 组能看到 BW 和 GM MF P2L alias 区域的数据
insert into superset.group_rls_map_it (group_name,dataset,dimension,value)
values ('it_group','dws_visitation_daily','region_name','GM MF P2L alias')
,('it_group','dws_visitation_daily','region_name','BW');

-- hr_group 组只能看 BW 区域
INSERT INTO superset.group_rls_map_it VALUES
    ('hr_group', 'dws_visitation_daily', 'region_name', 'CASINO');
```

**效果：**

| 用户 | 能看到 |
|------|--------|
| Alex（it_group） | GM MF P2L alias + BW |
| ming（it_group） | GM MF P2L alias + BW  |
| bob（hr_group） | CASINO |



**三张截图对比，展示同一 Dashboard 在不同用户视角下的数据差异。**



#### 3.5.2 个人例外

**场景：** Alice 虽然属于 IT_Analyst，还额外需要一个仓库的权限

```sql
INSERT INTO superset.user_rls_map_it VALUES
    ('Alex', 'dws_visitation_daily', 'region_name', 'CASINO');
```

**效果：** Alice =GM MF P2L alias + BW + CASINO，其他人不受影响

> [此处插入个人例外权限效果截图：Alice 的 Dashboard 相比同组其他人多了 EXTRA 区域的数据]

#### 3.5.3 配置 RLS 表到 Superset

管理员在 `superset_config.py` 中配置：

```python
RLS_CONFIG = {
    "personal_tables": [
        "user_rls_map_it",
        "user_rls_map_hr",
    ],
    "group_tables": [
        ("user_group_map_it", "group_rls_map_it"),
        ("user_group_map_hr", "group_rls_map_hr"),
    ],
}
```

> [此处插入 RLS 配置截图：superset_config.py 中 RLS_CONFIG 配置位置]

### 3.6 常用 RLS 操作

#### 3.6.1 查看用户权限

```sql
-- 查看 Alice 属于哪些组
SELECT * FROM superset.user_group_map_it
WHERE username = 'Alex';

-- 查看 Alice 所在组能看到什么
SELECT b.*
FROM superset.user_group_map_it a
JOIN superset.group_rls_map_it b ON a.group_name = b.group_name
WHERE a.username = 'Alex';
```

> [此处插入查询结果截图]

#### 3.6.2 添加新用户到组

```sql
INSERT INTO superset.user_group_map_it VALUES
    ('new_user', 'it_group');
```

#### 3.6.3 从组中移除用户

```sql
DELETE FROM superset.user_group_map_it
WHERE username = 'Alex' AND group_name = 'it_group';
```

#### 3.6.4 给组增加新的维度过滤

```sql
INSERT INTO superset.group_rls_map_it VALUES
    ('it_group', 'dws_visitation_daily', 'age_range', '65+');
```

效果：
```
原来: AND region_name IN ('BW', 'GM MF P2L alias')
现在: AND region_name IN ('BW', 'GM MF P2L alias') AND age_range IN ('65+')
```

#### 3.6.5 删除组规则

```sql
DELETE FROM superset.group_rls_map_it
WHERE group_name = 'it_group'
  AND dataset = 'dws_visitation_daily'
  AND dimension = 'region_name'
  AND value = 'BW';
```

### 3.7 清除缓存

#### 3.7.1 什么时候需要清除缓存

| 操作 | 是否需要清缓存 | 原因 |
|------|--------------|------|
| 新增用户到组 | 否 | 5 分钟内自动生效 |
| 新增组规则 | 否 | 5 分钟内自动生效 |
| **删除用户、删除规则** | **是** | 缓存中可能仍存有旧数据 |
| 紧急回收权限 | 是 | 立即生效，保障数据安全 |

#### 3.7.2 执行清除缓存

```bash
# Docker Compose 环境
bash clear-rls-cache.sh

# K8s 环境
bash k8s/clear-rls-cache.sh
```

> [此处插入执行截图]

清除完成后，所有 Dashboard 下次访问时将使用最新规则。

> [此处插入清除缓存前后对比截图：清除前 Dashboard 显示旧数据，清除后显示最新数据]

### 3.8 Dataset SQL 中必须添加模板函数

RLS 生效的前提是数据集 SQL 中包含 `{{ rls_filter('表标识') }}`：

#### ✅ 正确写法

```sql
SELECT * FROM dws_visitation_daily
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

渲染后（Alice 登录）：
```sql
SELECT * FROM dws_visitation_daily
WHERE 1=1 AND region_name IN ('BW', 'SH', 'EXTRA')
```

渲染后（Bob 登录）：
```sql
SELECT * FROM dws_visitation_daily
WHERE 1=1 AND region_name IN ('BW')
```

渲染后（Admin 登录）：
```sql
SELECT * FROM dws_visitation_daily
WHERE 1=1
```

> [此处插入 RLS 生效效果截图：SQL Lab 中 Alice 和 Bob 分别查询同一 dataset，展示不同的查询结果]
>
> [此处插入 RLS 生效效果截图：同一 Dashboard Alice 和 Bob 分别登录，看到不同数据范围的图表]

#### ❌ 错误写法

```sql
-- 没有加 RLS 模板函数，所有用户看到相同数据
-- 即使配置了 RLS 映射表也不会生效
SELECT * FROM dws_visitation_daily
```

#### 🔄 缓存键设置（加速刷新）

```sql
{% set _ = cache_key_wrapper(rls_cache_key('dws_visitation_daily')) %}
SELECT * FROM dws_visitation_daily
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

### 3.9 多表 JOIN 时的 RLS

#### 3.9.1 场景

```sql
SELECT * FROM dws_visitation_daily d
LEFT JOIN dim_store s ON d.store_code = s.store_code
LEFT JOIN dim_region r ON d.region_code = r.region_code
WHERE 1=1 {{ rls_filter('dws_visitation_daily') }}
```

#### 3.9.2 带别名的维度配置

| username | dataset | dimension | value |
|----------|---------|-----------|-------|
| alice | dws_visitation_daily | **d.region_name** | SH |
| alice | dws_visitation_daily | **s.store_type** | VIP |

规则：
- `dimension` 字段写什么，生成 SQL 时原样拼到 `IN (...)` 前面
- 单表时直接写列名：`region_name`
- 多表 JOIN 时写别名限定：`d.region_name`、`s.store_type`

### 3.10 维度多值支持

一条规则 = 一个维度 + 一个值，一个维度可配多个值：

```sql
INSERT INTO superset.group_rls_map_it VALUES
    ('IT_Analyst', 'dws_visitation_daily', 'region_name', 'BW'),
    ('IT_Analyst', 'dws_visitation_daily', 'region_name', 'SH'),
    ('IT_Analyst', 'dws_visitation_daily', 'region_name', 'BJ');

-- 自动生成: AND region_name IN ('BJ', 'BW', 'SH')
> [此处插入维度多值效果截图：Filter 筛选框中同一个维度显示多个可选值]


-- 同一 dimension 的值自动去重合并
```

### 3.11 各部门隔离机制

每个部门的 RLS 数据互不可见：

| 部门 | 表名 | 管理员 | 可操作 |
|------|------|--------|--------|
| IT | `user_*_it`, `group_*_it` | IT 部门管理员 | 自己的表 |
| HR | `user_*_hr`, `group_*_hr` | HR 部门管理员 | 自己的表 |
| Sales | `user_*_sales`, `group_*_sales` | Sales 管理员 | 自己的表 |

管理员在 ClickHouse 层面被限制了表权限：

```sql
GRANT SELECT, INSERT ON superset.user_group_map_it TO it_admin_user;
GRANT SELECT, INSERT ON superset.group_rls_map_it TO it_admin_user;
-- it_admin_user 看不到 HR 的表
```

---

## 第四章 用户与角色管理

### 4.1 快速授权脚本

#### 4.1.1 新建用户（同时创建 LDAP 用户 + Superset 角色）

```bash
./quick-auth.sh \
  --username alice \
  --password alice123 \
  --first-name Alice \
  --last-name Wang \
  --email alice@example.org \
  --role IT_User
```

脚本自动执行：

| 步骤 | 说明 |
|------|------|
| 1 | LDAP 创建用户（密码 SSHA 加密） |
| 2 | LDAP 创建组 `cn=IT_User`，用户加入该组 |
| 3 | Superset 创建角色 `IT_User`（从 Gamma 克隆权限） |
| 4 | 更新 `superset_config.py` AUTH_ROLES_MAPPING |
| 5 | 重启 Superset |


#### 4.1.2 参数说明

| 参数 | 必需 | 说明 |
|------|------|------|
| `--username` | 是 | 登录名（可含邮箱格式，如 `alice@company.com`） |
| `--password` | 是 | 密码 |
| `--first-name` | 是 | 名 |
| `--last-name` | 是 | 姓 |
| `--email` | 是 | 邮箱 |
| `--role` | 是 | Superset 角色名（如 `IT_User`） |
| `--ldap-group` | 否 | LDAP 组名，默认等于 role |
| `--dept-code` | 否 | 部门编码 |
| `--dept-name` | 否 | 部门名称 |

#### 4.1.3 示例场景

```bash
# 场景1: LDAP 组名与角色名不同
./quick-auth.sh \
  --username bob --password bob123 \
  --first-name Bob --last-name Li \
  --email bob@example.org \
  --ldap-group IT \
  --role "IT_Viewer"

# 场景2: 带部门信息
./quick-auth.sh \
  --username charlie --password char123 \
  --first-name Charlie --last-name Zhang \
  --email charlie@example.org \
  --dept-code MKT --dept-name Marketing \
  --role MKT_Viewer
```

### 4.2 角色对照表

| Superset 角色 | LDAP 组 | 权限范围 | 适用场景 |
|--------------|---------|---------|---------|
| **Admin** | superset_admins | 全部权限 | 系统管理员 |
| **Gamma** | superset_users | 查看已有看板/图表 | 业务只读用户 |
| **IT_Viewer** | IT | Gamma + SQL Lab | IT 查看员 |
| **IT_User** | IT_User | Gamma + SQL Lab + 看板管理 | IT 数据分析师 |
| **自定义角色** | 自定义组 | 自定义权限组合 | 按需 |

### 4.3 角色权限说明

**Superset 内置角色：**

| 角色 | 能力 |
|------|------|
| **Admin** | 管理用户/角色、数据库连接、数据集、所有看板/图表 |
| **Alpha** | 创建/编辑自己的看板和图表、使用 SQL Lab |
| **Gamma** | 查看被授权的看板和图表，无法创建 |
| **Public** | 未登录用户的基本权限（通常是空的） |
| **sql_lab** | 仅 SQL Lab 权限，无看板权限 |

**我们的自定义角色（从 Gamma 克隆 + 追加）：**

| 权限类别 | IT_Viewer | IT_User |
|---------|-----------|---------|
| Gamma 基础查看权限 | ✅ | ✅ |
| SQL Lab 查询 | | ✅ |
| 创建/编辑看板 | | ✅ |
| 创建/编辑图表 | | ✅ |
| 管理数据集 | | ✅ |
| 管理数据库 | | |

---

## 第五章 系统管理

### 5.1 每日维护

```bash
# 查看所有容器状态
docker compose ps

# 查看 Superset 日志
docker compose logs superset --tail=50

# 查看 Redis 内存使用
docker compose exec redis redis-cli INFO memory
```

### 5.2 数据备份

```bash
# PostgreSQL 备份
docker compose exec postgres pg_dump -U superset superset > superset_backup_$(date +%Y%m%d).sql

# LDAP 数据备份
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(objectClass=*)" > ldap_backup_$(date +%Y%m%d).ldif
```

### 5.3 RLS 映射表备份

```sql
-- ClickHouse 导出 RLS 表
SELECT * FROM superset.user_group_map_it
INTO OUTFILE 'user_group_map_it_backup.csv' FORMAT CSV;

SELECT * FROM superset.group_rls_map_it
INTO OUTFILE 'group_rls_map_it_backup.csv' FORMAT CSV;

SELECT * FROM superset.user_rls_map_it
INTO OUTFILE 'user_rls_map_it_backup.csv' FORMAT CSV;
```

### 5.4 重启服务

```bash
# 重启单个服务
docker compose restart superset
docker compose restart superset-worker

# 重启全部
docker compose restart
```

### 5.5 版本升级

```bash
# 1. 修改基础镜像版本
# 编辑 Dockerfile.superset, FROM apache/superset:6.1.0

# 2. 构建新镜像
docker compose build --no-cache superset

# 3. 启动
docker compose up -d
```

---

## 第六章 常见问题与故障排查

### 6.1 RLS 相关问题

#### Q1: 用户登录后看到全部数据，RLS 没生效

```sql
-- 排查步骤

-- 1. 确认 dataset SQL 中有模板函数
--    编辑 dataset，检查是否有 {{ rls_filter('xxx') }}

-- 2. 确认用户属于哪个组
SELECT * FROM superset.user_group_map_it WHERE username = 'alice';

-- 3. 确认用户的组有哪些权限
SELECT b.* FROM superset.user_group_map_it a
JOIN superset.group_rls_map_it b ON a.group_name = b.group_name
WHERE a.username = 'alice' AND b.dataset = 'dws_visitation_daily';

-- 4. 确认用户在 SQL Lab 中的查询结果
-- 登录后执行:
SELECT * FROM dws_visitation_daily WHERE 1=1 {{ rls_filter('dws_visitation_daily') }} LIMIT 10
```

#### Q2: 修改 RLS 权限后 Dashboard 还是旧数据

**原因：** Redis 缓存未清除

```bash
bash clear-rls-cache.sh
```

#### Q3: 筛选（Filter）框显示的数据不正确

**原因：** Native Filter 的取值结果被缓存

**解决：** 清除缓存后刷新页面

### 6.2 认证相关问题

#### Q4: 登录提示 "Invalid username or password"

```bash
# 测试 LDAP 是否正常
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(uid=alice)" dn
```

#### Q5: 用户登录后看到 "Forbidden"

```bash
# 检查用户 Superset 角色
docker compose exec superset sh -c '
PYTHONPATH=/app/pythonpath SUPERSET_CONFIG_PATH=/app/pythonpath/superset_config.py superset fab list-users'
```

用户角色为 `[Public]` 说明 LDAP 组映射未匹配，检查：
1. LDAP 用户是否在正确的组中
2. `AUTH_ROLES_MAPPING` 是否配置了该组
3. 修改配置后是否重启了 superset

### 6.3 系统运维问题

#### Q6: Superset 页面加载慢

```bash
# 检查 Redis 缓存是否正常
docker compose exec redis redis-cli ping
# 应返回 PONG

# 检查 gunicorn worker 数
# 编辑 superset_config.py 调整
SERVER_WORKER_AMOUNT = 8  # 增大 worker 数
```

