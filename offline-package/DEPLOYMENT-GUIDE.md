# Superset 离线安装部署指南

> 目标环境：CentOS 7/8 / Rocky Linux 8/9  
> Python 版本：3.12  
> 认证方式：Microsoft Active Directory  
> 更新时间：2026-07-08

---

## 一、环境要求确认

### 1.1 生产环境信息

| 项目 | 要求 |
|------|------|
| 操作系统 | CentOS 7/8 / Rocky Linux 8/9 |
| Python 版本 | 3.12 |
| 数据库 | PostgreSQL（已部署） |
| 缓存 | Redis（已部署） |
| 认证 | Microsoft Active Directory |
| 安装路径 | 自定义（如 `/opt/superset` 或其他） |

### 1.2 前置条件

生产服务器需要：

```bash
# ==================== CentOS 7 ====================
# 1. 安装 Python 3.12（CentOS 7 默认是 2.7/3.6，需要从源码编译或使用 SCL）

# 方式一：使用 SCL（Software Collections，推荐）
sudo yum install -y centos-release-scl
sudo yum install -y rh-python312 rh-python312-python-devel rh-python312-python-pip

# 启用 Python 3.12（每次使用前需要执行）
scl enable rh-python312 bash

# 方式二：从源码编译安装 Python 3.12
sudo yum groupinstall -y "Development Tools"
sudo yum install -y gcc openssl-devel bzip2-devel libffi-devel zlib-devel
wget https://www.python.org/ftp/python/3.12.0/Python-3.12.0.tgz
tar xzf Python-3.12.0.tgz
cd Python-3.12.0
./configure --enable-optimizations
make altinstall
# 安装后使用 python3.12 命令

# ==================== CentOS 8 / Rocky Linux 8/9 ====================
# 1. 安装 Python 3.12（使用 dnf）

# 方式一：直接安装
sudo dnf install -y python3.12 python3.12-devel python3.12-pip

# 方式二：使用 AppStream 模块
sudo dnf module reset python3
sudo dnf module enable python3.12
sudo dnf install -y python3.12

# ==================== 通用依赖 ====================
# 2. 编译工具和依赖（某些 Python 包需要编译）
sudo yum groupinstall -y "Development Tools"  # CentOS 7
sudo dnf groupinstall -y "Development Tools"  # CentOS 8/Rocky

# 3. LDAP 客户端库（连接 Microsoft AD 必需）
sudo yum install -y openldap-devel cyrus-sasl-devel  # CentOS 7
sudo dnf install -y openldap-devel cyrus-sasl-devel  # CentOS 8/Rocky

# 4. PostgreSQL 客户端库（psycopg2 需要）
sudo yum install -y postgresql-devel  # CentOS 7
sudo dnf install -y postgresql-devel  # CentOS 8/Rocky

# 5. 其他常用依赖
sudo yum install -y openssl-devel libffi-devel bzip2-devel \
    readline-devel sqlite-devel zlib-devel  # CentOS 7
sudo dnf install -y openssl-devel libffi-devel bzip2-devel \
    readline-devel sqlite-devel zlib-devel  # CentOS 8/Rocky

# 6. 网络访问验证
# - PostgreSQL: telnet <postgres-host> 5432
# - Redis: telnet <redis-host> 6379
# - AD: telnet <ad-server> 389 或 636
```

### 1.3 快速检查脚本

```bash
#!/bin/bash
# 检查系统是否满足要求

echo "=== 系统检查 ==="

# 检查 Python 版本
if command -v python3.12 &> /dev/null; then
    echo "✓ Python 3.12 已安装: $(python3.12 --version)"
else
    echo "✗ Python 3.12 未安装"
fi

# 检查编译工具
if command -v gcc &> /dev/null; then
    echo "✓ GCC 已安装: $(gcc --version | head -1)"
else
    echo "✗ GCC 未安装"
fi

# 检查 LDAP 库
if [ -f /usr/include/ldap.h ]; then
    echo "✓ OpenLDAP 开发库已安装"
else
    echo "✗ OpenLDAP 开发库未安装"
fi

# 检查 PostgreSQL 库
if [ -f /usr/include/libpq-fe.h ]; then
    echo "✓ PostgreSQL 开发库已安装"
else
    echo "✗ PostgreSQL 开发库未安装"
fi
```

