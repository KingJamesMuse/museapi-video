#!/usr/bin/env bash
# MuseAPI-Video · 服务器部署脚本
# 在服务器 /opt/museapi-video 下跑：bash deploy.sh（或 chmod +x deploy.sh 后 ./deploy.sh）
# 流程（照 Nexus Hub update.sh 的 Docker 段写法）：
#   1. 检查 docker / compose、.env（缺失则从 .env.example 复制并现场生成随机密钥）
#   2. 构建前把当前镜像打 prev 标签（回滚点）
#   3. 构建、滚动重建（旧容器在构建期间继续服务）
#   4. 60 秒健康检查（平台 /api/health + 上游 /healthz），失败自动回滚 prev 并退出 1
#   5. 成功后清理悬空镜像
# 不会动 Nexus Hub / MySQL / 水印工坊 / nginx 主配置，不停任何现有服务。
# 不会在这里写任何服务器地址、SSH 账号、密码或 token；密钥只在服务器本机 .env 里生成。

set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$BASE_DIR"

echo "==> 部署目录：$BASE_DIR"

# ---------- 0. 前置检查 ----------
command -v docker >/dev/null 2>&1 || { echo "!! 未找到 docker，先装 Docker 29.8.2 + Compose v5.5.1" >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "!! docker compose 插件不可用" >&2; exit 1; }
command -v openssl >/dev/null 2>&1 || { echo "!! 未找到 openssl（用于生成随机密钥）" >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "!! 未找到 curl（用于健康检查）" >&2; exit 1; }

# 仓库：首次部署需要，之后 deploy.sh 不自动拉取新代码（升级另走 git pull + 再跑本脚本）
if [ ! -d "$BASE_DIR/repo/.git" ]; then
  echo "==> 首次部署：克隆仓库到 $BASE_DIR/repo"
  git clone https://github.com/LIUFelix2004/museAPI-video.git "$BASE_DIR/repo"
fi

# ---------- 1. .env：缺失则复制，空密钥现场生成 ----------
if [ ! -f "$BASE_DIR/.env" ]; then
  echo "==> 未找到 .env，从 .env.example 复制并生成随机密钥"
  cp "$BASE_DIR/.env.example" "$BASE_DIR/.env"
fi

fill_empty() { # fill_empty KEY VALUE：只有该行值为空时才填
  local key="$1" val="$2"
  if grep -q "^${key}=$" "$BASE_DIR/.env"; then
    # 值只含 hex / base64 安全字符时才用 sed；这里三个生成值均已控制字符集
    sed -i "s|^${key}=$|${key}=${val}|" "$BASE_DIR/.env"
  fi
}
fill_empty MUSE_SHARED_KEY "$(openssl rand -hex 32)"
fill_empty JWT_SECRET "$(openssl rand -hex 32)"
fill_empty ADMIN_PASSWORD "$(openssl rand -hex 12)"

# 拒绝默认值与空值（有人手填了公开默认值也拦下来）
check_secret() { # check_secret KEY
  local v
  v="$(grep "^$1=" "$BASE_DIR/.env" | cut -d= -f2- || true)"
  if [ -z "$v" ]; then echo "!! .env 里 $1 为空" >&2; exit 1; fi
  case "$v" in
    *admin123456*|*m2a_muse_studio_local_2026*|*change-this*|*dev-secret-change-me*)
      echo "!! .env 里 $1 还是公开默认值，请改掉再部署" >&2; exit 1;;
  esac
}
check_secret MUSE_SHARED_KEY
check_secret JWT_SECRET
check_secret ADMIN_PASSWORD
ADMIN_EMAIL="$(grep '^ADMIN_EMAIL=' "$BASE_DIR/.env" | cut -d= -f2-)"
echo "==> 管理员账号：${ADMIN_EMAIL}（密码已生成在 .env 里，只显示这一次部署提示，请立即记好）"
grep '^ADMIN_PASSWORD=' "$BASE_DIR/.env" | sed 's/^/    /'
echo "    注意：平台启动时还会把管理员密码打进容器日志，看完日志请勿外传。"

mkdir -p "$BASE_DIR/data/platform" "$BASE_DIR/data/upstream" "$BASE_DIR/data/profiles"

# ---------- 2. 校验 compose ----------
docker compose -f "$BASE_DIR/docker-compose.yml" config -q
echo "==> compose 配置校验通过"

# ---------- 3. 构建前打 prev 回滚标签 ----------
for img in museapi-video-platform museapi-video-upstream; do
  if docker image inspect "$img:latest" >/dev/null 2>&1; then
    docker tag "$img:latest" "$img:prev"
    echo "==> 已保留回滚点 $img:prev"
  fi
done

# ---------- 4. 构建 ----------
echo "==> 构建新镜像（基础镜像走 DaoCloud，npm/pip/apt 走国内镜像）"
docker compose -f "$BASE_DIR/docker-compose.yml" build --pull

# ---------- 5. 滚动重建 ----------
echo "==> 滚动重建容器（旧容器在构建期间继续服务）"
docker compose -f "$BASE_DIR/docker-compose.yml" up -d

# ---------- 6. 健康检查（60 秒：30 次 × 2 秒）----------
echo "==> 健康检查（http://127.0.0.1:8787/api/health 与 http://127.0.0.1:18610/healthz）"
HEALTHY=0
for _ in $(seq 1 30); do
  if curl -sf -o /dev/null http://127.0.0.1:8787/api/health \
    && curl -sf -o /dev/null http://127.0.0.1:18610/healthz; then
    HEALTHY=1
    break
  fi
  sleep 2
done

if [ "$HEALTHY" != "1" ]; then
  echo "!! 新容器健康检查失败，回滚到上一镜像" >&2
  for img in museapi-video-platform museapi-video-upstream; do
    if docker image inspect "$img:prev" >/dev/null 2>&1; then
      docker tag "$img:prev" "$img:latest"
    fi
  done
  docker compose -f "$BASE_DIR/docker-compose.yml" up -d --force-recreate
  echo "!! 已回滚。排错：docker compose -f $BASE_DIR/docker-compose.yml logs --tail=200 platform upstream" >&2
  exit 1
fi

echo "==> 容器健康，清理悬空镜像"
docker image prune -f >/dev/null 2>&1 || true

echo ""
echo "部署完成。"
echo "  平台入口（本机）：http://127.0.0.1:8787"
echo "  上游面板（本机调试用，不要对外暴露）：http://127.0.0.1:18610/admin"
echo "  下一步：进 /accounts 用一键绑定导小号（服务器没有桌面 Chrome，自动导入 CDP 方式不可用），"
echo "  再到 /create 测一条 9:16、5 秒的视频。详见 DEPLOY-README.md。"
