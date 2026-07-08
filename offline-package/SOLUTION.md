# Superset 离线安装方案

> 版本：Superset 6.0.0  
> 更新时间：2026-07-08

---

## 一、方案概述

### 1.1 核心思路

**完全不依赖 Docker，使用 Python 虚拟环境 + pip 离线包方式进行部署**

```
有网络环境                         生产环境（离线）
    │                                   │
    ├─ 下载 Python 包                   ├─ 安装 Python 3.10+
    ├─ 打包虚拟环境/依赖                 ├─ 解压离线包
    └─ 生成配置模板                     └─ 安装依赖 + 初始化
```

### 1.2 架构图

```
┌─────────────────────────────────────────────────────────┐
│                  superset-offline.tar.gz                │
├─────────────────────────────────────────────────────────┤
│  packages/          # 所有 Python wheel 包（离线安装）   │
│  requirements.txt   # 依赖清单（可审计、可迁移）         │
│  install.sh         # 一键安装脚本                       │
│  config/            # 配置文件模板                       │
│  scripts/           # 启动/停止/初始化脚本               │
│  systemd/           # 系统服务配置                       │
│  docs/              # 部署文档                           │
└─────────────────────────────────────────────────────────┘
```

---

## 二、方案详解

### 2.1 两种实现方式对比

#### 方式 A：虚拟环境整体打包

**原理**：直接打包整个 Python 虚拟环境

**优点**：
- 一键解压即用
- 环境完整，不需要额外下载

**缺点**：
- ❌ 源机器和目标机器路径必须完全一致（如 `/opt/superset`）
- ❌ Python 版本必须完全一致（3.10.5 vs 3.10.6 可能有问题）
- ❌ 操作系统架构必须一致（x86_64 vs ARM）

**适用场景**：目标环境完全可控，路径固定

---

#### 方式 B：pip download 离线包（推荐）

**原理**：下载所有 wheel 包，在目标机器创建虚拟环境后安装

**优点**：
- ✅ 路径灵活，可以安装到任意目录
- ✅ Python 小版本差异可接受（3.10.x 系列）
- ✅ 依赖清单清晰，可审计
- ✅ 可重复安装，便于升级

**缺点**：
- 需要在目标机器执行安装步骤（已封装在脚本中）

**适用场景**：生产环境路径不固定，需要灵活性

---

### 2.2 推荐方案：方式 B（pip download）

---

## 三、实施流程

### 3.1 制作阶段（有网络环境）

#### 步骤 1：准备环境

```bash
# 操作系统：CentOS 8 / Rocky Linux 8 / Ubuntu 20.04+
# Python 版本：3.10+

# 安装 Python 3.10（CentOS 8 示例）
dnf install python3.10 python3.10-pip python3.10-devel

# 安装系统依赖（某些 Python 包需要编译）
dnf install gcc postgresql-devel openldap-devel cyrus-sasl-devel
```

#### 步骤 2：创建虚拟环境并安装

```bash
# 创建工作目录
mkdir -p ~/superset-build
cd ~/superset-build

# 创建虚拟环境
python3.10 -m venv venv
source venv/bin/activate

# 安装 Superset 及依赖
pip install --upgrade pip setuptools wheel

pip install apache-superset==6.0.0
pip install psycopg2-binary      # PostgreSQL 驱动
pip install redis                 # Redis 驱动
pip install python-ldap           # LDAP 支持
pip install gunicorn              # 生产服务器
pip install celery[redis]         # 异步任务队列
pip install clickhouse-connect    # ClickHouse 连接（如果需要）

# 导出依赖清单
pip freeze > requirements.txt
```

#### 步骤 3：下载离线包

```bash
# 创建离线包目录
mkdir -p packages

# 下载所有依赖的 wheel 包
pip download -r requirements.txt -d packages/

# 查看下载的包
ls -lh packages/
# 大约 200-300 个包，总大小约 300-500MB
```

#### 步骤 4：准备配置文件