---

## 二、离线包制作流程

### 2.1 准备制作环境

**在有网络的机器上执行（推荐使用相同系统：CentOS 7/8）**

```bash
# ==================== CentOS 7 ====================
# 安装 Python 3.12
sudo yum install -y centos-release-scl
sudo yum install -y rh-python312 rh-python312-python-devel rh-python312-python-pip
scl enable rh-python312 bash

# 安装编译依赖
sudo yum groupinstall -y "Development Tools"
sudo yum install -y openldap-devel cyrus-sasl-devel postgresql-devel \
    openssl-devel libffi-devel

# ==================== CentOS 8 / Rocky Linux 8/9 ====================
# 安装 Python 3.12
sudo dnf install -y python3.12 python3.12-devel python3.12-pip

# 安装编译依赖
sudo dnf groupinstall -y "Development Tools"
sudo dnf install -y openldap-devel cyrus-sasl-devel postgresql-devel \
    openssl-devel libffi-devel
```

### 2.2 创建虚拟环境并下载依赖

```bash
# 创建工作目录
mkdir -p ~/superset-build
cd ~/superset-build

# 创建虚拟环境（CentOS 7 使用 SCL）
# CentOS 7: scl enable rh-python312 bash
python3.12 -m venv venv
source venv/bin/activate

# 升级 pip
pip install --upgrade pip setuptools wheel

# 安装 Superset 6.0.0 及依赖
pip install apache-superset==6.0.0

# 安装数据库驱动
pip install psycopg2-binary      # PostgreSQL

# 安装缓存驱动
pip install redis                 # Redis

# 安装 LDAP 支持（连接 Microsoft AD）
pip install python-ldap

# 安装生产服务器
pip install gunicorn

# 安装异步任务队列
pip install celery[redis]

# 安装其他常用库
pip install SQLAlchemy-Utils      # 数据库工具

# 导出依赖清单
pip freeze > requirements.txt

# 查看依赖数量
wc -l requirements.txt  # 约 200-300 行

# 退出虚拟环境
deactivate
```

### 2.3 下载离线包

```bash
# 创建离线包目录
mkdir -p packages

# 下载所有依赖的 wheel 包
# 优先下载预编译包（wheel），减少目标机器编译
pip download -r requirements.txt -d packages/

# 查看下载结果
ls -lh packages/ | wc -l  # 约 200-300 个包
du -sh packages/          # 约 400-600MB

# 检查是否有源码包（.tar.gz），某些包可能没有预编译版本
find packages/ -name "*.tar.gz"

# 如果有必要，可以为特定的包编译 wheel
# pip wheel package-name -w packages/
```

### 2.4 准备配置文件

```bash
# 创建配置目录结构
mkdir -p config scripts systemd docs

# 配置文件将在后面提供
```

---

## 三、Microsoft Active Directory 配置

### 3.1 AD 连接配置要点

Microsoft AD 与标准 LDAP 的区别：

