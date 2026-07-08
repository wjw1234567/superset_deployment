# Superset 6.0.0 CentOS 离线部署教程（分步版）

> 部署方式：Python 3.11 虚拟环境（无 Docker）  
> 数据库：外部 PostgreSQL  
> 缓存：外部 Redis  
> 认证：Microsoft AD  
> 离线环境：有网机器下载 → 拷贝到 CentOS → 离线安装

---

## 目录

- [第一步：理解整体流程](#第一步理解整体流程)
- [第二步：在有网机器上下载所有依赖](#第二步在有网机器上下载所有依赖)
- [第三步：将文件打包传到 CentOS](#第三步将文件打包传到-centos)
- [第四步：CentOS 安装 Python 3.11](#第四步centos-安装-python-311)
- [第五步：CentOS 创建虚拟环境并离线安装](#第五步centos-创建虚拟环境并离线安装)
- [第六步：配置 PostgreSQL 连接](#第六步配置-postgresql-连接)
- [第七步：配置 Microsoft AD 认证](#第七步配置-microsoft-ad-认证)
- [第八步：配置 Redis 缓存](#第八步配置-redis-缓存)
- [第九步：配置 ClickHouse RLS](#第九步配置-clickhouse-rls)
- [第十步：初始化 Superset](#第十步初始化-superset)
- [第十一步：启动 Superset](#第十一步启动-superset)
- [第十二步：验证安装](#第十二步验证安装)

---

## 第一步：理解整体流程

```
    你的 Windows 电脑（有网）                    CentOS 服务器（离线）
     │                                                  │
     │ 1. pip download 下载所有依赖包                    │
     │    （apache-superset、clickhouse-connect           │
     │      python-ldap、psycopg2-binary 等）             │
     │                                                  │
     │ 2. 准备 superset_config.py                        │
     │                                                  │
     │ 3. 将 packages/ + superset_config.py              │
     │    → 打包 → scp → CentOS 服务器                   │
     │                                                  │
     │                                   4. yum install gcc + openldap-devel
     │                                   5. python3.11 -m venv
     │                                   6. pip install --no-index ./packages/*
     │                                   7. superset db upgrade
     │                                   8. gunicorn 启动
```

**为什么要有网机器下载？**  
因为 CentOS 是离线的，无法直接从 PyPI 安装包。你需要在一台有网的机器上先把所有 `.whl` 和 `.tar.gz` 包下载下来，然后传到 CentOS 上离线安装。

**为什么需要 gcc？**  
有些包（如 `python-ldap`）没有编译好的 wheel，需要在 CentOS 上用 gcc 现场编译源码。

---

## 第二步：在有网机器上下载所有依赖

你需要一台有互联网的 Linux 机器（可以是你的 WSL、虚拟机、或跳板机）。

### 2.1 安装 Python 3.11

```bash
# 如果有网机器是 Ubuntu / Debian
sudo apt update
sudo apt install -y python3.11 python3.11-pip python3.11-venv

# 如果有网机器是 CentOS
sudo yum install -y epel-release
sudo yum install -y python3.11 python3.11-pip python3.11-devel
```

### 2.2 创建目录

```bash
mkdir -p ~/superset-build/packages
cd ~/superset-build
```

### 2.3 创建虚拟环境

```bash
python3.11 -m venv venv
source venv/bin/activate
```

### 2.4 升级 pip

```bash
pip install --upgrade pip setuptools wheel
```

### 2.5 下载 Superset 核心包

```bash
cd ~/superset-build

pip download \
  --only-binary=:all: \
  -d ./packages \
  apache-superset==6.0.0
```

> **说明**  
> `--only-binary=:all:` 表示只下载编译好的 wheel，不下源码  
> `-d ./packages` 指定下载到 packages 目录  
> 如果某个包没有 wheel，pip 会报错，后面再单独处理

### 2.6 下载额外的 Python 包

```bash
# 这些是 Superset 之外你可能需要的包
pip download \
  --only-binary=:all: \
  -d ./packages \
  clickhouse-connect \
  psycopg2-binary \
  redis \
  gunicorn \
  gevent
```

### 2.7 下载 python-ldap（需要编译，所以不用 --only-binary）

```bash
# python-ldap 没有编译好的 wheel，必须下载源码包
pip download \
  --no-binary python-ldap \
  -d ./packages \
  python-ldap
```

### 2.8 确认下载完成

```bash
ls ~/superset-build/packages/ | wc -l
# 预计会有 150-200 个文件

ls ~/superset-build/packages/ | head -20
# 会看到很多 .whl 文件和几个 .tar.gz 文件
```

---

## 第三步：将文件打包传到 CentOS

### 3.1 打包

```bash
cd ~/superset-build
tar czf superset-packages.tar.gz packages/
```

### 3.2 上传到 CentOS

```bash
# 在你有网的机器上执行，把文件传到 CentOS
scp superset-packages.tar.gz root@你的CentOS地址:/opt/
```

> 如果你的有网机器是 Windows，可以用 WinSCP 或 FileZilla 上传。

### 3.3 同时上传 superset_config.py

你也可以现在就把配置文件写好一起传过去，或者到 CentOS 上再编辑。

---

## 第四步：CentOS 安装 Python 3.11

从现在开始，所有操作都在**离线 CentOS 服务器**上执行。

### 4.1 先确认 CentOS 版本

```bash
cat /etc/centos-release
# CentOS Linux release 7.9.2009
```

### 4.2 检查是否已安装 Python 3

```bash
python3.11 --version 2>/dev/null || python3 --version 2>/dev/null
```

如果没有 Python 3.11，需要编译安装。

### 4.3 安装编译 Python 所需的系统依赖

```bash
sudo yum install -y gcc gcc-c++ make
sudo yum install -y openssl-devel libffi-devel bzip2-devel readline-devel sqlite-devel
```

> **为什么装这些？**  
> Python 源码编译需要这些开发库，否则编译出来的 Python 缺少 SSL、SQLite 等关键模块。

### 4.4 下载 Python 3.11 源码（有网机器上提前下载好）

这一步需要在有网机器上执行：

```bash
# 在有网机器上
cd ~/superset-build
wget https://www.python.org/ftp/python/3.11.9/Python-3.11.9.tgz
```

然后传到 CentOS：

```bash
scp Python-3.11.9.tgz root@你的CentOS地址:/opt/
```

### 4.5 编译安装 Python 3.11

```bash
cd /opt
sudo tar xzf Python-3.11.9.tgz
cd Python-3.11.9

# 配置编译选项
sudo ./configure --prefix=/usr/local/python3.11 --enable-optimizations

# 编译（-j 后面的数字是 CPU 核心数，越大越快）
sudo make -j$(nproc)

# 安装
sudo make install

# 创建软链接
sudo ln -sf /usr/local/python3.11/bin/python3.11 /usr/local/bin/python3.11
sudo ln -sf /usr/local/python3.11/bin/pip3.11 /usr/local/bin/pip3.11
```

### 4.6 验证 Python 安装

```bash
/usr/local/bin/python3.11 --version
# Python 3.11.9

/usr/local/bin/pip3.11 --version
# pip 24.0 或类似
```

---

## 第五步：CentOS 创建虚拟环境并离线安装

### 5.1 解压依赖包

```bash
cd /opt
sudo tar xzf superset-packages.tar.gz
# 会创建 /opt/packages/ 目录
```

### 5.2 创建项目目录和虚拟环境

```bash
sudo mkdir -p /opt/superset
cd /opt/superset

# 创建 Python 虚拟环境
/usr/local/bin/python3.11 -m venv venv

# 激活虚拟环境
source venv/bin/activate
```

> **为什么要用虚拟环境？**  
> 避免和系统的 Python 包冲突，也方便以后升级或删除。

### 5.3 升级虚拟环境中的 pip

```bash
pip install --upgrade pip setuptools wheel
```

### 5.4 离线安装 apache-superset

```bash
pip install \
  --no-index \
  --find-links /opt/packages \
  apache-superset==6.0.0
```

> **`--no-index`** 表示不从 PyPI 下载  
> **`--find-links /opt/packages`** 表示从本地目录找包

### 5.5 安装额外依赖

```bash
pip install \
  --no-index \
  --find-links /opt/packages \
  clickhouse-connect \
  psycopg2-binary \
  redis \
  gunicorn \
  gevent
```

### 5.6 安装 python-ldap（需要 gcc 编译）

```bash
pip install \
  --no-index \
  --find-links /opt/packages \
  python-ldap
```

> **如果这步报错**，通常是缺少 `openldap-devel`，执行：
> ```bash
> sudo yum install -y openldap-devel
> # 然后重试 pip install python-ldap
> ```

### 5.7 验证所有包安装成功

```bash
python3 -c "
import superset; print('superset:', superset.__version__)
import clickhouse_connect; print('clickhouse_connect: OK')
import psycopg2; print('psycopg2: OK')
import ldap; print('python-ldap: OK')
import gunicorn; print('gunicorn: OK')
import redis; print('redis: OK')
"
```

输出应该类似：

```
superset: 6.0.0
clickhouse_connect: OK
psycopg2: OK
python-ldap: OK
gunicorn: OK
redis: OK
```

---

## 第六步：配置 PostgreSQL 连接

### 6.1 确认 PostgreSQL 连接信息

你需要从 DBA 拿到以下信息：

| 参数 | 说明 | 示例 |
|------|------|------|
| 地址 | PostgreSQL 服务器 | `192.168.1.100` |
| 端口 | 默认 5432 | `5432` |
| 数据库名 | 用于 Superset | `superset` |
| 用户名 | 连接用户 | `superset_user` |
| 密码 | 连接密码 | `xxxxxx` |

### 6.2 配置 PostgreSQL 连接

在 `superset_config.py` 中修改这一行：

```python
SQLALCHEMY_DATABASE_URI = "postgresql+psycopg2://superset_user:密码@192.168.1.100:5432/superset"
```

> **格式说明**  
> `postgresql+psycopg2://用户名:密码@主机地址:端口/数据库名`

### 6.3 测试连接是否通（从 CentOS）

```bash
# 方法1：用 psql 测试（需安装 postgresql 客户端）
psql -h 192.168.1.100 -U superset_user -d superset -c "SELECT 1"

# 方法2：用 Python 测试
source /opt/superset/venv/bin/activate
python3 -c "
from sqlalchemy import create_engine
engine = create_engine('postgresql+psycopg2://superset_user:密码@192.168.1.100:5432/superset')
engine.execute('SELECT 1')
print('PostgreSQL 连接成功')
"
```

---

## 第七步：配置 Microsoft AD 认证

### 7.1 确认 AD 连接信息

从 IT 部门获取：

| 参数 | 说明 | 示例 |
|------|------|------|
| AD 服务器 | LDAP 地址 | `ldap://ad.company.com:389` |
| Base DN | 用户搜索根 | `dc=company,dc=com` |
| 绑定用户 | 搜索用管理员 | `cn=admin,cn=Users,dc=company,dc=com` |
| 绑定密码 | 管理员密码 | `xxxxx` |
| AD 用户名字段 | AD 的属性名 | `sAMAccountName` |

### 7.2 配置 AD 认证

```python
AUTH_TYPE = AUTH_LDAP
AUTH_LDAP_SERVER = "ldap://ad.company.com:389"
AUTH_LDAP_USE_TLS = False
AUTH_LDAP_SEARCH = "dc=company,dc=com"
AUTH_LDAP_UID_FIELD = "sAMAccountName"      # AD 用 sAMAccountName
AUTH_LDAP_BIND_USER = "cn=管理员账号,cn=Users,dc=company,dc=com"
AUTH_LDAP_BIND_PASSWORD = "管理员密码"
AUTH_LDAP_FIRSTNAME_FIELD = "givenName"
AUTH_LDAP_LASTNAME_FIELD = "sn"
AUTH_LDAP_EMAIL_FIELD = "mail"
```

### 7.3 角色映射

```python
AUTH_ROLES_MAPPING = {
    # LDAP 组名           → Superset 角色
    "superset_admins":     ["Admin"],
    "superset_users":      ["Gamma"],
    "IT":                  ["IT_Viewer"],
}
AUTH_ROLES_SYNC_AT_LOGIN = True
AUTH_USER_REGISTRATION = True
AUTH_USER_REGISTRATION_ROLE = "Public"
```

### 7.4 测试 AD 连接

```bash
source /opt/superset/venv/bin/activate

# 测试能不能查询 AD
python3 -c "
import ldap
conn = ldap.initialize('ldap://ad.company.com:389')
conn.simple_bind_s('cn=管理员账号,cn=Users,dc=company,dc=com', '密码')
result = conn.search_s('dc=company,dc=com', ldap.SCOPE_SUBTREE, '(sAMAccountName=testuser)')
print('AD 连接成功')
print('找到用户:', result[0][0] if result else '无')
"
```

---

## 第八步：配置 Redis 缓存

### 8.1 确认 Redis 连接信息

| 参数 | 说明 | 示例 |
|------|------|------|
| 地址 | Redis 服务器 | `192.168.1.101` |
| 端口 | 默认 6379 | `6379` |
| 密码 | 如有 | `redis123` |

### 8.2 配置 Redis

```python
CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 300,
    "CACHE_KEY_PREFIX": "superset_meta_",
    "CACHE_REDIS_URL": "redis://:密码@192.168.1.101:6379/2",
}

DATA_CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 300,
    "CACHE_KEY_PREFIX": "superset_data_",
    "CACHE_REDIS_URL": "redis://:密码@192.168.1.101:6379/2",
}

class CeleryConfig:
    broker_url = "redis://:密码@192.168.1.101:6379/1"
    result_backend = "redis://:密码@192.168.1.101:6379/2"
    imports = ("superset.sql_lab",)
    result_expires = 3600

CELERY_CONFIG = CeleryConfig
```

> **注意**：如果 Redis 没有密码，写成 `redis://192.168.1.101:6379/0`

### 8.3 测试 Redis 连接

```bash
source /opt/superset/venv/bin/activate
python3 -c "
import redis
r = redis.Redis(host='192.168.1.101', port=6379, password='密码', db=0)
r.ping()
print('Redis 连接成功')
"
```

---

## 第九步：配置 ClickHouse RLS

如果你需要行级权限控制（RLS），配置 ClickHouse 连接：

```python
RLS_CLICKHOUSE_HOST = "你的clickhouse地址"
RLS_CLICKHOUSE_PORT = 8123
RLS_CLICKHOUSE_USER = "default"
RLS_CLICKHOUSE_PASSWORD = "密码"
RLS_CLICKHOUSE_DATABASE = "superset"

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

不需要 RLS 的话，留空即可。

---

## 第十步：初始化 Superset

### 10.1 创建配置文件目录

```bash
sudo mkdir -p /etc/superset
sudo cp 你的superset_config.py /etc/superset/
```

### 10.2 设置环境变量

```bash
source /opt/superset/venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py
export PYTHONPATH=/etc/superset

# 写入 ~/.bashrc 永久生效
echo 'export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py' >> ~/.bashrc
echo 'export PYTHONPATH=/etc/superset' >> ~/.bashrc
```

### 10.3 初始化数据库

```bash
superset db upgrade
```

> **说明**：这会在 PostgreSQL 中创建 Superset 所需的所有表。

### 10.4 初始化角色和权限

```bash
superset init
```

> **说明**：创建 Admin、Gamma、Alpha 等内置角色，并分配权限。

### 10.5 创建管理员账号

```bash
superset fab create-admin \
  --username admin \
  --password "你的密码" \
  --firstname Admin \
  --lastname User \
  --email admin@company.com
```

---

## 第十一步：启动 Superset

### 11.1 开发模式（直接运行，测试用）

```bash
source /opt/superset/venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py

superset run -p 8088 --with-threads
```

访问 `http://你的CentOS地址:8088` 测试。按 Ctrl+C 停止。

### 11.2 生产模式（用 gunicorn 启动）

```bash
source /opt/superset/venv/bin/activate

gunicorn \
  --bind 0.0.0.0:8088 \
  --workers 4 \
  --timeout 120 \
  'superset.app:create_app()'
```

> **`--workers 4`**：4 个进程处理请求，按 CPU 核心数调整

---

## 第十二步：验证安装

### 12.1 验证 Web 服务

```bash
curl -s http://localhost:8088/health
# 应返回 200 或 OK

curl -s -o /dev/null -w "%{http_code}" http://localhost:8088/login/
# 应返回 200
```

### 12.2 验证 AD 登录

用你的 AD 账号登录 `http://你的CentOS地址:8088`

### 12.3 验证 RLS

```bash
source /opt/superset/venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py

python3 -c "
from superset_config import rls_filter
result = rls_filter('test')
print('RLS 函数正常，结果:', repr(result))
"
```

### 12.4 确认所有配置项已加载

```bash
source /opt/superset/venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py

python3 -c "
from superset_config import (
    SQLALCHEMY_DATABASE_URI,
    AUTH_LDAP_SERVER,
    CACHE_CONFIG,
)
print('DB:', SQLALCHEMY_DATABASE_URI[:50])
print('AD:', AUTH_LDAP_SERVER)
print('缓存:', CACHE_CONFIG['CACHE_TYPE'])
"
```
