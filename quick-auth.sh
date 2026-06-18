#!/bin/bash
# ============================================================
# quick-auth.sh - LDAP + Superset 快速授权脚本
# 同时操作 LDAP（创建用户/组）和 Superset（创建角色/配置）
# ============================================================
set -e

# ---------- 颜色 ----------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; }
step()  { echo -e "\n${CYAN}══════════════════════════════════════════════════${NC}"; echo -e "${CYAN}  $*${NC}"; echo -e "${CYAN}══════════════════════════════════════════════════${NC}"; }

# ---------- 加载环境变量 ----------
ENV_FILE="$(cd "$(dirname "$0")" && pwd)/.env"
if [[ -f "$ENV_FILE" ]]; then
    # 只提取需要的变量
    LDAP_ADMIN_PASSWORD=$(grep -E "^LDAP_ADMIN_PASSWORD=" "$ENV_FILE" | sed 's/^LDAP_ADMIN_PASSWORD=//')
fi

# LDAP 管理员密码（如果 .env 和命令行都没提供则用默认）
LDAP_ADMIN_PASSWORD="${LDAP_ADMIN_PASSWORD:-admin}"

# ---------- 默认值 ----------
DEPT_CODE=""
DEPT_NAME=""
LDAP_GROUP=""

# ---------- 参数解析 ----------
usage() {
    cat <<EOF
用法: $0 [选项]

必要参数:
  --username USERNAME      登录名（可以是邮箱格式）
  --password PASSWORD      密码
  --first-name FIRST_NAME  名
  --last-name LAST_NAME    姓
  --email EMAIL            邮箱
  --role ROLE              Superset 角色名（如 SH_Viewer / HR Admin）

可选参数:
  --ldap-group GROUP       LDAP 组名（默认等于 ROLE）
  --dept-code CODE         部门编码（如 SH / HR / MKT）
  --dept-name NAME         部门名称（留空自动用 DEPT_CODE）

示例:
  $0 --username alice --password alice123 --first-name Alice \\
     --last-name Wang --email alice@example.org --role SH_Viewer

  $0 --username bob@example.org --password bob123 --first-name Bob \\
     --last-name Li --email bob@example.org --dept-code HR \\
     --role "HR Admin" --ldap-group HR
EOF
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --username)    USERNAME="$2";     shift 2 ;;
        --password)    PASSWORD="$2";     shift 2 ;;
        --first-name)  FIRST_NAME="$2";   shift 2 ;;
        --last-name)   LAST_NAME="$2";    shift 2 ;;
        --email)       EMAIL="$2";        shift 2 ;;
        --role)        TARGET_ROLE="$2";  shift 2 ;;
        --ldap-group)  LDAP_GROUP="$2";   shift 2 ;;
        --dept-code)   DEPT_CODE="$2";    shift 2 ;;
        --dept-name)   DEPT_NAME="$2";    shift 2 ;;
        --help)        usage ;;
        *) echo "未知参数: $1"; usage ;;
    esac
done

# ---------- 校验必要参数 ----------
MISSING=""
[[ -z "$USERNAME" ]]    && MISSING="$MISSING --username"
[[ -z "$PASSWORD" ]]    && MISSING="$MISSING --password"
[[ -z "$FIRST_NAME" ]]  && MISSING="$MISSING --first-name"
[[ -z "$LAST_NAME" ]]   && MISSING="$MISSING --last-name"
[[ -z "$EMAIL" ]]       && MISSING="$MISSING --email"
[[ -z "$TARGET_ROLE" ]] && MISSING="$MISSING --role"
if [[ -n "$MISSING" ]]; then
    error "缺少必要参数:$MISSING"; echo; usage
fi

# ---------- 推导辅助变量 ----------
# 用户名含 @ 时取 @ 前部分作为 LDAP uid
USER_UID=$(echo "$USERNAME" | sed 's/@.*//')

# LDAP 组名：未指定则从 TARGET_ROLE 推导（去空格）
if [[ -z "$LDAP_GROUP" ]]; then
    LDAP_GROUP=$(echo "$TARGET_ROLE" | tr -d ' ')
fi