```python
# superset_config.py 中的 AD 配置

from flask_appbuilder.security.manager import AUTH_LDAP

AUTH_TYPE = AUTH_LDAP

# AD 域控制器地址
AUTH_LDAP_SERVER = "ldap://ad.example.com"  # 或 ldaps://ad.example.com:636

# AD 使用 sAMAccountName 作为用户名（不是 uid）
AUTH_LDAP_UID_FIELD = "sAMAccountName"

# AD 的搜索基础 DN
# 格式：dc=域名部分,dc=域名部分
# 例如：ad.example.com -> dc=ad,dc=example,dc=com
AUTH_LDAP_SEARCH = "dc=ad,dc=example,dc=com"

# 绑定账号（需要有搜索用户权限的 AD 账号）
AUTH_LDAP_BIND_USER = "cn=superset-bind,ou=Service Accounts,dc=ad,dc=example,dc=com"
# 或使用 User Principal Name (UPN)
# AUTH_LDAP_BIND_USER = "superset-bind@example.com"

AUTH_LDAP_BIND_PASSWORD = "your-bind-password"

# 字段映射（AD 属性名）
AUTH_LDAP_FIRSTNAME_FIELD = "givenName"
AUTH_LDAP_LASTNAME_FIELD = "sn"
AUTH_LDAP_EMAIL_FIELD = "mail"
AUTH_LDAP_GROUP_FIELD = "memberOf"

# 角色映射（AD 组名 -> Superset 角色）
AUTH_ROLES_MAPPING = {
    "CN=Superset_Admins,OU=Groups,DC=ad,DC=example,DC=com": ["Admin"],
    "CN=Superset_Users,OU=Groups,DC=ad,DC=example,DC=com": ["Gamma"],
    "CN=BI_Team,OU=Groups,DC=ad,DC=example,DC=com": ["BI_User"],
}

# 启用用户注册和角色同步
AUTH_USER_REGISTRATION = True
AUTH_USER_REGISTRATION_ROLE = "Public"
AUTH_ROLES_SYNC_AT_LOGIN = True

# TLS 配置（如果使用 LDAPS）
AUTH_LDAP_USE_TLS = False  # LDAPS 不需要 TLS
```

### 3.2 AD 组 DN 获取方法

```bash
# 在 Linux 上使用 ldapsearch 测试 AD 连接
# 安装 ldapsearch
sudo yum install -y openldap-clients  # CentOS 7
sudo dnf install -y openldap-clients  # CentOS 8/Rocky

# 测试连接
ldapsearch -x -H ldap://ad.example.com \
    -D "bind-user@example.com" -W \
    -b "dc=example,dc=com" \
    "(objectClass=group)" \
    cn dn

# 查询特定用户
ldapsearch -x -H ldap://ad.example.com \
    -D "bind-user@example.com" -W \
    -b "dc=example,dc=com" \
    "(sAMAccountName=testuser)" \
    cn mail memberOf

# 在 Windows AD 服务器上使用 PowerShell
Get-ADGroup -Filter {Name -like "*Superset*"} | Select-Object DistinguishedName
```

---

## 四、离线包目录结构

### 4.1 最终打包结构

```
superset-offline.tar.gz
│
├── packages/                      # Python wheel 包（离线安装）
│   ├── apache_superset-6.0.0-py3-none-any.whl
│   ├── psycopg2_binary-2.9.9-cp312-linux_x86_64.whl
│   ├── python_ldap-3.4.4-cp312-linux_x86_64.whl
│   └── ...（约 200-300 个包）
│
├── requirements.txt               # 依赖清单
│
├── config/                        # 配置文件模板
│   ├── superset_config.py         # Superset 主配置（AD 配置）
│   ├── gunicorn_config.py         # Gunicorn 配置
│   ├── celery_config.py           # Celery 配置
│   └── .env.example               # 环境变量模板
│
├── scripts/                       # 管理脚本
│   ├── install.sh                 # 一键安装
│   ├── check-prerequisites.sh     # 检查系统依赖
│   ├── init-superset.sh           # 初始化数据库
│   ├── start-web.sh               # 启动 Web 服务
│   ├── start-worker.sh            # 启动 Celery Worker
│   ├── stop.sh                    # 停止服务
│   └── healthcheck.sh             # 健康检查
│
├── systemd/                       # 系统服务配置
│   ├── superset-web.service       # Web 服务
│   └── superset-worker.service    # Worker 服务
│
└── docs/                          # 文档
    ├── INSTALL.md                 # 安装指南
    ├── CONFIGURE-AD.md            # AD 配置说明
    └── TROUBLESHOOTING.md         # 故障排查
```

### 4.2 安装后目录结构

