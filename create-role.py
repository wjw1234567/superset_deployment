#!/usr/bin/env python3
"""
create-role.py — 在 Superset 中以 Gamma 为基础创建自定义角色

用法:
  # 查看可用参数
  docker compose exec -T superset python3 /tmp/create-role.py --help

  # 基本用法
  docker compose exec -T superset sh -c '
    cat > /tmp/create-role.py' < create-role.py
    PYTHONPATH=/app/pythonpath SUPERSET_CONFIG_PATH=/app/pythonpath/superset_config.py \
      python3 /tmp/create-role.py --name IT_Admin --desc "IT 管理员"
'
"""
import argparse
import sys

from flask_appbuilder.security.sqla.models import PermissionView, Role, User
from superset import db
from superset.app import create_app

# ============================================================
# SQL Lab 权限清单（Gamma 没有的）
# ============================================================
SQL_LAB_PERMS = [
    ("menu_access", "SQL Lab"),
    ("menu_access", "SQL Editor"),
    ("can_read", "SQLLab"),
    ("can_get_results", "SQLLab"),
    ("can_export_csv", "SQLLab"),
    ("can_execute_sql_query", "SQLLab"),
    ("can_read", "SqlLabPermalinkRestApi"),
    ("can_write", "SqlLabPermalinkRestApi"),
]

# ============================================================
# 看板/图表管理权限（Gamma 没有的）
# ============================================================
DASHBOARD_MGMT_PERMS = [
    ("can_set_embedded", "Dashboard"),
    ("can_warm_up_cache", "Chart"),
]

# ============================================================
# 数据库/数据集管理权限（Gamma 没有的）
# ============================================================
DATABASE_MGMT_PERMS = [
    # 数据库管理权限较敏感，默认不添加
    # 如需开放，可在此追加，或运行时取消 --no-database
]

# ============================================================
# Gamma 中需要排除的权限关键词
# ============================================================
GAMMA_EXCLUDE_KEYWORDS = [
    "all_datasource_access",
    "all_database_access",
]


def find_pvm(perm_name: str, vm_name: str) -> PermissionView | None:
    return db.session.query(PermissionView).join(PermissionView.permission).join(
        PermissionView.view_menu
    ).filter(
        PermissionView.permission.has(name=perm_name),
        PermissionView.view_menu.has(name=vm_name),
    ).first()


def find_pvms(perm_list: list[tuple[str, str]]) -> list[PermissionView]:
    result = []
    for perm, vm in perm_list:
        p = find_pvm(perm, vm)
        if p:
            result.append(p)
        else:
            print(f"  ⚠ 未找到权限: {perm} on {vm}")
    print(f"  ✓ 找到 {len(result)}/{len(perm_list)} 项权限")
    return result


def main():
    parser = argparse.ArgumentParser(description="创建自定义 Superset 角色")
    parser.add_argument("--name", required=True, help="角色名称，如 IT_Admin")
    parser.add_argument("--desc", default="", help="角色描述")
    parser.add_argument("--base", default="Gamma", help="基础角色（默认 Gamma）")
    parser.add_argument("--no-sqllab", action="store_true", help="不添加 SQL Lab 权限")
    parser.add_argument("--no-dashboard", action="store_true", help="不添加看板/图表管理权限")
    parser.add_argument("--no-database", action="store_true", help="不添加数据库/数据集管理权限")
    parser.add_argument("--dry-run", action="store_true", help="仅预览，不实际创建")
    args = parser.parse_args()

    app = create_app()
    with app.app_context():
        # 1. 检查角色是否存在
        existing = db.session.query(Role).filter(Role.name == args.name).first()
        if existing:
            print(f"角色 '{args.name}' 已存在（ID={existing.id}），将更新权限")
            target = existing
        elif args.dry_run:
            print(f"[DRY RUN] 将创建角色: {args.name}")
            target = None
        else:
            target = Role(name=args.name)
            db.session.add(target)
            db.session.flush()
            print(f"创建角色: {args.name}（ID={target.id}）")

        # 2. 收集权限
        all_pvms: dict[int, PermissionView] = {}

        # 2a. 从基础角色复制
        base_role = db.session.query(Role).filter(Role.name == args.base).first()
        if not base_role:
            print(f"错误: 基础角色 '{args.base}' 不存在")
            sys.exit(1)

        excluded = 0
        for p in base_role.permissions:
            key = f"{p.permission.name} on {p.view_menu.name}"
            if any(kw in key for kw in GAMMA_EXCLUDE_KEYWORDS):
                excluded += 1
                continue
            all_pvms[p.id] = p
        print(f"✓ 从 '{args.base}' 复制权限: {len(all_pvms)} 项（排除 {excluded} 项）")

        # 2b. 添加 SQL Lab 权限
        if not args.no_sqllab:
            for p in find_pvms(SQL_LAB_PERMS):
                all_pvms[p.id] = p
            print(f"✓ 添加 SQL Lab 权限: +{len(SQL_LAB_PERMS):>2} 项")

        # 2c. 添加看板管理权限
        if not args.no_dashboard:
            for p in find_pvms(DASHBOARD_MGMT_PERMS):
                all_pvms[p.id] = p
            print(f"✓ 添加看板/图表管理权限: +{len(DASHBOARD_MGMT_PERMS):>2} 项")

        # 2d. 添加数据库管理权限
        if not args.no_database:
            for p in find_pvms(DATABASE_MGMT_PERMS):
                all_pvms[p.id] = p
            print(f"✓ 添加数据库/数据集管理权限: +{len(DATABASE_MGMT_PERMS):>2} 项")

        # 3. 额外自定义权限（可在下方追加）
        CUSTOM_PERMS = [
            # 例: ("can_approve", "Dashboard"),
        ]
        if CUSTOM_PERMS:
            for p in find_pvms(CUSTOM_PERMS):
                all_pvms[p.id] = p

        # 4. 写入角色
        if args.dry_run:
            print(f"\n[DRY RUN] 角色 '{args.name}' 将获得 {len(all_pvms)} 项权限")
        else:
            target.permissions = list(all_pvms.values())
            if args.desc:
                target.description = args.desc
            db.session.commit()
            print(f"\n✓ 角色 '{args.name}' 已保存（共 {len(target.permissions)} 项权限）")

        # 5. 打印概要
        if not args.dry_run:
            print(f"\n使用此角色的 LDAP 用户:")
            print(f"  AUTH_ROLES_MAPPING = {{")
            print(f'      "{args.name}": ["{args.name}"],')
            print(f"  }}")
            print(f"\n然后: docker compose restart superset")
            print(f"\n使用 quick-auth.sh 绑定用户:")
            print(f'  ./quick-auth.sh --username xxx --role {args.name} --ldap-group {args.name}')


if __name__ == "__main__":
    main()
