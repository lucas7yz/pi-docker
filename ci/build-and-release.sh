#!/usr/bin/env bash
# 由 .github/workflows/build.yml 调用的构建脚本。
# 放在普通文件里是为了让 workflow 保持最小（手机上也只粘十来行）。
#
# 依赖：GitHub Actions ubuntu-latest 自带的 docker / zstd / gh
# 需要：permissions: contents: write（workflow 里已声明），GH_TOKEN 环境变量
set -euo pipefail

PV="${PI_VERSION:-$(grep -oP 'ARG PI_VERSION=\K\S+' Dockerfile)}"
TAG="v$(date +%Y.%m.%d-%H%M)-${PV}"
IMG="pi-image:${PV}"

echo "== 构建 pi ${PV} =="
docker buildx build \
  --platform linux/amd64 \
  --build-arg "PI_VERSION=${PV}" \
  --load \
  -t "$IMG" .

echo "== 冒烟：pi --version =="
docker run --rm "$IMG" pi --version

echo "== 推 GHCR =="
OWNER="${GITHUB_REPOSITORY%%/*}"
REF="ghcr.io/${OWNER}/pi-docker"
docker tag "$IMG" "${REF}:${PV}"
docker tag "$IMG" "${REF}:latest"
docker push "${REF}:${PV}"
docker push "${REF}:latest"

if [ -n "${DOCKERHUB_USERNAME:-}" ] && [ -n "${DOCKERHUB_TOKEN:-}" ]; then
  echo "== 推 Docker Hub =="
  DH="docker.io/${DOCKERHUB_USERNAME}/pi-docker"
  docker tag "$IMG" "${DH}:${PV}"
  docker tag "$IMG" "${DH}:latest"
  docker push "${DH}:${PV}"
  docker push "${DH}:latest"
fi

echo "== 导出并分卷 =="
mkdir -p out
docker save "$IMG" | zstd -19 -T0 -o out/pi-image.tar.zst
cd out
split -b 1900M -d -a 2 pi-image.tar.zst pi-image.tar.zst.part-
rm -f pi-image.tar.zst
sha256sum pi-image.tar.zst.part-* > SHA256SUMS
ls -lh

echo "== 发布 ${TAG} =="
REL_NOTES="pi ${PV}，amd64。

飞牛侧加载：
\`\`\`
cat pi-image.tar.zst.part-* | zstd -d | docker load
\`\`\`
校验：\`sha256sum -c SHA256SUMS\`

GHCR：\`ghcr.io/${OWNER}/pi-docker:${PV}\`（首次需把包设为 public 或先 docker login）"

if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" --clobber pi-image.tar.zst.part-* SHA256SUMS
else
  gh release create "$TAG" --title "pi-image ${PV}" --notes "$REL_NOTES" \
    pi-image.tar.zst.part-* SHA256SUMS
fi

echo "== 完成 =="