```bash
# 创建目录结构
mkdir -p config scripts systemd

# 复制配置文件（从您的项目）
cp /path/to/superset_config.py config/
cp /path/to/.env config/

# 创建 Gunicorn 配置
cat > config/gunicorn_config.py << 'EOF'
# Gunicorn 配置文件
bind = "0.0.0.0:8088"
workers = 4
worker_class = "gthread"
threads = 2
timeout = 120
keepalive = 5
errorlog = "/var/log/superset/gunicorn-error.log"
accesslog = "/var/log/superset/gunicorn-access.log"
loglevel = "info"
EOF

# 创建 Celery 配置
cat > config/celery_config.py << 'EOF'
# Celery 配置（从 superset_config.py 中提取）
broker_url = "redis://localhost:6379/1"
result_backend = "redis://localhost:6379/2"
imports = ("superset.sql_lab",)
result_expires = 3600
EOF
```

#### 步骤 5：创建安装脚本

```bash
# install.sh - 自动化安装脚本
# start-web.sh - 启动 Web 服务
# start-worker.sh - 启动 Celery Worker
# stop.sh - 停止服务
# init-superset.sh - 初始化数据库
```

#### 步骤 6：打包

```bash
# 创建最终的离线包
tar -czf superset-offline.tar.gz \
    packages/ \
    requirements.txt \
    config/ \
    scripts/ \
    systemd/ \
    docs/

# 查看包大小
ls -lh superset-offline.tar.gz
# 约 400-600MB
```

---

### 3.2 部署阶段（生产环境）

#### 前置条件

```bash
# 1. 操作系统要求
# CentOS 8 / Rocky Linux 8 / Ubuntu 20.04+ / Debian 11+

# 2. 安装 Python 3.10+
# CentOS 8
dnf install python3.10 python3.10-pip python3.10-devel

# Ubuntu 20.04
apt install python3.10 python3.10-venv python3.10-dev

# 3. 安装系统依赖（编译 Python 包需要）
# CentOS 8
dnf install gcc postgresql-devel openldap-devel cyrus-sasl-devel

# Ubuntu
apt install gcc libpq-dev libldap2-dev libsasl2-dev

# 4. 确保 PostgreSQL 和 Redis 已安装并可访问
```

#### 安装步骤

```bash
# 1. 传输离线包到生产服务器
scp superset-offline.tar.gz user@prod-server:/tmp/

# 2. 登录生产服务器
ssh user@prod-server

# 3. 解压到目标目录
mkdir -p /opt/superset
tar -xzf /tmp/superset-offline.tar.gz -C /opt/superset/
cd /opt/superset

# 4. 运行安装脚本
bash install.sh

# 安装脚本会执行：
# - 检查系统依赖
# - 创建 Python 虚拟环境
# - 从本地包安装依赖
# - 创建必要的目录
# - 初始化配置文件
# - 创建系统服务（可选）

# 5. 配置连接信息
# 编辑 config/superset_config.py，修改：
# - SQLALCHEMY_DATABASE_URI（PostgreSQL 连接）
# - Redis 连接地址
# - LDAP 连接地址（如果使用）
# - SECRET_KEY

# 6. 初始化数据库
bash scripts/init-superset.sh

# 7. 启动服务
bash scripts/start-web.sh

# 或使用 systemd 服务
systemctl start superset-web
systemctl enable superset-web
```

---

## 四、目录结构设计

### 4.1 离线包结构