```
<自定义安装路径>/（如 /opt/superset）
│
├── venv/                          # Python 虚拟环境
│   ├── bin/
│   │   ├── python3 -> python3.12
│   │   ├── pip
│   │   ├── gunicorn
│   │   ├── celery
│   │   └── superset
│   └── lib/python3.12/site-packages/
│
├── app/                           # 应用目录
│   ├── superset_config.py
│   ├── gunicorn_config.py
│   ├── .env
│   └── superset_home/
│
├── logs/                          # 日志目录
│   ├── gunicorn-error.log
│   ├── gunicorn-access.log
│   └── celery.log
│
├── scripts/                       # 管理脚本
└── packages/                      # 安装包（安装后可删除）
```

---

## 五、安装步骤（生产环境）

### 5.1 上传离线包

```bash
# 在本地机器上传到生产服务器
scp superset-offline.tar.gz user@prod-server:/tmp/

# 或使用其他传输方式（U盘、FTP 等）
```

### 5.2 检查前置条件

```bash
# 登录生产服务器
ssh user@prod-server

# 解压离线包
cd /tmp
tar -xzf superset-offline.tar.gz

# 运行预检查脚本
bash scripts/check-prerequisites.sh

# 脚本会检查：
# ✓ Python 3.12 是否安装
# ✓ 必要的系统库是否存在
# ✓ PostgreSQL 连接是否正常
# ✓ Redis 连接是否正常
# ✓ AD 域控制器是否可达
```

### 5.3 执行安装

```bash
# 解压到自定义目录（例如 /data/superset）
INSTALL_DIR=/data/superset  # 修改为您的路径
mkdir -p $INSTALL_DIR

# 复制文件
cp -r packages config scripts systemd docs $INSTALL_DIR/
cd $INSTALL_DIR

# 运行安装脚本
bash scripts/install.sh

# 安装脚本会执行：
# 1. 检查系统依赖
# 2. 创建 Python 虚拟环境
# 3. 从 packages/ 安装所有依赖
# 4. 创建必要的目录结构
# 5. 初始化配置文件（从模板复制）
# 6. 创建 systemd 服务文件
```

### 5.4 配置连接信息

```bash
# 编辑配置文件
cd $INSTALL_DIR/app

# 修改 superset_config.py
vim superset_config.py

# 必须修改的配置：
# 1. SECRET_KEY - 生成随机密钥
python3.12 -c "import secrets; print(secrets.token_urlsafe(50))"

# 2. SQLALCHEMY_DATABASE_URI - PostgreSQL 连接
SQLALCHEMY_DATABASE_URI = "postgresql+psycopg2://user:pass@host:5432/dbname"

# 3. Redis 连接
CACHE_CONFIG = {"CACHE_REDIS_URL": "redis://host:6379/2"}

# 4. AD 连接
AUTH_LDAP_SERVER = "ldap://your-ad-server"
AUTH_LDAP_BIND_USER = "bind-user@your-domain.com"
AUTH_LDAP_BIND_PASSWORD = "password"
AUTH_LDAP_SEARCH = "dc=your,dc=domain"
AUTH_ROLES_MAPPING = {"CN=YourGroup,...": ["Admin"]}
```

### 5.5 初始化数据库

```bash
# 激活虚拟环境
source $INSTALL_DIR/venv/bin/activate

# 设置环境变量
export SUPERSET_CONFIG_PATH=$INSTALL_DIR/app/superset_config.py
export PYTHONPATH=$INSTALL_DIR/app

# 初始化数据库
superset db upgrade

# 初始化 Superset
superset init

# 创建本地管理员（可选，也可以只用 AD 账号）
superset fab create-admin \
    --username admin \
    --password YourPassword \
    --firstname Admin \
    --lastname User \
    --email admin@example.com
```

### 5.6 启动服务

```bash
# 方式一：使用脚本启动（测试用）
bash $INSTALL_DIR/scripts/start-web.sh

# 方式二：使用 systemd 服务（推荐，生产环境）
# 复制服务文件
sudo cp $INSTALL_DIR/systemd/*.service /etc/systemd/system/

# 重新加载 systemd
sudo systemctl daemon-reload

# 启动服务
sudo systemctl start superset-web

# 设置开机自启
sudo systemctl enable superset-web

# 如果需要异步查询，启动 Worker
sudo systemctl start superset-worker
sudo systemctl enable superset-worker

# 查看状态
sudo systemctl status superset-web
```

