# RLS 行级权限 — ClickHouse 映射表方案设计

## 背景

多用户共享 Superset 看板，但每个用户只能看到自己有权限的数据行。通过动态 SQL 模板实现，无需依赖 Superset 内置 RLS。

## 架构

```
ClickHouse: user_rls_map 表（管理员维护）
         │
         ▼
Superset: Jinja 模板函数 rls_filter()
    ┌────────────────┐
    │ SQL Lab 查询   │   SELECT * FROM sales WHERE 1=1 {{ rls_filter('sales') }}
    │                │
    │ 渲染后         │   SELECT * FROM sales WHERE 1=1 AND region IN ('SH')
    └────────────────┘
         ▲
         │
   {{ current_username() }}  ← 来自服务端 session
```

## 映射表结构

```sql
CREATE TABLE default.user_rls_map (
    username    String,
    dataset     String,      -- 表名 / 数据集标识
    dimension   String,      -- 过滤维度：region / department / cost_center
    value       String       -- 允许的值：SH / BJ / Finance
) ENGINE = MergeTree()
ORDER BY (username, dataset, dimension);
```

## 模板函数行为

`rls_filter(dataset_name)` 执行逻辑：

1. 获取 `{{ current_username() }}`
2. 查询 ClickHouse: `SELECT dimension, value FROM user_rls_map WHERE username=? AND dataset=?`
3. 按 dimension 分组聚合 values
4. 返回 `AND dimension IN ('val1','val2') AND dimension2 IN ('val3')`
5. 无匹配规则时返回空字符串，不影响查询

## 使用方式

```sql
SELECT * FROM sales_data WHERE 1=1 {{ rls_filter('sales_data') }}
```

自动展开为：

```sql
SELECT * FROM sales_data WHERE 1=1 AND region IN ('SH') AND department IN ('Finance')
```

## 注册方法

在 `superset_config.py` 中注册 Jinja 模板函数 `rls_filter`。

## 安全

- `current_username()` 来自服务端 session，用户不可篡改
- 映射表只有管理员可写入
- 无用户输入拼接到 SQL，不存在注入风险
- 查询结果返回值由数据库参数绑定保障