# 部门名称
[[ -z "$DEPT_NAME" ]] && DEPT_NAME="$DEPT_CODE"

# 项目目录
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

info "用户: $USER_UID ($FIRST_NAME $LAST_NAME)"
info "角色: $TARGET_ROLE → LDAP组: $LDAP_GROUP"
[[ -n "$DEPT_CODE" ]] && info "部门: $DEPT_CODE ($DEPT_NAME)"
echo ""

# ============================================================
# Step 1: LDAP 创建用户
# ============================================================
step "Step 1/5: LDAP 创建用户"

# 检查用户是否已存在
USER_EXISTS=$(docker compose exec -T ldap ldapsearch -x -H ldap://localhost:389 \
    -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w "$LDAP_ADMIN_PASSWORD" \
    "(uid=$USER_UID)" dn 2>/dev/null | grep -c "^dn:" || true)

if [[ "$USER_EXISTS" -gt 0 ]]; then
    warn "用户 $USER_UID 已存在，跳过创建"
else
    # 生成 SSHA 密码哈希
    HASH=$(docker compose exec -T ldap slappasswd -s "$PASSWORD" 2>/dev/null | tr -d '\r')
    info "密码哈希已生成"

    # 构建 LDIF
    LDIF=$(mktemp)
    cat > "$LDIF" <<LDIFEOF
dn: uid=$USER_UID,ou=people,dc=example,dc=org
objectClass: inetOrgPerson
uid: $USER_UID
cn: $FIRST_NAME $LAST_NAME
sn: $LAST_NAME
givenName: $FIRST_NAME
mail: $EMAIL
userPassword: $HASH
LDIFEOF

    if [[ -n "$DEPT_CODE" ]]; then
        echo "departmentNumber: $DEPT_CODE" >> "$LDIF"
        echo "description: $DEPT_NAME" >> "$LDIF"
    fi

    # 导入 LDAP
    cat "$LDIF" | docker compose exec -T ldap ldapadd -x -H ldap://localhost:389 \
        -D "cn=admin,dc=example,dc=org" -w "$LDAP_ADMIN_PASSWORD" 2>&1 | head -5 || {
        warn "LDAP 用户创建可能失败，继续后续步骤"
    }

    rm -f "$LDIF"
    info "用户 $USER_UID 已创建"
fi

# ============================================================
# Step 2: LDAP 创建组 + 加入用户
# ============================================================
step "Step 2/5: LDAP 组管理"

# 检查组是否已存在
GROUP_EXISTS=$(docker compose exec -T ldap ldapsearch -x -H ldap://localhost:389 \
    -b "dc=example,dc=org" -D "cn=admin,dc=example,dc=org" -w "$LDAP_ADMIN_PASSWORD" \
    "(cn=$LDAP_GROUP)" dn 2>/dev/null | grep -c "^dn:" || true)

if [[ "$GROUP_EXISTS" -eq 0 ]]; then
    # 创建组
    GROUP_LDIF=$(mktemp)
    cat > "$GROUP_LDIF" <<LDIFEOF
dn: cn=$LDAP_GROUP,ou=groups,dc=example,dc=org
objectClass: groupOfUniqueNames
cn: $LDAP_GROUP
uniqueMember: uid=$USER_UID,ou=people,dc=example,dc=org
description: Auto-created by quick-auth.sh for role $TARGET_ROLE
LDIFEOF

    cat "$GROUP_LDIF" | docker compose exec -T ldap ldapadd -x -H ldap://localhost:389 \
        -D "cn=admin,dc=example,dc=org" -w "$LDAP_ADMIN_PASSWORD" 2>&1 | head -5 || {
        warn "LDAP 组创建可能失败，继续后续步骤"
    }
    rm -f "$GROUP_LDIF"
    info "LDAP 组 $LDAP_GROUP 已创建"
else
    info "LDAP 组 $LDAP_GROUP 已存在"
fi

# 将用户加入组（幂等操作）
ADD_LDIF=$(mktemp)
cat > "$ADD_LDIF" <<LDIFEOF
dn: cn=$LDAP_GROUP,ou=groups,dc=example,dc=org
changetype: modify
add: uniqueMember
uniqueMember: uid=$USER_UID,ou=people,dc=example,dc=org
LDIFEOF