### 5.7 验证安装

```bash
# 检查服务状态
systemctl status superset-web

# 查看日志
tail -f $INSTALL_DIR/logs/gunicorn-error.log

# 或使用 journalctl
sudo journalctl -u superset-web -f

# 测试 Web 界面
curl http://localhost:8088/health

# 访问 Web 界面
# http://your-server-ip:8088

# 测试 AD 登录
# 使用 AD 域账号登录
```

---

## 六、配置文件模板

### 6.1 superset_config.py（适配 Microsoft AD）

```python
# ============================================================
# Superset 配置文件 - Microsoft Active Directory 认证
# ============================================================
import os
from flask_appbuilder.security.manager import AUTH_LDAP

# ---------- 数据库连接 ----------
SQLALCHEMY_DATABASE_URI = os.environ.get(
    "SQLALCHEMY_DATABASE_URI",
    "postgresql+psycopg2://superset:password@localhost:5432/superset"
)

# ---------- 密钥（必须修改）----------
SECRET_KEY = os.environ.get("SUPERSET_SECRET_KEY", "CHANGE_ME_TO_RANDOM_STRING")

# ---------- 认证：Microsoft Active Directory ----------
AUTH_TYPE = AUTH_LDAP

# AD 域控制器
AUTH_LDAP_SERVER = os.environ.get("AUTH_LDAP_SERVER", "ldap://ad.example.com")
AUTH_LDAP_USE_TLS = False

# AD 用户名字段（sAMAccountName 是 AD 的标准字段）
AUTH_LDAP_UID_FIELD = "sAMAccountName"

# AD 搜索基础 DN
AUTH_LDAP_SEARCH = os.environ.get("AUTH_LDAP_SEARCH", "dc=example,dc=com")

# AD 绑定账号（需要有搜索用户权限）
AUTH_LDAP_BIND_USER = os.environ.get("AUTH_LDAP_BIND_USER", "bind-user@example.com")
AUTH_LDAP_BIND_PASSWORD = os.environ.get("AUTH_LDAP_BIND_PASSWORD", "")

# AD 字段映射
AUTH_LDAP_FIRSTNAME_FIELD = "givenName"
AUTH_LDAP_LASTNAME_FIELD = "sn"
AUTH_LDAP_EMAIL_FIELD = "mail"
AUTH_LDAP_GROUP_FIELD = "memberOf"

# AD 组 -> Superset 角色映射
AUTH_ROLES_MAPPING = {
    # 示例：根据您的 AD 组修改
    "CN=BI_Admins,OU=Groups,DC=example,DC=com": ["Admin"],
    "CN=BI_Users,OU=Groups,DC=example,DC=com": ["Gamma"],
}

# 用户注册和角色同步
AUTH_USER_REGISTRATION = True
AUTH_USER_REGISTRATION_ROLE = "Public"
AUTH_ROLES_SYNC_AT_LOGIN = True

# ---------- 缓存 ----------
CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 300,
    "CACHE_KEY_PREFIX": "superset_",
    "CACHE_REDIS_URL": os.environ.get("CACHE_REDIS_URL", "redis://localhost:6379/2"),
}

DATA_CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_DEFAULT_TIMEOUT": 300,
    "CACHE_KEY_PREFIX": "superset_data_",
    "CACHE_REDIS_URL": os.environ.get("CACHE_REDIS_URL", "redis://localhost:6379/2"),
}

# ---------- Celery ----------
class CeleryConfig:
    broker_url = os.environ.get("CELERY_BROKER_URL", "redis://localhost:6379/1")
    result_backend = os.environ.get("CELERY_RESULT_BACKEND", "redis://localhost:6379/2")
    imports = ("superset.sql_lab",)
    result_expires = 3600

CELERY_CONFIG = CeleryConfig

# ---------- 其他 ----------
RECAPTCHA_PUBLIC_KEY = ""
RECAPTCHA_PRIVATE_KEY = ""
ENABLE_CORS = True
CORS_OPTIONS = {"supports_credentials": True}
FEATURE_FLAGS = {"ENABLE_TEMPLATE_PROCESSING": True}
```