```
superset-offline.tar.gz
│
├── packages/                      # Python wheel 包（约 300-500MB）
│   ├── apache_superset-6.0.0-py3-none-any.whl
│   ├── psycopg2_binary-2.9.9-cp310-linux_x86_64.whl
│   ├── redis-5.0.0-py3-none-any.whl
│   └── ... (约 200-300 个包)
│
├── requirements.txt               # 依赖清单
│   # 示例内容：
│   # apache-superset==6.0.0
│   # psycopg2-binary==2.9.9
│   # redis==5.0.0
│   # ...
│
├── config/                        # 配置文件模板
│   ├── superset_config.py         # Superset 主配置
│   ├── gunicorn_config.py         # Gunicorn 配置
│   ├── celery_config.py           # Celery 配置
│   └── .env                       # 环境变量模板
│
├── scripts/                       # 管理脚本
│   ├── install.sh                 # 一键安装
│   ├── init-superset.sh           # 初始化数据库
│   ├── start-web.sh               # 启动 Web 服务
│   ├── start-worker.sh            # 启动 Celery Worker
│   ├── stop.sh                    # 停止服务
│   ├── healthcheck.sh             # 健康检查
│   └── upgrade.sh                 # 升级脚本
│
├── systemd/                       # 系统服务配置
│   ├── superset-web.service       # Web 服务
│   └── superset-worker.service    # Worker 服务
│
└── docs/                          # 文档
    ├── INSTALL.md                 # 安装指南
    ├── CONFIGURATION.md           # 配置说明
    └── TROUBLESHOOTING.md         # 故障排查
```

### 4.2 安装后目录结构

```
/opt/superset/
│
├── venv/                          # Python 虚拟环境
│   ├── bin/
│   │   ├── python3 -> python3.10
│   │   ├── pip
│   │   ├── gunicorn
│   │   ├── celery
│   │   └── superset
│   ├── lib/python3.10/site-packages/
│   └── ...
│
├── app/                           # 应用目录
│   ├── superset_config.py         # 配置文件
│   ├── gunicorn_config.py
│   ├── celery_config.py
│   ├── .env
│   └── superset_home/             # Superset 工作目录
│
├── logs/                          # 日志目录
│   ├── superset/
│   ├── gunicorn-error.log
│   ├── gunicorn-access.log
│   └── celery.log
│
├── data/                          # 数据目录
│   └── (SQLite 文件，如果使用)
│
├── scripts/                       # 管理脚本
└── packages/                      # 安装包（安装后可删除）
```

---

## 五、关键配置说明

### 5.1 数据库连接

修改 `superset_config.py`：

```python
# PostgreSQL 连接（修改为生产环境地址）
SQLALCHEMY_DATABASE_URI = "postgresql+psycopg2://用户名:密码@主机:端口/数据库名"

# 示例
SQLALCHEMY_DATABASE_URI = "postgresql+psycopg2://superset:password@192.168.1.100:5432/superset"
```

### 5.2 Redis 连接

```python
# 缓存配置
CACHE_CONFIG = {
    "CACHE_TYPE": "RedisCache",
    "CACHE_REDIS_URL": "redis://192.168.1.101:6379/2",
}

# Celery 配置
class CeleryConfig:
    broker_url = "redis://192.168.1.101:6379/1"
    result_backend = "redis://192.168.1.101:6379/2"
```

### 5.3 LDAP 配置（如果使用）

```python
AUTH_TYPE = AUTH_LDAP
AUTH_LDAP_SERVER = "ldap://192.168.1.102:389"
AUTH_LDAP_BIND_USER = "cn=admin,dc=example,dc=org"
AUTH_LDAP_BIND_PASSWORD = "your-password"
```

### 5.4 密钥配置

```python
# 必须修改为随机字符串
SECRET_KEY = "YOUR-RANDOM-SECRET-KEY-HERE"

# 生成方法
# python -c "import secrets; print(secrets.token_urlsafe(50))"
```

---

## 六、服务管理

### 6.1 systemd 服务配置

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

### 6.2 服务管理命令

```bash
# 安装服务
sudo cp systemd/*.service /etc/systemd/system/
sudo systemctl daemon-reload

# 启动服务
sudo systemctl start superset-web
sudo systemctl start superset-worker

# 开机自启
sudo systemctl enable superset-web
sudo systemctl enable superset-worker

# 查看状态
sudo systemctl status superset-web

# 查看日志
sudo journalctl -u superset-web -f
```

---

## 七、优缺点分析

### 7.1 优点

