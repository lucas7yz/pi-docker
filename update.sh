#!/usr/bin/env bash
# 升级/重建 pi 镜像，失败自动回滚到上一个镜像。
#
# 用法:
#   ./update.sh                # 用 .env 里的 PI_VERSION 重建
#   ./update.sh --latest       # 先问 npm 拿最新版本号，再重建
#   ./update.sh --no-pull      # 不拉新基础镜像（纯改 pi 版本时用）
#
# 流程: 记录旧镜像 → build → 重建容器 → verify.sh → 失败则回滚并重启
set -uo pipefail
cd "$(dirname "$0")"

TAG=pi-sandbox:latest
PULL_FLAG="--pull"
WANT_LATEST=0

for a in "$@"; do
  case "$a" in
    --latest)  WANT_LATEST=1 ;;
    --no-pull) PULL_FLAG="" ;;
    *) echo "未知参数: $a" >&2; exit 2 ;;
  esac
done

if [[ -f .env ]]; then
  set -a; . ./.env; set +a
fi
PI_VERSION="${PI_VERSION:-1.6.0}"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok()  { printf '  \033[32mOK\033[0m   %s\n' "$*"; }
bad() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; }

# --- 0. 记录当前镜像，供回滚 ------------------------------------------------
PREV_ID=""
if docker image inspect "$TAG" >/dev/null 2>&1; then
  PREV_ID=$(docker image inspect -f '{{.Id}}' "$TAG")
  ok "当前镜像 $(docker image inspect -f '{{.Id}}' "$TAG" | cut -c8-19)"
else
  bad "没有现成的 $TAG，本次升级将无法回滚"
fi

# --- 1. 可选：向 npm 要最新版本号 -------------------------------------------
if [[ $WANT_LATEST -eq 1 ]]; then
  say "解析 pi 最新版本"
  NEWEST=$(npm view @earendil-works/pi-coding-agent version 2>/dev/null | tail -1)
  if [[ -z "$NEWEST" ]]; then
    bad "拿不到 npm 版本号（网络/代理？）；继续用 PI_VERSION=$PI_VERSION"
  else
    ok "npm 最新: $NEWEST (当前配置: $PI_VERSION)"
    PI_VERSION="$NEWEST"
  fi
fi

# --- 2. 构建 ---------------------------------------------------------------
say "构建 $TAG （PI_VERSION=$PI_VERSION）"
if ! docker build $PULL_FLAG \
      --build-arg "PI_VERSION=$PI_VERSION" \
      --build-arg "UID=${PI_UID:-1000}" \
      --build-arg "GID=${PI_GID:-1000}" \
      -t "$TAG" .; then
  bad "构建失败，镜像未变更"
  exit 1
fi
ok "构建完成"

# --- 3. 重建容器 -----------------------------------------------------------
say "重建容器"
if ! docker compose up -d --force-recreate; then
  bad "容器起不来"
  if [[ -n "$PREV_ID" ]]; then
    docker tag "$PREV_ID" "$TAG" && docker compose up -d --force-recreate
    bad "已回滚到上一个镜像"
  fi
  exit 1
fi

# --- 4. 体检 ---------------------------------------------------------------
say "体检"
if ./verify.sh; then
  DATED="pi-sandbox:$(date +%Y.%m.%d)"
  docker tag "$TAG" "$DATED"
  ok "保留版本标签 $DATED"
  printf '\n\033[32m升级成功。\033[0m pi %s\n' "$PI_VERSION"
  exit 0
fi

# --- 5. 回滚 ---------------------------------------------------------------
bad "体检未通过"
if [[ -z "$PREV_ID" ]]; then
  bad "没有可回滚的镜像，请人工处理"
  exit 1
fi
say "回滚"
docker tag "$PREV_ID" "$TAG"
docker compose up -d --force-recreate
bad "已回滚；镜像内容回到升级前，但 PI_VERSION 的配置仍是 $PI_VERSION，记得改回去"
exit 1
