#!/bin/bash
# clear-rls-cache.sh — 修改 RLS 映射表后，清除 Superset Dashboard 缓存
# 适用环境: Docker Compose
# ============================================================

echo ">>> 清除 Superset 数据缓存..."
docker compose exec redis redis-cli --scan --pattern "superset_data_*" 2>/dev/null | while read key; do
    docker compose exec redis redis-cli DEL "$key" > /dev/null 2>&1
done

docker compose exec redis redis-cli --scan --pattern "superset_meta_*" 2>/dev/null | while read key; do
    docker compose exec redis redis-cli DEL "$key" > /dev/null 2>&1
done

echo ">>> 缓存清除完成！"
echo ""
echo "提示: 修改 RLS 映射表后执行此脚本，dashboard 将立即使用最新规则。"
