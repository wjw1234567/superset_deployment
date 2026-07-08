#!/bin/bash
# ============================================================
# CentOS Superset 一键部署脚本（CI/CD 调用）
# 使用场景：CI/CD 将部署包上传到 CentOS 后执行此脚本
# ============================================================
set -e

DEPLOY_DIR="/opt/superset"
SUPERSET_USER="superset"

echo ">>> 1/8 创建系统用户..."
id -u "$SUPERSET_USER" &>/dev/null || sudo useradd -r -s /sbin/nologin "$SUPERSET_USER"

echo ">>> 2/8 创建目录..."
sudo mkdir -p "$DEPLOY_DIR"
sudo chown "$SUPERSET_USER:$SUPERSET_USER" "$DEPLOY_DIR"

echo ">>> 3/8 创建虚拟环境..."
/usr/local/bin/python3.11 -m venv "$DEPLOY_DIR/venv"
source "$DEPLOY_DIR/venv/bin/activate"
pip install --upgrade pip setuptools wheel

echo ">>> 4/8 离线安装 Superset..."
pip install --no-index --find-links "$DEPLOY_DIR/packages" apache-superset==6.0.0
pip install --no-index --find-links "$DEPLOY_DIR/packages" clickhouse-connect psycopg2-binary redis gunicorn gevent
pip install --no-index --find-links "$DEPLOY_DIR/packages" python-ldap

echo ">>> 5/8 配置..."
sudo mkdir -p /etc/superset
sudo cp "$DEPLOY_DIR/superset_config.py" /etc/superset/
sudo chown -R "$SUPERSET_USER:$SUPERSET_USER" /etc/superset
sudo chown -R "$SUPERSET_USER:$SUPERSET_USER" "$DEPLOY_DIR"

echo ">>> 6/8 安装 systemd 服务..."
sudo cp "$DEPLOY_DIR/superset-web.service" /etc/systemd/system/
sudo cp "$DEPLOY_DIR/superset-worker.service" /etc/systemd/system/
sudo systemctl daemon-reload

echo ">>> 7/8 初始化数据库..."
source "$DEPLOY_DIR/venv/bin/activate"
export SUPERSET_CONFIG_PATH=/etc/superset/superset_config.py
superset db upgrade
superset init

echo ">>> 8/8 启动服务..."
sudo systemctl enable superset-web superset-worker
sudo systemctl start superset-web superset-worker

echo ""
echo "============================================"
echo "  Superset 部署完成！"
echo "  访问 http://$(hostname -I | awk '{print $1}'):8088"
echo "============================================"
