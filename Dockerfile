# 精简版 pi 容器：只跑 pi，Android 工具链后期用 sudo 装进卷里。
#
# 设计要点
#   - 不含 JDK / Android SDK（需要时容器内 apt 装，见 README）
#   - 非 root 用户 `pi`，sudo NOPASSWD（容器即边界）
#   - 无 entrypoint：CMD 直接 sleep infinity，靠 docker exec 驱动
#   - 不监听任何端口；RPC 通道后面用 socat 临时开
#
# 钉版本：上生产前建议把基础镜像改成 digest 形式
#   拉一次后执行
#     docker inspect --format '{{index .RepoDigests 0}}' node:24-bookworm-slim
#   把得到的 @sha256:... 填进 FROM。

FROM node:24-bookworm-slim

ARG UID=1000
ARG GID=1000
ARG PI_VERSION=1.8.0

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# --- 系统包 ---------------------------------------------------------------
# ripgrep / fd-find 是 pi 的 grep / find 工具的后端：
# 缺了它会去 GitHub releases 现下二进制，墙内基本等于工具不可用
RUN apt-get update && apt-get install -y --no-install-recommends \
      bash ca-certificates git ripgrep fd-find findutils \
      curl wget jq unzip xz-utils less file procps \
      sudo gosu socat tmux \
      python3 make g++ pkg-config \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# --- pi -------------------------------------------------------------------
RUN npm install -g --ignore-scripts @earendil-works/pi-coding-agent@${PI_VERSION} \
 && npm cache clean --force \
 && pi --version

# --- 用户 -----------------------------------------------------------------
# node 镜像自带 uid 1000 的 node 用户，先删掉再建 pi，避免 uid 冲突
RUN userdel -r node 2>/dev/null || true; \
    groupadd -g ${GID} pi 2>/dev/null || true; \
    useradd -m -u ${UID} -g ${GID} -s /bin/bash pi; \
    echo "pi ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/pi; \
    chmod 0440 /etc/sudoers.d/pi; \
    mkdir -p /workspace /home/pi/.pi /opt/android-sdk; \
    chown -R pi:${GID} /workspace /home/pi /opt/android-sdk

# SDK 未安装，路径先留好；装上后无需改镜像
ENV ANDROID_HOME=/opt/android-sdk
# pi 的 prompt cache 保留期；不想要就设 0
ENV PI_CACHE_RETENTION=7d
ENV PATH=${PATH}:${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools

USER pi
WORKDIR /workspace

# 常驻；pi 没有 --listen 模式，一切靠 docker exec
CMD ["sleep", "infinity"]