✅ **完全不依赖 Docker**：纯 Python 部署，无需容器环境  
✅ **离线安装**：所有依赖已下载，无需外网访问  
✅ **可迁移性**：requirements.txt 清晰记录依赖，便于审计和升级  
✅ **灵活性**：可安装到任意目录，适配不同生产环境  
✅ **标准化**：使用 systemd 管理，符合 Linux 运维规范  
✅ **轻量级**：相比容器化，资源占用更少

### 7.2 缺点与解决方案

❌ **系统依赖**：需要手动安装 PostgreSQL/LDAP 客户端库  
✅ 解决：在文档中明确列出，安装脚本检查提示

❌ **Python 版本要求**：需要 Python 3.10+  
✅ 解决：支持主流 Linux 发行版的 Python 版本

❌ **编译依赖**：某些包需要 gcc 编译  
✅ 解决：提供 wheel 包（预编译），减少编译需求

❌ **升级复杂**：需要重新打包  
✅ 解决：提供 upgrade.sh 脚本，简化升级流程

---

## 八、与 Docker 方案对比

| 维度 | Docker 方案 | 离线包方案 |
|------|------------|-----------|
| **环境隔离** | 完全隔离 | 部分隔离（虚拟环境） |
| **依赖管理** | 镜像内包含 | wheel 包 + 系统库 |
| **安装复杂度** | 简单（docker run） | 中等（需安装 Python） |
| **资源占用** | 较高（容器开销） | 较低（原生运行） |
| **可移植性** | 极好 | 好（依赖 Python 版本） |
| **升级难度** | 简单（换镜像） | 中等（重新打包） |
| **运维门槛** | 需要 Docker 知识 | 标准 Linux 运维 |
| **适用场景** | 云原生环境 | 传统生产环境 |

---

## 九、风险与应对

### 9.1 潜在风险

| 风险 | 影响 | 应对措施 |
|------|------|---------|
| Python 版本不匹配 | 安装失败 | 文档明确版本要求，安装脚本检查 |
| 系统库缺失 | 某些包编译失败 | 提供依赖列表，脚本自动检查 |
| 路径权限问题 | 服务无法启动 | 使用 systemd 用户配置 |
| 安全漏洞 | 依赖包有 CVE | 定期更新 requirements.txt |
| 数据库连接失败 | 无法使用 | 配置检查脚本 |

### 9.2 回滚方案

```bash
# 如果安装失败，可以快速回滚
systemctl stop superset-web
rm -rf /opt/superset/venv
# 重新解压安装
```

---

## 十、实施建议

### 10.1 测试流程

```
1. 在测试环境完整走一遍流程
   ↓
2. 验证所有功能（登录、查询、缓存）
   ↓
3. 压力测试（并发访问）
   ↓
4. 生产环境灰度部署（先部署一台）
   ↓
5. 观察稳定性，逐步扩容
```

### 10.2 交付物清单

```
□ superset-offline.tar.gz（离线包）
□ INSTALL.md（安装文档）
□ CONFIGURATION.md（配置文档）
□ TROUBLESHOOTING.md（故障排查）
□ test-report.md（测试报告）
```

---

## 十一、下一步

**请您审核此方案，确认后我将生成：**

1. ✅ 完整的安装脚本（install.sh 等）
2. ✅ 配置文件模板（superset_config.py 等）
3. ✅ systemd 服务配置
4. ✅ 详细的部署文档

**需要您确认的信息：**

1. 目标生产环境的操作系统？（CentOS 8 / Rocky Linux / Ubuntu？）
2. Python 版本偏好？（3.10 还是 3.11？）
3. 是否需要 LDAP 支持？（影响依赖包数量）
4. 安装路径？（建议 `/opt/superset`）

---

## 附录：参考资源

- Superset 官方文档：https://superset.apache.org/docs/installation/installing-superset-from-scratch
- Python 虚拟环境：https://docs.python.org/3/library/venv.html
- pip 离线安装：https://pip.pypa.io/en/stable/user_guide/#installing-from-local-packages
