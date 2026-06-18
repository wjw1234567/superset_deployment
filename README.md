# Apache Superset + LDAP 企业级部署与运维手册

> 版本：Superset 6.0.0 / PostgreSQL 16 / Redis 7 / OpenLDAP  
> 更新时间：2026-06-16

---

## 目录

- [1. 项目结构](#1-项目结构)
- [2. 架构说明](#2-架构说明)
- [3. 部署教程](#3-部署教程)
- [4. 访问服务](#4-访问服务)
- [5. 新增用户（快速授权脚本）](#5-新增用户快速授权脚本)
- [6. 手动管理 LDAP 用户](#6-手动管理-ldap-用户)
- [7. 新增 Superset 角色](#7-新增-superset-角色)
- [8. 迁移用户到不同组](#8-迁移用户到不同组)
- [9. 常用命令](#9-常用命令)
- [10. 问题排查](#10-问题排查)

---

## 1. 项目结构

```
D:\Pycharm_Project\Superset\
├── .env                     # 环境变量（密码、密钥等）
├── docker-compose.yml       # Docker Compose 编排文件
├── Dockerfile.superset      # Superset 自定义镜像
├── Dockerfile.ldap          # LDAP 自定义镜像
├── superset_config.py       # Superset 配置文件
├── quick-auth.sh            # 快速授权脚本（新建用户/授权）
├── quick-auth-helper.py     # 快速授权辅助脚本
├── ldap/
│   └── init.ldif            # LDAP 初始用户与组数据
└── docs/
    └── 本文件
```

## 2. 架构说明

```
┌────────────────────────────────────────────────────┐
│                   用户访问                          │
│         http://localhost:8088 (Superset)           │
│         http://localhost:8080 (LDAP管理)           │
└────────┬────────────────────────────┬─────────────┘
         │                            │
         ▼                            ▼
   ┌──────────┐               ┌──────────────┐
   │  Superset │◄──LDAP认证──►│   OpenLDAP   │
   │  6.0.0   │               │    (389)     │
   └────┬─────┘               └──────┬───────┘
        │                            │
   ┌────▼─────┐                ┌─────▼──────┐
   │PostgreSQL│                │  phpLDAP   │
   │  16:5432 │                │ admin:8080 │
   └────┬─────┘                └────────────┘
        │
   ┌────▼─────┐
   │  Redis 7 │
   │   :6379  │
   └──────────┘
```

### 认证流程

```
用户输入账号密码登录 Superset
        │
        ▼
Superset 通过 AUTH_LDAP 将账号密码发到 OpenLDAP
        │
        ▼
LDAP 验证密码 → 返回用户属性（含 memberOf 组信息）
        │
        ▼
Flask-AppBuilder 根据 AUTH_ROLES_MAPPING 分配 Superset 角色
        │
        ▼
登录成功，用户拥有对应角色的权限
```

### 角色映射机制

```python
# LDAP 组名 → Superset 角色名
AUTH_ROLES_MAPPING = {
    "superset_admins": ["Admin"],
    "superset_users": ["Gamma"],
}
```

LDAP 的 `memberOf` 属性返回完整 DN（如 `cn=superset_admins,ou=groups,dc=example,dc=org`），通过自定 SecurityManager 提取 `cn` 部分进行匹配。

---

## 3. 部署教程

### 3.1 前置条件

| 组件 | 版本 |
|------|------|
| Docker Desktop | 4.x+（使用 WSL2 后端） |
| Git Bash | 推荐（执行脚本用） |

### 3.2 检查端口冲突

```powershell
netstat -ano | findstr ":8088"
netstat -ano | findstr ":5432"
netstat -ano | findstr ":389"
```

如果端口被占用，编辑 `.env` 修改对应端口。

### 3.3 第一步：配置环境变量

编辑 `.env`，**必改项**：

```ini
# 生成随机密钥（用 openssl rand -base64 42 生成）
SUPERSET_SECRET_KEY=替换为随机字符串
```

### 3.4 第二步：一键部署

```bash
# 在项目目录执行（Git Bash 或 PowerShell 中 bash 命令）
bash
cd /d/Pycharm_Project/Superset
docker compose --env-file .env up -d
```

等待 2-3 分钟，看到所有服务 running 即可。

### 3.5 验证部署

```bash
docker compose ps
```

所有服务应为 `Up (healthy)` 或 `Up` 状态：

| 服务 | 状态 | 端口 |
|------|------|------|
| superset-postgres | healthy | 5432 |
| superset-redis | healthy | 6379 |
| superset-ldap | healthy | 389 |
| superset-ldap-admin | up | 8080 |
| superset-web | healthy | **8088** |
| superset-worker | up | - |

---

## 4. 访问服务

### Superset Web

| 地址 | http://localhost:8088 |
|------|---------------------|

预设 LDAP 账号：

| 用户名 | 密码 | Superset 角色 | 说明 |
|--------|------|--------------|------|
| `admin` | `admin` | **Admin** | 管理员，拥有全部权限 |
| `superset_admin` | `admin123` | Admin | 管理员 |
| `alice` | `alice123` | Gamma | 普通用户 |
| `bob` | `bob123` | Gamma | 普通用户 |

### LDAP 管理后台（phpLDAPadmin）

| 地址 | http://localhost:8080 |
|------|---------------------|
| Login DN | `cn=admin,dc=example,dc=org` |
| 密码 | `admin`（对应 `.env` 的 `LDAP_ADMIN_PASSWORD`）|

---

## 5. 新增用户（快速授权脚本）

### 5.1 基础用法

```bash
# Git Bash 中执行
cd /d/Pycharm_Project/Superset

./quick-auth.sh \
  --username alice \
  --password alice123 \
  --first-name Alice \
  --last-name Wang \
  --email alice@example.org \
  --role SH_Viewer
```

脚本自动完成：
1. LDAP 创建用户
2. LDAP 创建组 `cn=SH_Viewer`
3. 将用户加入该组
4. Superset 创建角色 `SH_Viewer`（从 Gamma 克隆权限）
5. 更新 `superset_config.py` 映射
6. 重启 Superset

### 5.2 LDAP 组名和角色名不同

```bash
./quick-auth.sh \
  --username bob \
  --password bob123 \
  --first-name Bob \
  --last-name Li \
  --email bob@example.org \
  --ldap-group IT \
  --role "IT_User"
```

`--ldap-group` 指定 LDAP 组名，`--role` 指定 Superset 角色名。
不传 `--ldap-group` 时默认等于 `--role` 的值。

### 5.3 带部门信息

```bash
./quick-auth.sh \
  --username charlie \
  --password char123 \
  --first-name Charlie \
  --last-name Zhang \
  --email charlie@example.org \
  --dept-code MKT \
  --dept-name "Marketing" \
  --role MKT_Viewer
```

### 5.4 邮箱格式用户名

```bash
./quick-auth.sh \
  --username alex@example.org \
  --password alex123 \
  --first-name Alex \
  --last-name Lao \
  --email alex@example.org \
  --role IT_User
```

脚本自动取 `@` 前部分作为 LDAP 的 `uid`。

### 5.5 PowerShell 中执行

如果只有 PowerShell，可以用：

```powershell
bash quick-auth.sh --username alice --password alice123 --first-name Alice --last-name Wang --email alice@example.org --role SH_Viewer
```

需要 Git Bash 在 PATH 中（安装 Git for Windows 后默认就有）。

---

## 6. 手动管理 LDAP 用户

### 6.1 通过 Web 界面（推荐）

1. 访问 http://localhost:8080
2. 登录：`cn=admin,dc=example,dc=org` / `admin`
3. 左侧目录树点击 `dc=example,dc=org`
4. 展开后可看到 `ou=people`（用户）和 `ou=groups`（组）

操作 | 方法
---|---
查看用户 | 点 `ou=people` 展开
查看组 | 点 `ou=groups` 展开
创建用户 | 右键 `ou=people` → **Create a child entry**
创建组 | 右键 `ou=groups` → **Create a child entry**
修改属性 | 点目标条目 → 修改属性 → 保存
移动用户到不同组 | 编辑组条目 → 在 `uniqueMember` 中增删

### 6.2 通过命令行

```bash
# 查看所有用户
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(objectClass=inetOrgPerson)" dn uid cn mail memberOf

# 查看所有组
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(objectClass=groupOfUniqueNames)" dn cn uniqueMember

# 查看指定用户
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(uid=admin)" dn uid cn mail memberOf
```

### 6.3 手动创建用户

```bash
docker compose exec ldap ldapadd -x -H ldap://localhost:389 \
  -D "cn=admin,dc=example,dc=org" -w admin << 'EOF'
dn: uid=newuser,ou=people,dc=example,dc=org
objectClass: inetOrgPerson
uid: newuser
cn: New User
sn: User
givenName: New
mail: newuser@example.org
userPassword: {SSHA}加密后的密码
EOF
```

> 密码哈希用 `docker compose exec ldap slappasswd -s "明文密码"` 生成。

### 6.4 手动将用户加入组

```bash
docker compose exec ldap ldapmodify -x -H ldap://localhost:389 \
  -D "cn=admin,dc=example,dc=org" -w admin << 'EOF'
dn: cn=IT_Admin,ou=groups,dc=example,dc=org
changetype: modify
add: uniqueMember
uniqueMember: uid=newuser,ou=people,dc=example,dc=org
EOF
```

### 6.5 从组中移除用户

```bash
docker compose exec ldap ldapmodify -x -H ldap://localhost:389 \
  -D "cn=admin,dc=example,dc=org" -w admin << 'EOF'
dn: cn=IT,ou=groups,dc=example,dc=org
changetype: modify
delete: uniqueMember
uniqueMember: uid=zhang,ou=people,dc=example,dc=org
EOF
```

---

## 7. 新增 Superset 角色

### 7.1 用脚本自动创建（推荐）

运行 `quick-auth.sh` 时指定 `--role` 参数，脚本自动：
1. 创建 LDAP 组
2. 在 Superset 创建角色（克隆 Gamma 权限）
3. 更新 `superset_config.py` 映射

### 7.2 手动创建

1. 在 Superset 中创建角色（从 Gamma 克隆权限）

```bash
docker compose exec superset sh -c '
cat > /tmp/create_role.py << "EOF"
from flask_appbuilder.security.sqla import models as fab_models
from superset import db
from superset.app import create_app

app = create_app()
with app.app_context():
    gamma = db.session.query(fab_models.Role).filter_by(name="Gamma").first()
    if gamma:
        nr = fab_models.Role(name="自定义角色名")
        nr.permissions = gamma.permissions
        db.session.add(nr)
        db.session.commit()
        print("Role created with %d permissions" % len(nr.permissions))
EOF
PYTHONPATH=/app/pythonpath SUPERSET_CONFIG_PATH=/app/pythonpath/superset_config.py python3 /tmp/create_role.py'
```

2. 在 `superset_config.py` 中添加映射

```python
AUTH_ROLES_MAPPING = {
    "superset_admins": ["Admin"],
    "superset_users": ["Gamma"],
    "IT": ["IT_User"],
    "IT_Admin": ["IT_Admin"],       # 新增
    "自定义LDAP组名": ["Superset角色名"],
}
```

3. 重启 Superset

```bash
docker compose restart superset
```

---

## 8. 迁移用户到不同组

### 8.1 新建目标组（如果不存在）

```bash
docker compose exec ldap ldapadd -x -H ldap://localhost:389 \
  -D "cn=admin,dc=example,dc=org" -w admin << 'EOF'
dn: cn=IT_Admin,ou=groups,dc=example,dc=org
objectClass: groupOfUniqueNames
cn: IT_Admin
uniqueMember: uid=zhang,ou=people,dc=example,dc=org
description: IT Administrators
EOF
```

### 8.2 从原组移除用户

```bash
docker compose exec ldap ldapmodify -x -H ldap://localhost:389 \
  -D "cn=admin,dc=example,dc=org" -w admin << 'EOF'
dn: cn=IT,ou=groups,dc=example,dc=org
changetype: modify
delete: uniqueMember
uniqueMember: uid=zhang,ou=people,dc=example,dc=org
EOF
```

### 8.3 配置映射并重启

编辑 `superset_config.py` 添加新映射：

```python
"IT_Admin": ["IT_Admin"],
```

重启：

```bash
docker compose restart superset
```

用户重新登录后自动拿到新角色。

---

## 9. 常用命令

### 服务管理

```bash
# 启动全部
docker compose --env-file .env up -d

# 停止全部（保留数据）
docker compose stop

# 启动全部
docker compose start

# 重启某个服务
docker compose restart superset

# 查看日志
docker compose logs -f superset
docker compose logs -f ldap

# 完全清理（删除数据）
docker compose down -v
```

### 数据备份

```bash
# 备份 PostgreSQL
docker compose exec postgres pg_dump -U superset superset > superset_backup_$(date +%Y%m%d).sql

# 备份 LDAP 数据
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(objectClass=*)" > ldap_backup_$(date +%Y%m%d).ldif
```

### 数据库密码管理

```bash
# 重置 Superset 管理员密码
docker compose exec superset superset fab reset-password \
  --username admin --password newpassword
```

---

## 10. 问题排查

### Q1: 登录提示 "Invalid username or password"

```bash
# 测试 LDAP 是否正常
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin "(uid=alice)" dn

# 测试用户能否在 LDAP 认证
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "uid=alice,ou=people,dc=example,dc=org" -w alice123 dn
```

### Q2: 用户登录后看到 "Forbidden" 或没有权限

原因是 LDAP 组映射未生效。排查：

```bash
# 检查用户 LDAP 组
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin \
  "(uid=admin)" memberOf

# 检查用户 Superset 角色
docker compose exec superset sh -c '
PYTHONPATH=/app/pythonpath SUPERSET_CONFIG_PATH=/app/pythonpath/superset_config.py superset fab list-users'
```

如果用户角色是 `[Public]`，说明 LDAP 组映射没匹配上：

- `memberOf` 是否包含正确的组名？
- `AUTH_ROLES_MAPPING` 中是否配置了该组？
- `superset_config.py` 修改后是否重启了 superset？

### Q3: Superset 页面报 JavaScript 错误

通常是后端 API 返回了错误。查看后端日志：

```bash
docker compose logs superset --tail=50
```

常见的 `RECAPTCHA_PUBLIC_KEY` 错误已配置为空字符串修复。

### Q4: LDAP 容器启动失败

```bash
docker compose logs ldap
```

常见原因：启用了 `memberOf` overlay 但配置冲突。已通过镜像内置的 `03-memberOf.ldif` 自动配置。

### Q5: 快速授权脚本报错

```bash
# 确保在 Git Bash 中执行
# 确认相关容器在运行
docker compose ps

# 手动测试 LDAP 操作
docker compose exec ldap ldapsearch -x -H ldap://localhost:389 \
  -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w admin "(uid=admin)" dn
```

---

## 附录：自定义 SecurityManager

`superset_config.py` 中包含自定义 SecurityManager，解决两个问题：

1. **LDAP DN 匹配**：`memberOf` 返回完整 DN（`cn=superset_admins,ou=groups,dc=example,dc=org`），自动提取 `cn` 部分匹配 `AUTH_ROLES_MAPPING`
2. **角色去重**：已从 LDAP 组映射到角色的用户不再附加 `Public` 角色

```python
class CustomSecurityManager(SupersetSecurityManager):
    def get_roles_from_keys(self, role_keys):
        # 先精确匹配，失败后从 DN 中提取 cn=xxx 再匹配
        ...

    def _ldap_calculate_user_roles(self, user_attributes):
        # 有映射角色时不附加 Public
        ...
```
