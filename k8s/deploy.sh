#!/bin/bash
# Superset K8s 一键部署脚本
set -e

NAMESPACE="superset"

echo "============================================"
echo "  部署 Superset 到 Kubernetes"
echo "============================================"

# 1. 创建命名空间
echo ">>> 创建命名空间..."
kubectl apply -f 00-namespace.yaml

# 2. 创建配置
echo ">>> 创建 ConfigMap / Secret..."
kubectl apply -f 01-configmap.yaml
kubectl apply -f 02-secret.yaml

# 3. 部署 PostgreSQL + Redis
echo ">>> 部署 PostgreSQL + Redis..."
kubectl apply -f 03-postgres.yaml
kubectl apply -f 04-redis.yaml

# 等待 PostgreSQL 就绪
echo ">>> 等待 PostgreSQL 就绪..."
kubectl wait --for=condition=ready pod -l app=superset-postgres -n "$NAMESPACE" --timeout=180s

# 4. 运行初始化 Job
echo ">>> 运行 Superset 初始化 (Job)..."
kubectl apply -f 05-superset-init-job.yaml

# 等待 Job 完成
echo ">>> 等待初始化完成..."
kubectl wait --for=condition=complete job/superset-init -n "$NAMESPACE" --timeout=300s || {
    echo "⚠ 初始化 Job 可能失败，查看日志:"
    kubectl logs job/superset-init -n "$NAMESPACE"
}

# 5. 部署 Web + Worker
echo ">>> 部署 Superset Web + Worker..."
kubectl apply -f 06-superset-web.yaml
kubectl apply -f 07-superset-worker.yaml

# 等待 Web 就绪
echo ">>> 等待 Web 服务就绪..."
kubectl wait --for=condition=ready pod -l app=superset-web -n "$NAMESPACE" --timeout=180s

# 6. 部署 Ingress
echo ">>> 部署 Ingress..."
kubectl apply -f 08-superset-ingress.yaml

echo ""
echo "============================================"
echo "  部署完成!"
echo "============================================"
echo ""
echo "  访问地址: https://superset.your-domain.com"
echo ""
echo "  后续操作:"
echo "  1. 修改 08-superset-ingress.yaml 中的域名"
echo "  2. 修改 02-secret.yaml 中的 LDAP 连接信息"
echo "  3. 推送镜像:"
echo "     docker push your_dockerhub_id/superset-custom:6.0.0"
echo ""
