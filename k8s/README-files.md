# K8s 部署文件说明

## 文件清单

```
k8s/
├── 00-namespace.yaml           # 命名空间
├── 01-configmap.yaml           # 配置文件 + 环境变量
├── 02-secret.yaml              # 密码与密钥
├── 03-postgres.yaml            # PostgreSQL 16
├── 04-redis.yaml               # Redis 7
├── 05-superset-init-job.yaml   # 一次性初始化
├── 06-superset-web.yaml        # Web 服务（2 副本）
├── 07-superset-worker.yaml     # Celery Worker
├── 08-superset-ingress.yaml    # 外部入口
└── deploy.sh                   # 一键部署脚本
```

---

## 00-namespace.yaml

```yaml
kind: Namespace
metadata:
  name: superset
```

所有资源统一部署在 `superset` 命名空间下。部署前需要先应用此文件。

---

## 01-configmap.yaml

包含两大部分：

### superset_config.py

内嵌了完整的 Superset 配置文件，包括：
- 自定义 `SecurityManager`（LDAP DN → CN 提取 + 角色去重）
- LDAP 认证配置（通过环境变量引用外部 MS LDAP）
- 缓存配置（Redis）
- Celery 配置
- **自定义 RLS 过滤**：`rls_filter`、`rls_cache_key`、`_rls_query_mapping`
- `JINJA_CONTEXT_ADDONS` 注册模板函数

挂载路径：`/app/pythonpath/superset_config.py`

### 环境变量（非敏感）

| 变量 | 说明 |
|------|------|
| `SUPERSET_CONFIG_PATH` | 配置路径 |
| `PYTHONPATH` | Python 搜索路径 |
| `RLS_MAPPING_TABLES` | RLS 映射表名列表（逗号分隔） |

---

## 02-secret.yaml

敏感信息，`stringData` 形式存储。包含：

| 字段 | 说明 | 默认值 |
|------|------|--------|
| `POSTGRES_DB` | 数据库名 | superset |
| `POSTGRES_USER` | 数据库用户 | superset |
| `POSTGRES_PASSWORD` | 数据库密码 | superset |
| `SUPERSET_SECRET_KEY` | Session 密钥 | 改！ |
| `SUPERSET_ADMIN_USERNAME` | 管理员用户名 | admin |
| `SUPERSET_ADMIN_PASSWORD` | 管理员密码 | admin |
| `SUPERSET_ADMIN_EMAIL` | 管理员邮箱 | admin@example.org |
| `RLS_CLICKHOUSE_USER` | ClickHouse 连接用户 | default |
| `RLS_CLICKHOUSE_PASSWORD` | ClickHouse 连接密码 | 空 |

---

## 03-postgres.yaml

**StatefulSet + Service**

- 镜像：`postgres:16`
- 存储：10Gi PVC
- 端口：5432
- 健康检查：`pg_isready`
- 服务名：`superset-postgres`

其他服务通过服务名 `superset-postgres:5432` 访问。

---

## 04-redis.yaml

**StatefulSet + Service**

- 镜像：`redis:7`
- 存储：5Gi PVC
- 端口：6379
- 持久化：appendonly
- 服务名：`superset-redis`

---

## 05-superset-init-job.yaml

**Job（一次性）**

执行步骤：
1. `superset db upgrade` — 创建/升级数据库表
2. `superset init` — 初始化角色与权限
3. `superset fab create-admin` — 创建管理员

`ttlSecondsAfterFinished: 120` — 完成后 2 分钟自动清理。

---

## 06-superset-web.yaml

**Deployment × 2 副本 + Service**

- 镜像：`your_dockerhub_id/superset-custom:6.0.0`
- 端口：8088
- 启动命令：gunicorn
- initContainer：等待 PostgreSQL 就绪
- 健康检查：`/health` HTTP
- 资源限制：request 1Gi/500m，limit 4Gi/2

注意：需要先把 `your_dockerhub_id` 替换为实际的 Docker Hub 用户名，构建镜像并推送。

---

## 07-superset-worker.yaml

**Deployment × 1 副本**

- 镜像：`your_dockerhub_id/superset-custom:6.0.0`
- 启动命令：celery worker
- 资源限制：request 512Mi/250m，limit 2Gi/1

---

## 08-superset-ingress.yaml

**Ingress**

- 使用 nginx ingress class
- 域名：`superset.your-domain.com`（需替换）
- 注解：`proxy-body-size: 100m` / `proxy-read-timeout: 300`

---

## deploy.sh

一键部署脚本，按依赖顺序执行：

1. 创建命名空间
2. 创建 ConfigMap + Secret
3. 部署 PostgreSQL + Redis，等待就绪
4. 运行 Init Job，等待完成
5. 部署 Web + Worker，等待就绪
6. 部署 Ingress
