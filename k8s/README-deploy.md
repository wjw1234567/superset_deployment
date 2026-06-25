# Superset K8s 部署教程

## 前置条件

| 组件 | 版本要求 |
|------|---------|
| Kubernetes 集群 | 1.24+ |
| kubectl | 已配置集群访问 |
| Docker | 已安装 |
| Docker Hub 账号 | 用于推送镜像 |
| Ingress Controller | nginx-ingress（如未安装可跳过 Ingress） |
| 外部服务 | MS LDAP、ClickHouse（需提前准备连接地址） |

---

## 第一步：修改配置

### 1.1 镜像地址

所有 `your_dockerhub_id` 替换为你的 Docker Hub 用户名，涉及文件：

- `06-superset-web.yaml`
- `07-superset-worker.yaml`
- `05-superset-init-job.yaml`

```yaml
image: your_dockerhub_id/superset-custom:6.0.0
# 改为
image: alice2024/superset-custom:6.0.0
```

### 1.2 Secret 密码与密钥

编辑 `02-secret.yaml`，**必改项**：

| 字段 | 说明 |
|------|------|
| `SUPERSET_SECRET_KEY` | 随机字符串，用 `openssl rand -base64 42` 生成 |
| `POSTGRES_PASSWORD` | 数据库密码 |
| `SUPERSET_ADMIN_PASSWORD` | 管理员密码 |
| `RLS_CLICKHOUSE_PASSWORD` | 如有 |

### 1.3 外部服务连接地址

ConfigMap 内的配置需要对接你的生产环境：

| 环境变量 | 说明 |
|----------|------|
| `LDAP_SERVER` | MS LDAP 地址 |
| `LDAP_SEARCH` | LDAP 搜索 base DN |
| `LDAP_BIND_USER` | LDAP 绑定 DN |
| `LDAP_BIND_PASSWORD` | LDAP 绑定密码 |
| `RLS_CLICKHOUSE_HOST` | ClickHouse 地址 |
| `RLS_CLICKHOUSE_PORT` | ClickHouse HTTP 端口（默认 8123） |
| `RLS_CLICKHOUSE_DATABASE` | RLS 映射表所在数据库 |

这些变量可以：

**方式 A** — 在 `01-configmap.yaml` 的 `data` 下加默认值：

```yaml
data:
  LDAP_SERVER: ldap://your-ldap-host:389
  RLS_CLICKHOUSE_HOST: your-clickhouse-host
```

**方式 B** — 在 `02-secret.yaml` 中加敏感值：
```yaml
stringData:
  LDAP_BIND_PASSWORD: your-ldap-password
  RLS_CLICKHOUSE_PASSWORD: your-ck-password
```

### 1.4 RLS 映射表

`01-configmap.yaml` 中配置：

```yaml
RLS_MAPPING_TABLES: "user_rls_map,user_rls_map_hr,user_rls_map_it"
```

新增部门时追加表名即可。

### 1.5 Ingress 域名

编辑 `08-superset-ingress.yaml`：

```yaml
host: superset.your-domain.com
# 改为
host: superset.company.com
```

---

## 第二步：构建并推送镜像

### 2.1 构建镜像

在项目目录执行：

```bash
docker compose build superset
```

### 2.2 打标签

```bash
docker tag superset-custom:6.0.0 你的用户名/superset-custom:6.0.0
```

### 2.3 推送到 Docker Hub

```bash
docker login
docker push 你的用户名/superset-custom:6.0.0
```

---

## 第三步：部署到 K8s

### 3.1 一键部署

```bash
cd k8s
bash deploy.sh
```

### 3.2 分步部署

```bash
# 1. 命名空间
kubectl apply -f k8s/00-namespace.yaml

# 2. 配置
kubectl apply -f k8s/01-configmap.yaml
kubectl apply -f k8s/02-secret.yaml

# 3. PostgreSQL + Redis
kubectl apply -f k8s/03-postgres.yaml
kubectl apply -f k8s/04-redis.yaml
kubectl wait --for=condition=ready pod -l app=superset-postgres -n superset --timeout=180s

# 4. 初始化
kubectl apply -f k8s/05-superset-init-job.yaml
kubectl wait --for=condition=complete job/superset-init -n superset --timeout=300s

# 5. Web + Worker
kubectl apply -f k8s/06-superset-web.yaml
kubectl apply -f k8s/07-superset-worker.yaml
kubectl wait --for=condition=ready pod -l app=superset-web -n superset --timeout=180s

# 6. Ingress
kubectl apply -f k8s/08-superset-ingress.yaml
```

### 3.3 验证部署

```bash
# 查看 Pod 状态
kubectl get pod -n superset

# 查看日志
kubectl logs -n superset -l app=superset-web

# 查看 Ingress
kubectl get ingress -n superset
```

所有 Pod 应为 `Running` 状态，Superset Web 健康检查通过后即可访问。

---

## 第四步：验证访问

### 4.1 DNS 解析

将 `08-superset-ingress.yaml` 中配置的域名解析到 K8s Ingress Controller 的 IP 地址。

### 4.2 访问 Superset

浏览器打开：`https://你的域名`

使用 LDAP 账号或本地管理员账号登录。

---

## 日常操作

### 查看状态

```bash
kubectl get all -n superset
```

### 查看日志

```bash
kubectl logs -n superset -l app=superset-web
kubectl logs -n superset -l app=superset-worker
kubectl logs -n superset job/superset-init
```

### 重启 Web

```bash
kubectl rollout restart deployment -n superset superset-web
```

### 扩缩容

```bash
# 扩到 3 个 Web 副本
kubectl scale deployment -n superset superset-web --replicas=3
```

### 修改配置

```bash
# 修改 ConfigMap 后重启 Pod
kubectl apply -f k8s/01-configmap.yaml
kubectl rollout restart deployment -n superset superset-web
kubectl rollout restart deployment -n superset superset-worker
```

### 升级版本

```bash
# 构建新镜像
docker compose build superset
docker tag superset-custom:6.0.0 你的用户名/superset-custom:6.0.0
docker push 你的用户名/superset-custom:6.0.0

# 更新 K8s 部署
kubectl set image deployment/superset-web -n superset \
  superset=你的用户名/superset-custom:6.0.0
kubectl rollout status deployment/superset-web -n superset
```

### 数据备份

```bash
# PostgreSQL 备份
kubectl exec -n superset deploy/superset-web -- \
  pg_dump -U superset -h superset-postgres superset > backup_$(date +%Y%m%d).sql
```

---

## 故障排查

### Init Job 失败

```bash
kubectl logs -n superset job/superset-init
```

常见原因：PostgreSQL 未就绪或连接信息配置错误。

### Web Pod 一直 CrashLoopBackOff

```bash
kubectl logs -n superset -l app=superset-web --tail=50
```

检查 `superset_config.py` 是否有语法错误。

### 无法连接到 LDAP

确认 `02-secret.yaml` 或 `01-configmap.yaml` 中的 LDAP 连接地址和凭据配置正确。

### Ingress 无法访问

```bash
kubectl describe ingress -n superset superset-ingress
```

确认域名解析指向 Ingress Controller 的 IP。
