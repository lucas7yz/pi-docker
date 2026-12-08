# pi_docker — 容器里的 pi，给 Hermes 当"代码执行工"

目标拓扑：**Hermes（外面）→ pi（这个容器）→ 代码**。
Hermes 负责拆需求、写规格、验收；容器里的 pi 负责写代码和跑构建。

当前是**精简版**：只装 pi 和它需要的工具，不含 JDK / Android SDK。
需要时在容器里用 sudo 装（见"后期加 Android 工具链"）。

## 文件

| 文件 | 作用 |
|---|---|
| `Dockerfile` | node 24 + pi@1.6.0 + git/rg/fd/jq/curl + sudo，无 JDK |
| `docker-compose.yml` | 单容器、`pi-net`、三个卷、**不发布端口** |
| `verify.sh` | 10 项体检（宿主上执行） |
| `.env.example` | 复制成 `.env` 填 key 和 `PI_WORKDIR` |

## 搭建

```bash
cd /opt/data/projects/pi_docker
docker network create pi-net || true
cp .env.example .env && vi .env          # DEEPSEEK_API_KEY, PI_WORKDIR
docker compose up -d --build             # 首次 3-8 分钟
./verify.sh
```

`PI_WORKDIR` 指向要共享给 pi 的项目根目录，容器里固定挂在 **`/workspace`**。
两侧路径必须一致——pi 的 session 按 cwd 分组，路径不同会导致会话对不上。

## 体检项

1. 容器在跑
2. `pi --version` ≥ 0.80.5（`agent_settled` / `get_entries` 需要）
3. `pi -p "Reply with exactly: PI_SMOKE_OK"` 模型通
4. `rg` / `fd` 在（pi 的 grep / find 后端，缺了会去 GitHub 现下二进制）
5. `sudo -n true` 通过（后期装 SDK 要用）
6. `/workspace` 可写
7. **`docker port` 为空**（不允许发布端口）
8. **没有挂 docker.sock**
9. `/home/pi/.pi` 存在（凭据和 session）
10. `/opt/android-sdk` 存在（空目录，后期用）

## 通道（容器起来后再定）

**a. 裸 RPC（JSONL over TCP）**

```bash
docker exec -d pi sh -c \
  'socat TCP-LISTEN:8787,fork,reuseaddr EXEC:"cd /workspace && exec pi --mode rpc --no-session"'
```
一个连接 = 一个 pi 进程 = 一个会话。能看见每次工具调用。

**b. MCP over HTTP**（需另装 `uv` + `pi-mcp`）
```bash
docker exec -d pi sh -c 'uv run pi-mcp --transport streamable-http --host 0.0.0.0 --port 8000'
```

两者都只监听 `pi-net` 内部；**容器内 0.0.0.0 是安全的，只要不 `-p` 到宿主**。

## 后期加 Android 工具链（不需重建镜像）

```bash
docker exec -it pi bash
sudo apt-get update && sudo apt-get install -y openjdk-17-jdk-headless unzip
cd /opt/android-sdk
sudo curl -fsSLO https://dl.google.com/android/repository/commandlinetools-linux-<ver>_latest.zip
sudo unzip -q commandlinetools-linux-*.zip -d cmdline-tools
sudo mv cmdline-tools/cmdline-tools cmdline-tools/latest
sudo yes | cmdline-tools/latest/bin/sdkmanager --licenses
sudo cmdline-tools/latest/bin/sdkmanager "platform-tools" "platforms;android-35" "build-tools;35.0.0"
```
`ANDROID_HOME` 和 `PATH` 已在镜像里配好，装完即可用。
`/opt/android-sdk` 是卷，容器重建不丢；换机器需要重装（卷的固有代价）。

## 踩过的点

1. **包名**：`@earendil-works/pi-coding-agent`，旧名 `@mariozechner/...` 会拉到废弃包
2. **版本**：`< 0.80.5` 没有 `agent_settled` / `get_entries`，完成判定只能靠猜
3. **uid 冲突**：node 镜像自带 uid 1000 的 `node` 用户，Dockerfile 里先 `userdel` 再建 `pi`
4. **`docker exec` 的用户**：镜像 `USER pi`，exec 默认就是 pi；别用 `-u root` 混存凭据
5. **代理**：`docker pull` / 构建走的是 daemon 的代理配置（`/etc/systemd/system/docker.service.d/`），不是 shell 的 `http_proxy`
6. **镜像分发**：单机 build 就别推 registry；给别的机器用，`docker save` + `docker load` 最省事
7. **不要**给 `docker.sock`，**不要**发布端口——这是隔离的意义

## 契约（Hermes 侧依赖）

- 容器名 `pi`，在 `pi-net` 内按服务名访问
- 工作目录 `/workspace`，两侧同路径
- 非交互调用：`pi -p` / `pi --mode rpc`（pi 没有监听模式）
- 凭据在 `/home/pi/.pi`（`auth.json` / `models.json`），随 `pi-home` 卷持久化
- 后期装工具链走 `sudo`，不需要重建镜像
