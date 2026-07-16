# Superset 6.1.0 离线部署教程（CentOS / Rocky Linux）

> 适用于：CentOS 7/8、Rocky Linux 8/9  
> 策略：有网机器下载 → 打包 → 离线机器安装  
> 数据源：外部 PostgreSQL / Redis / MS AD（宿主机已有）

---

## 目录

- [第一部分：有网环境（下载 + 验证）](#第一部分有网环境下载--验证)
- [第二部分：离线环境（安装 + 启动）](#第二部分离线环境安装--启动)

---

## 第一部分：有网环境（下载 + 验证）

> **在哪做：** 一台能联网的 Linux 机器（你的 Rocky Linux 就可以）

### 1.1 创建项目目录

```bash
mkdir -p ~/superset-build/packages
cd ~/superset-build
```

最终目录结构：

```
~/superset-build/
├── packages/          ← 所有 .whl 和 .tar.gz
├── venv/              ← 虚拟环境（用于验证）
└── superset_config.py ← 你的配置文件
```

### 1.2 安装系统依赖

```bash
# CentOS 用 yum，Rocky 用 dnf（以下统一用 dnf，CentOS 也兼容）
sudo dnf install -y epel-release

# CentOS 8 还需要
sudo dnf config-manager --set-enabled powertools 2>/dev/null || true
# Rocky Linux 9 还需要
sudo dnf config-manager --set-enabled crb 2>/dev/null || true

# Python 3.11
sudo dnf install -y python3.11 python3.11-pip python3.11-devel

# 编译依赖（python-ldap、psycopg2 等需要 gcc 编译）
sudo dnf install -y gcc gcc-c++ make
sudo dnf install -y openldap-devel      # python-ldap
sudo dnf install -y libpq-devel         # psycopg2
sudo dnf install -y libffi-devel openssl-devel
```

验证 gcc：

```bash
gcc --version
# 必须输出版本号，否则后面编译会报错
```

### 1.3 创建虚拟环境

```bash
cd ~/superset-build
python3.11 -m venv spenv
source spenv/bin/activate

# 升级 pip
pip install --upgrade pip setuptools wheel
```

### 1.4 安装 Superset（有网直接装）

```bash
pip install apache-superset==6.1.0
pip install apache-superset==6.0.0
```

> 如果报缺 `odfpy` 等包，是不影响核心功能的可选依赖，忽略即可。

### 1.5 安装额外驱动

```bash
pip install \
  clickhouse-connect \
  psycopg2-binary \
  gunicorn \
  gevent==24.2.1 \
  redis \
  rich
```

### 1.6 安装 python-ldap（AD 认证用）

```bash
pip install python-ldap
```

> 如果这步报错，说明 gcc 或 openldap-devel 没装好，回到 1.2。

### 1.7 验证安装

```bash
python3 -c "
import superset; print('superset:', superset.__version__)
import clickhouse_connect; print('clickhouse_connect: OK')
import psycopg2; print('psycopg2: OK')
import ldap; print('python-ldap: OK')
import gunicorn; print('gunicorn: OK')
"
```

### 1.8 放配置文件

把 `superset_config.py` 复制到项目目录：

```bash
cp /你的路径/superset_config.py ~/superset-build/
```

### 1.9 配置外部服务连接

> **注意：** 离线环境没有 `.env` 文件，`superset_config.py` 里所有用 `os.environ.get()` 获取的变量都需要直接填值。

修改 `superset_config.py` 中的以下地址，指向你宿主机上的服务：

```python
# ---------- 密钥（必须改，否则 Session 不安全） ----------
# 不再用 os.environ.get()，直接填固定值
SECRET_KEY = "你的随机密钥（用 openssl rand -base64 42 生成）"

# PostgreSQL
SQLALCHEMY_DATABASE_URI = "postgresql+psycopg2://用户名:密码@宿主机IP:5432/superset"

# Redis（无密码）
CACHE_CONFIG = {"CACHE_TYPE": "RedisCache", "CACHE_REDIS_URL": "redis://宿主机IP:6379/0"}
DATA_CACHE_CONFIG = {"CACHE_TYPE": "RedisCache", "CACHE_REDIS_URL": "redis://宿主机IP:6379/0"}

# Celery（用同一 Redis 的不同 DB）
class CeleryConfig:
    broker_url = "redis://宿主机IP:6379/1"
    result_backend = "redis://宿主机IP:6379/2"
CELERY_CONFIG = CeleryConfig

# AD（找 IT 要实际地址和 DN）
AUTH_LDAP_SERVER = "ldap://你的AD服务器:389"
AUTH_LDAP_SEARCH = "dc=公司域名,dc=local"
AUTH_LDAP_BIND_USER = "cn=管理员,cn=Users,dc=公司域名,dc=local"
AUTH_LDAP_BIND_PASSWORD = "密码"
```

### 1.10 验证外部服务连通性

```bash
cd ~/superset-build
source venv/bin/activate
export SUPERSET_CONFIG_PATH=~/superset-build/superset_config.py

# PostgreSQL
python3 -c "
from sqlalchemy import create_engine
engine = create_engine('postgresql+psycopg2://用户名:密码@宿主机IP:5432/superset')
engine.execute('SELECT 1')
print('✅ PostgreSQL 连接成功')
"

# Redis
python3 -c "
import redis
r = redis.Redis(host='宿主机IP', port=6379, db=0)
r.ping()
print('✅ Redis 连接成功')
"

# AD
python3 -c "
import ldap
conn = ldap.initialize('ldap://192.168.118.1:389')
conn.simple_bind_s('cn=admin,dc=example,dc=org', 'admin')
result = conn.search_s('dc=example,dc=org', ldap.SCOPE_SUBTREE, '(uid=Alex)')
print(result)
print('✅ AD 连接成功')
"
```

### 1.11 启动验证（有网机器上测试）

```bash
cd ~/superset-build
source spenv60/bin/activate
export SUPERSET_CONFIG_PATH=~/superset-build/superset_config.py

echo 'export SUPERSET_CONFIG_PATH=/data/superset60_py/superset_config.py' >> ~/.bashrc
source ~/.bashrc


# 初始化数据库
superset db upgrade

# 初始化角色和权限
superset init

# 创建管理员
superset fab create-admin \
  --username admin \
  --password "admin" \
  --firstname Admin \
  --lastname User \
  --email admin@company.com

# 开发模式启动（验证用）
superset run -p 8088 --with-threads

superset run -p 8088 --with-threads --host 0.0.0.0


```

**浏览器访问** `http://你的联网机器IP:8088`

- ✅ 登录页正常
- ✅ 用 AD 账号能登录
- ✅ Dashboard 能加载

**按 Ctrl+C 停止后，进入下一步打包。**

### 1.12 下载所有包到 packages 目录

```bash
cd ~/superset-build
source venv/bin/activate

# 冻结当前环境的所有依赖
pip freeze > requirements.txt

# 下载所有包到 packages/（wheel + 源码混合）
pip download -r requirements.txt -d packages

# 下载额外的包（确保齐全）
pip download -d packages \
  apache-superset==6.0.0 \
  clickhouse-connect \
  psycopg2-binary \
  gunicorn \
  gevent==24.2.1 \
  redis \
  python-ldap
  
pip download -d packages setuptools wheel  
  
  
  
```

确认下载完成：

```bash
ls packages/ | wc -l
# 应该 150-200 个文件

ls packages/*.tar.gz 2>/dev/null | head -3
# 如果有 .tar.gz，说明这些包需要在离线机器上编译
```

### 1.13 打包

```bash
cd ~/superset-build
tar czf superset-offline.tar.gz \
  packages/ \
  requirements.txt \
  superset_config.py
```

现在 `superset-offline.tar.gz` 就可以传到离线机器了。

---

## 第二部分：离线环境（安装 + 启动）

> **在哪做：** 没有互联网的 CentOS / Rocky Linux 生产机器

### 2.1 上传并解压

```bash
# 方法一：scp 上传
scp superset-offline.tar.gz root@你的离线机器IP:/opt/

# 方法二：U盘拷（离线机器通常只能这样）
# 解压
cd /opt
tar xzf superset-offline.tar.gz
```

目录结构：

```
/opt/
├── packages/          ← 所有 .whl 和 .tar.gz
├── requirements.txt   ← 依赖清单
└── superset_config.py ← 你的配置文件
```

### 2.2 安装系统依赖（gcc 必须）

```bash
# CentOS
sudo yum install -y epel-release
sudo yum install -y python3.11 python3.11-pip python3.11-devel
sudo yum install -y gcc gcc-c++ make
sudo yum install -y openldap-devel libpq-devel libffi-devel openssl-devel

# Rocky Linux
sudo dnf install -y epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install -y python3.11 python3.11-pip python3.11-devel
sudo dnf install -y gcc gcc-c++ make
sudo dnf install -y openldap-devel libpq-devel libffi-devel openssl-devel


sudo dnf download --resolve --destdir=rpm-packages \
    gcc gcc-c++ make \
    openldap-devel \
    libpq-devel \
    libffi-devel openssl-devel \
    python3.11 python3.11-pip python3.11-devel



```

### 2.3 创建虚拟环境

```bash
cd /opt
python3.11 -m venv superset-venv
source superset-venv/bin/activate
pip install --upgrade pip setuptools wheel
```

### 2.4 离线安装 Superset

```bash
source /opt/superset-venv/bin/activate

# 离线安装全部依赖
pip install \
  --no-index \
  --find-links /opt/packages \
  --no-build-isolation
  -r /opt/requirements.txt
```

> `--no-index` 禁止从网络下载，只从 `--find-links` 指定的本地目录找包。

### 2.5 放配置文件

```bash
sudo mkdir -p /etc/superset
sudo cp /opt/superset_config.py /etc/superset/
```

### 2.6 初始化

```bash
source /opt/superset-venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py
export PYTHONPATH=/etc/superset

# 写入 ~/.bashrc 永久生效
echo 'export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py' >> ~/.bashrc
echo 'export PYTHONPATH=/etc/superset' >> ~/.bashrc

# 初始化
superset db upgrade
superset init

# 创建管理员
superset fab create-admin \
  --username admin \
  --password "密码" \
  --firstname Admin \
  --lastname User \
  --email admin@company.com
```

### 2.7 启动

**开发模式（先测试）：**

```bash
source /opt/superset-venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py

superset run -p 8088 --with-threads
superset run -p 8088 --with-threads --host 0.0.0.0


```

**生产模式（gunicorn）：**

```bash
source /opt/superset-venv/bin/activate
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py

gunicorn \
  --bind 0.0.0.0:8088 \
  --workers 4 \
  --timeout 120 \
  'superset.app:create_app()'
```

**Systemd 服务（开机自启）：**

```bash
sudo tee /etc/systemd/system/superset-web.service << 'EOF'
[Unit]
Description=Superset Web Service
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt
Environment=PATH=/opt/superset-venv/bin:/usr/local/bin:/usr/bin
Environment=SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py
Environment=PYTHONPATH=/etc/superset
ExecStart=/opt/superset-venv/bin/gunicorn \
    --bind 0.0.0.0:8088 --workers 4 --timeout 120 \
    'superset.app:create_app()'
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable superset-web
sudo systemctl start superset-web
```

### 2.8 验证

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:8088/health
# 返回 200 表示正常
```

浏览器访问 `http://你的离线机器IP:8088`，用 AD 账号登录。

---

## 附录：关键命令速查

| 操作 | 有网机器 | 离线机器 |
|------|---------|---------|
| 安装 Superset | `pip install apache-superset` | `pip install --no-index --find-links ./packages` |
| 打包依赖 | `pip download -d packages` | 不需要（已有 packages） |
| 安装依赖 | 从 PyPI 在线装 | 从本地 packages 装 |
| python-ldap | 需要 gcc | 需要 gcc |
| 配置文件 | `superset_config.py` | 复制同一份 |