cat "$ADD_LDIF" | docker compose exec -T ldap ldapmodify -x -H ldap://localhost:389 \
    -D "cn=admin,dc=example,dc=org" -w "$LDAP_ADMIN_PASSWORD" 2>&1 | head -3 || true
rm -f "$ADD_LDIF"

info "用户 $USER_UID 已加入组 $LDAP_GROUP"

# ============================================================
# Step 3: Superset 创建角色（克隆 Gamma 权限）
# ============================================================
step "Step 3/5: Superset 创建角色"

# 复制 Python 脚本到容器内执行
docker compose cp "quick-auth-helper.py" "superset:/tmp/quick-auth-helper.py"
ROLE_RESULT=$(docker compose exec -T superset sh -c "
    PYTHONPATH=/app/pythonpath \
    SUPERSET_CONFIG_PATH=/app/pythonpath/superset_config.py \
    TARGET_ROLE='$TARGET_ROLE' \
    python3 /tmp/quick-auth-helper.py" 2>&1 | grep -E "^(EXISTS:|CREATED:|ERROR:)" | tail -1)

if echo "$ROLE_RESULT" | grep -q "^CREATED:"; then
    ROLE_ID=$(echo "$ROLE_RESULT" | sed 's/^CREATED://')
    info "Superset 角色 '$TARGET_ROLE' (ID=$ROLE_ID) 已创建（权限从 Gamma 克隆）"
elif echo "$ROLE_RESULT" | grep -q "^EXISTS:"; then
    ROLE_ID=$(echo "$ROLE_RESULT" | sed 's/^EXISTS://')
    info "Superset 角色 '$TARGET_ROLE' (ID=$ROLE_ID) 已存在，跳过创建"
else
    warn "角色创建失败: $ROLE_RESULT，可稍后手动创建"
fi

# ============================================================
# Step 4: 更新 superset_config.py
# ============================================================
step "Step 4/5: 更新 superset_config.py"

CONFIG_FILE="$PROJECT_DIR/superset_config.py"
# 检查映射是否已存在
if grep -q "\"$LDAP_GROUP\"" "$CONFIG_FILE" 2>/dev/null; then
    info "AUTH_ROLES_MAPPING 中已有 $LDAP_GROUP 映射，跳过"
else
    # 在 AUTH_ROLES_MAPPING 的 } 前插入新条目
    # 找到最后一个 } 前插入
    if grep -q "AUTH_ROLES_MAPPING\s*=" "$CONFIG_FILE"; then
        # 用 sed 在最后一个 } 前插入
        sed -i "/^AUTH_ROLES_MAPPING\s*=/,/^}/ {
            /^[[:space:]]*\}/i\    \"$LDAP_GROUP\": [\"$TARGET_ROLE\"],
        }" "$CONFIG_FILE"
        info "已添加映射: \"$LDAP_GROUP\": [\"$TARGET_ROLE\"]"
    else
        warn "找不到 AUTH_ROLES_MAPPING，请手动添加到 $CONFIG_FILE"
    fi
fi

# ============================================================
# Step 5: 重启 Superset
# ============================================================
step "Step 5/5: 重启 Superset"

info "重启 superset 服务..."
docker compose restart superset 2>&1 | tail -1
sleep 3

# ============================================================
# 完成
# ============================================================
echo ""
info "${GREEN}========================================${NC}"
info "${GREEN}  授权完成!${NC}"
info "${GREEN}========================================${NC}"
echo ""
echo "  登录名:    $USER_UID"
echo "  密码:      $PASSWORD"
echo "  姓名:      $FIRST_NAME $LAST_NAME"
echo "  邮箱:      $EMAIL"
echo "  部门:      $DEPT_NAME"
[[ -n "$DEPT_CODE" ]] && echo "  部门编码:  $DEPT_CODE"
echo "  Superset角色: $TARGET_ROLE"
echo "  LDAP组:       $LDAP_GROUP"
echo ""
info "用户可使用 LDAP 账号登录 http://localhost:8088"
echo ""
