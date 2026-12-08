#!/usr/bin/env bash
# 容器体检脚本 —— 在飞牛宿主上执行（不是容器内）
# 用法: ./verify.sh [容器名]
set -uo pipefail

C="${1:-pi}"
fail=0

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '  \033[32mOK\033[0m   %s\n' "$*"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$*"; fail=1; }

say "1. 容器状态"
if docker inspect -f '{{.State.Running}}' "$C" 2>/dev/null | grep -q true; then
  ok "running"
else
  bad "容器 $C 未运行"; echo; exit 1
fi

say "2. pi 版本（需 >= 0.80.5）"
ver=$(docker exec "$C" pi --version 2>/dev/null | tail -1 | tr -d 'v ')
if [[ -z "$ver" ]]; then
  bad "pi --version 无输出"
elif [[ "$(printf '%s\n%s\n' "0.80.5" "$ver" | sort -V | head -1)" == "0.80.5" ]]; then
  ok "pi $ver"
else
  bad "pi $ver 太旧（缺 agent_settled / get_entries）"
fi

say "3. 模型连通性"
out=$(docker exec "$C" pi -p "Reply with exactly: PI_SMOKE_OK" 2>&1 | tail -3)
if grep -q "PI_SMOKE_OK" <<<"$out"; then
  ok "模型可用"
else
  bad "模型不通"; printf '      输出: %s\n' "$(tr '\n' ' ' <<<"$out" | cut -c1-200)"
fi

say "4. pi 工具后端（rg / fd）"
if docker exec "$C" sh -c 'command -v rg >/dev/null'; then ok "ripgrep 在"; else bad "ripgrep 缺失（grep 工具会退化）"; fi
if docker exec "$C" sh -c 'command -v fd >/dev/null || command -v fdfind >/dev/null'; then ok "fd 在"; else bad "fd 缺失（find 工具首次调用会去 GitHub 下二进制）"; fi

say "5. sudo（后期装 Android SDK 要用）"
if docker exec "$C" sudo -n true 2>/dev/null; then
  ok "pi 用户可无密码 sudo"
else
  bad "sudo 不可用；后期只能在镜像里装工具链"
fi

say "6. /workspace 可写"
if docker exec "$C" sh -c 'touch /workspace/.rwtest 2>/dev/null && rm -f /workspace/.rwtest'; then
  ok "/workspace 可写"
else
  bad "/workspace 不可写或未挂载"
fi

say "7. 端口暴露（必须为空）"
ports=$(docker port "$C" 2>/dev/null)
if [[ -z "$ports" ]]; then
  ok "未发布任何端口"
else
  bad "有端口发布到宿主，违反隔离约定"; sed 's/^/      /' <<<"$ports"
fi

say "8. docker.sock（必须没有）"
if docker inspect -f '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' "$C" 2>/dev/null | grep -q docker.sock; then
  bad "挂载了 docker.sock，等于交出宿主控制权"
else
  ok "未挂载 docker.sock"
fi

say "9. pi 凭据目录"
if docker exec "$C" test -d /home/pi/.pi; then
  ok "/home/pi/.pi 存在"
  docker exec "$C" sh -c 'ls -1 /home/pi/.pi 2>/dev/null' | sed 's/^/      /'
else
  bad "/home/pi/.pi 不存在（会话无法持久化）"
fi

say "10. Android SDK 卷（可选，现在应为空）"
if docker exec "$C" test -d /opt/android-sdk; then
  n=$(docker exec "$C" sh -c 'ls -A /opt/android-sdk 2>/dev/null | wc -l')
  ok "/opt/android-sdk 存在（当前 $n 项）"
else
  bad "/opt/android-sdk 不存在（后期无法安装）"
fi

echo
if [[ $fail -eq 0 ]]; then
  printf '\033[32m全部通过。\033[0m 下一步：定通道 a(RPC) / b(MCP)。\n'
else
  printf '\033[31m有项目失败，先修再谈接 Hermes。\033[0m\n'
fi
exit $fail