### 6.2 gunicorn_config.py

```python
# Gunicorn 生产配置
bind = "0.0.0.0:8088"
workers = 4
worker_class = "gthread"
threads = 2
timeout = 120
keepalive = 5
errorlog = "/var/log/superset/gunicorn-error.log"
accesslog = "/var/log/superset/gunicorn-access.log"
loglevel = "info"
```

### 6.3 systemd 服务配置

#### superset-web.service

```ini
[Unit]
Description=Superset Web Server
After=network.target postgresql.service redis.service
Wants=postgresql.service redis.service

[Service]
Type=simple
User=superset
Group=superset
WorkingDirectory=/opt/superset/app
Environment="PATH=/opt/superset/venv/bin"
Environment="PYTHONPATH=/opt/superset/app"
Environment="SUPERSET_CONFIG_PATH=/opt/superset/app/superset_config.py"
ExecStart=/opt/superset/venv/bin/gunicorn \
    -c /opt/superset/app/gunicorn_config.py \
    'superset.app:create_app()'
ExecReload=/bin/kill -s HUP $MAINPID
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
```

#### superset-worker.service

```ini
[Unit]
Description=Superset Celery Worker
After=network.target redis.service
Wants=redis.service

[Service]
Type=simple
User=superset
Group=superset
WorkingDirectory=/opt/superset/app
Environment="PATH=/opt/superset/venv/bin"
Environment="PYTHONPATH=/opt/superset/app"
Environment="SUPERSET_CONFIG_PATH=/opt/superset/app/superset_config.py"
ExecStart=/opt/superset/venv/bin/celery \
    -A superset.tasks.celery_app:app \
    worker --pool=prefork -c 4 -l INFO
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
```

---

## 七、常见问题排查

### 7.1 Python 包安装失败

```bash
# 检查是否有缺失的系统库
ldd /opt/superset/venv/lib/python3.12/site-packages/psycopg2/_psycopg.cpython-312-x86_64-linux-gnu.so

# 安装缺失的库
sudo yum install -y postgresql-libs  # CentOS 7
sudo dnf install -y postgresql-libs  # CentOS 8/Rocky
```

### 7.2 AD 连接失败

```bash
# 测试 AD 连接
ldapsearch -x -H ldap://ad.example.com \
    -D "bind-user@example.com" -W \
    -b "dc=example,dc=com" \
    "(sAMAccountName=testuser)"

# 检查防火墙
telnet ad.example.com 389   # LDAP
telnet ad.example.com 636   # LDAPS

# 检查 SELinux（CentOS/Rocky 默认开启）
getenforce
# 如果是 Enforcing，可能需要调整策略
sudo setsebool -P httpd_can_network_connect 1
```

### 7.3 数据库连接失败

```bash
# 测试 PostgreSQL 连接
psql -h postgres-host -U superset -d superset

# 检查防火墙
telnet postgres-host 5432

# 检查连接字符串
source /opt/superset/venv/bin/activate
python -c "
from sqlalchemy import create_engine
engine = create_engine('postgresql+psycopg2://user:pass@host/db')
conn = engine.connect()
print('Connected!')
conn.close()
"
```

### 7.4 权限问题

```bash
# 创建 superset 用户
sudo useradd -r -s /bin/bash superset

# 设置目录权限
sudo chown -R superset:superset /opt/superset

# 创建日志目录
sudo mkdir -p /var/log/superset
sudo chown superset:superset /var/log/superset
```

---

## 八、下一步

确认此方案后，我将生成：

1. ✅ `install.sh` - 自动化安装脚本
2. ✅ `check-prerequisites.sh` - 系统检查脚本
3. ✅ `init-superset.sh` - 数据库初始化脚本
4. ✅ `start-web.sh` / `stop.sh` - 服务管理脚本
5. ✅ `superset_config.py` - AD 配置模板
6. ✅ systemd 服务文件
7. ✅ 完整文档

**请确认方案是否满足需求，我可以开始生成具体脚本。**
