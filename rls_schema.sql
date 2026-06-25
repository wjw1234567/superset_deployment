-- ============================================================
-- ClickHouse RLS 表结构 - 组级 + 个人级行级权限
-- ============================================================
-- 每部门三张表：
--   user_rls_map_xxx : 个人例外规则
--   user_group_map_xxx : 用户-组关系
--   group_rls_map_xxx  : 组级规则
-- ============================================================

-- ==================== HR 部门 ====================

CREATE TABLE IF NOT EXISTS superset.user_rls_map_hr (
    username String,
    dataset  String,
    dimension String,
    value    String
) ENGINE = MergeTree()
ORDER BY (username, dataset, dimension);

CREATE TABLE IF NOT EXISTS superset.user_group_map_hr (
    username   String,
    group_name String
) ENGINE = MergeTree()
ORDER BY (username, group_name);

CREATE TABLE IF NOT EXISTS superset.group_rls_map_hr (
    group_name String,
    dataset    String,
    dimension  String,
    value      String
) ENGINE = MergeTree()
ORDER BY (group_name, dataset, dimension);


-- ==================== IT 部门 ====================

CREATE TABLE IF NOT EXISTS superset.user_rls_map_it (
    username String,
    dataset  String,
    dimension String,
    value    String
) ENGINE = MergeTree()
ORDER BY (username, dataset, dimension);

CREATE TABLE IF NOT EXISTS superset.user_group_map_it (
    username   String,
    group_name String
) ENGINE = MergeTree()
ORDER BY (username, group_name);

CREATE TABLE IF NOT EXISTS superset.group_rls_map_it (
    group_name String,
    dataset    String,
    dimension  String,
    value      String
) ENGINE = MergeTree()
ORDER BY (group_name, dataset, dimension);


-- ==================== 示例数据 ====================

-- HR 组：HR_Team 能看到 SH / BJ
INSERT INTO superset.user_group_map_hr VALUES ('alice', 'HR_Team'), ('bob', 'HR_Team');

INSERT INTO superset.group_rls_map_hr VALUES
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'SH'),
    ('HR_Team', 'dws_visitation_daily', 'region_name', 'BJ');

-- Alice 个人额外多看一个区域
INSERT INTO superset.user_rls_map_hr VALUES ('alice', 'dws_visitation_daily', 'region_name', 'EXTRA');
