# ============================================================
# Superset 配置文件 - 集成 LDAP 认证
# ============================================================
import os
from typing import Dict, List
from flask_appbuilder.security.manager import AUTH_LDAP
from superset.security.manager import SupersetSecurityManager

# ---------- 自定义 SecurityManager（适配 LDAP DN + 角色去重） ----------
class CustomSecurityManager(SupersetSecurityManager):
    """重写 get_roles_from_keys，支持从 LDAP DN 中提取 CN 进行匹配。"""

    def get_roles_from_keys(self, role_keys):
        result = super().get_roles_from_keys(role_keys)
        if not result:
            for key in role_keys:
                for part in key.split(","):
                    part = part.strip()
                    if part.lower().startswith("cn="):
                        cn = part[3:]
                        if cn in self.auth_roles_mapping:
                            for fab_role_name in self.auth_roles_mapping[cn]:
                                fab_role = self.find_role(fab_role_name)
                                if fab_role:
                                    result.add(fab_role)
                        break
        return result

    def _ldap_calculate_user_roles(
        self, user_attributes: Dict[str, bytes]
    ) -> List[str]:
        user_role_objects = set()

        # 先从 AUTH_ROLES_MAPPING 计算角色
        if len(self.auth_roles_mapping) > 0:
            user_role_keys = self.ldap_extract_list(
                user_attributes, self.auth_ldap_group_field
            )
            user_role_objects.update(self.get_roles_from_keys(user_role_keys))

        # 如果通过映射拿到了角色，不再附加 Public
        # 只有 LDAP 组未映射的用户才给 Public
        if not user_role_objects and self.auth_user_registration:
            registration_role_name = self.auth_user_registration_role
            fab_role = self.find_role(registration_role_name)
            if fab_role:
                user_role_objects.add(fab_role)

        return list(user_role_objects)

FAB_SECURITY_MANAGER_CLASS = "superset_config.CustomSecurityManager"

# ---------- 数据库 ----------
SQLALCHEMY_DATABASE_URI = os.environ.get(
    "SQLALCHEMY_DATABASE_URI",
    "postgresql+psycopg2://superset:superset@postgres:5432/superset",
)

# ---------- 密钥 ----------
SECRET_KEY = os.environ.get("SUPERSET_SECRET_KEY", "CHANGE_ME")

# ---------- 认证: LDAP ----------
AUTH_TYPE = AUTH_LDAP

# LDAP 服务器地址 (docker-compose 内部网络，无需加密)
AUTH_LDAP_SERVER = "ldap://ldap:389"
AUTH_LDAP_USE_TLS = False

# 搜索基础 DN
AUTH_LDAP_SEARCH = "dc=example,dc=org"
# 用于登录的用户名字段
AUTH_LDAP_UID_FIELD = "uid"

# 绑定管理员 DN（用于搜索用户）
AUTH_LDAP_BIND_USER = "cn=admin,dc=example,dc=org"
AUTH_LDAP_BIND_PASSWORD = os.environ.get("LDAP_ADMIN_PASSWORD", "admin")

# 字段映射（LDAP 属性 -> Superset 用户字段）
AUTH_LDAP_FIRSTNAME_FIELD = "givenName"
AUTH_LDAP_LASTNAME_FIELD = "sn"
AUTH_LDAP_EMAIL_FIELD = "mail"

# ---------- 角色映射：LDAP 组 -> Superset 角色 ----------
# LDAP 组名（cn） -> Superset 内置角色
AUTH_ROLES_MAPPING = {
    "superset_admins": ["Admin"],
    "superset_users": ["Gamma"],
    "IT": ["IT_User"],
}

# 登录时自动同步 LDAP 组到用户角色
AUTH_ROLES_SYNC_AT_LOGIN = True

# 首次登录时自动创建用户
AUTH_USER_REGISTRATION = True

# 新用户默认角色（如果不匹配任何组）
AUTH_USER_REGISTRATION_ROLE = "Public"

# ---------- 缓存 ----------
CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 300,
    "CACHE_KEY_PREFIX": "superset_meta_",
    "CACHE_REDIS_URL": os.environ.get("CELERY_RESULT_BACKEND", "redis://redis:6379/2"),
}

DATA_CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 900,
    "CACHE_KEY_PREFIX": "superset_data_",
    "CACHE_REDIS_URL": os.environ.get("CELERY_RESULT_BACKEND", "redis://redis:6379/2"),
}

# ---------- Celery (异步查询) ----------
class CeleryConfig:
    broker_url = os.environ.get("CELERY_BROKER_URL", "redis://redis:6379/1")
    result_backend = os.environ.get("CELERY_RESULT_BACKEND", "redis://redis:6379/2")
    imports = ("superset.sql_lab",)
    result_expires = 3600

CELERY_CONFIG = CeleryConfig
CELERY_QUEUES = [
    ("celery_backend", {"exchange": "celery_backend", "routing_key": "celery_backend"}),
]

# ---------- 其他 ----------
# Recaptcha (设置为空禁用)
RECAPTCHA_PUBLIC_KEY = ""
RECAPTCHA_PRIVATE_KEY = ""

# 允许跨域（如果需要）
ENABLE_CORS = True
CORS_OPTIONS = {"supports_credentials": True}

# 允许文件上传到数据库
ALLOWED_EXTENSIONS = {"csv", "tsv", "json", "parquet"}

# Web 服务器
SERVER_WORKER_AMOUNT = 4

# ---------- RLS 行级权限 ----------
# rls_filter() Jinja 模板函数，从 ClickHouse 映射表获取行级过滤条件
RLS_CLICKHOUSE_HOST = "host.docker.internal"
RLS_CLICKHOUSE_PORT = 8123
RLS_CLICKHOUSE_USER = "default"
RLS_CLICKHOUSE_PASSWORD = "ck_test"
RLS_CLICKHOUSE_DATABASE = "default"
RLS_MAPPING_TABLE = "user_rls_map"


def rls_filter(dataset_name: str) -> str:
    """根据当前登录用户 + 数据集，生成行级过滤 SQL 片段。

    SQL 中使用:
        SELECT * FROM sales WHERE 1=1 {{ rls_filter('sales_data') }}

    返回: AND region IN ('SH') AND department IN ('Finance')
          ClickHouse 不可达或无规则时返回空字符串
    """
    import clickhouse_connect
    from collections import defaultdict
    from flask import current_user

    username = current_user.username if current_user and not current_user.is_anonymous else None
    if not username:
        return ""

    try:
        client = clickhouse_connect.get_client(
            host=RLS_CLICKHOUSE_HOST, port=RLS_CLICKHOUSE_PORT,
            user=RLS_CLICKHOUSE_USER, password=RLS_CLICKHOUSE_PASSWORD,
        )
        rows = client.query(
            f"SELECT dimension, value FROM {RLS_CLICKHOUSE_DATABASE}.{RLS_MAPPING_TABLE} "
            f"WHERE username = {{username:String}} AND dataset = {{dataset:String}}",
            parameters={"username": username, "dataset": dataset_name},
        ).result_rows

        if not rows:
            return ""

        groups: dict[str, set[str]] = defaultdict(set)
        for dim, val in rows:
            groups[dim].add(val)

        clauses = []
        for dim, vals in groups.items():
            quoted = ", ".join(f"'{v}'" for v in sorted(vals))
            clauses.append(f"{dim} IN ({quoted})")

        return " AND " + " AND ".join(clauses)
    except Exception:
        return ""


JINJA_TEMPLATE_FUNCTIONS = {
    "rls_filter": rls_filter,
}
