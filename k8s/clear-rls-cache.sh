#!/bin/bash
# clear-rls-cache.sh — 修改 RLS 映射表后，清除 Superset Dashboard 缓存
# 适用环境: Kubernetes（k8s）
# 用法: kubectl config 已指向目标集群
# ============================================================
NAMESPACE="superset"

echo ">>> 获取 Redis Pod 名称..."
REDIS_POD=$(kubectl get pod -n "$NAMESPACE" -l app=superset-redis -o jsonpath="{.items[0].metadata.name}" 2>/dev/null)

if [ -z "$REDIS_POD" ]; then
    echo "❌ 找不到 Redis Pod，请确认命名空间: $NAMESPACE"
    exit 1
fi

echo ">>> 清除 Superset 数据缓存 (Pod: $REDIS_POD)..."
kubectl exec -n "$NAMESPACE" "$REDIS_POD" -- redis-cli --scan --pattern "superset_data_*" 2>/dev/null | while read key; do
    kubectl exec -n "$NAMESPACE" "$REDIS_POD" -- redis-cli DEL "$key" > /dev/null 2>&1
done

echo ">>> 清除 Superset 元数据缓存..."
kubectl exec -n "$NAMESPACE" "$REDIS_POD" -- redis-cli --scan --pattern "superset_meta_*" 2>/dev/null | while read key; do
    kubectl exec -n "$NAMESPACE" "$REDIS_POD" -- redis-cli DEL "$key" > /dev/null 2>&1
done

echo ">>> 缓存清除完成！"
echo ""
echo "提示: 修改 RLS 映射表后执行此脚本，dashboard 将立即使用最新规则。"
