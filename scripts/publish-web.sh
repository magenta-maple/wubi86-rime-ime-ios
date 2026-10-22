#!/bin/bash
# 从 iOS App 资源生成支持页 / 隐私页用的 Logo 与 favicon，并部署到线上。
#
#   ./scripts/publish-web.sh             # 生成图片 + 部署到线上
#   ./scripts/publish-web.sh --no-deploy # 只生成图片，不部署
#
# 图片全部以 App 资源为唯一来源，改图标后重跑本脚本即可：
#   AppLogo.imageset/logo 1.png          圆角透明图标 → 页面 Logo / favicon
#   AppIcon.appiconset/appicon_1024w.png App Store 方角图标 → apple-touch-icon / og:image
#
# 可覆盖：
#   DEPLOY_HOST=root@kylebing.cn
#   DEPLOY_DIR=/var/www/html/apple-app/wubi86-ios-ime
#   DEPLOY_OWNER=ftpuser:ftpuser
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ASSET_DIR="$ROOT/App/Assets.xcassets"
LOGO_SRC="$ASSET_DIR/AppLogo.imageset/logo 1.png"
ICON_SRC="$ASSET_DIR/AppIcon.appiconset/appicon_1024w.png"
OUT="$ROOT/web/assets"

HOST="${DEPLOY_HOST:-root@kylebing.cn}"
DEST="${DEPLOY_DIR:-/var/www/html/apple-app/wubi86-ios-ime}"
OWNER="${DEPLOY_OWNER:-ftpuser:ftpuser}"

if ! command -v sips >/dev/null 2>&1; then
  echo "需要 macOS 自带的 sips 来缩放图片"
  exit 1
fi

for src in "$LOGO_SRC" "$ICON_SRC"; do
  if [[ ! -f "$src" ]]; then
    echo "缺少图标源文件: $src"
    exit 1
  fi
done

mkdir -p "$OUT"

# resize <源文件> <边长> <目标文件>：等比缩放到正方形 PNG。
resize() {
  local src="$1" size="$2" dst="$3"
  sips -s format png -z "$size" "$size" "$src" --out "$dst" >/dev/null
  printf '  %-22s %s\n' "$(basename "$dst")" "${size}x${size}"
}

echo "从 iOS 资源生成网页图片…"
# 圆角透明图标：页面里的品牌 Logo、favicon
resize "$LOGO_SRC" 256 "$OUT/logo.png"
resize "$LOGO_SRC" 128 "$OUT/favicon.png"
resize "$LOGO_SRC" 32 "$OUT/favicon-32.png"
resize "$LOGO_SRC" 16 "$OUT/favicon-16.png"
# 方角应用图标：iOS 会自己切圆角，适合 apple-touch-icon；大图用于分享卡片
resize "$ICON_SRC" 180 "$OUT/apple-touch-icon.png"
resize "$ICON_SRC" 192 "$OUT/app-icon-192.png"
resize "$ICON_SRC" 512 "$OUT/app-icon-512.png"
resize "$ICON_SRC" 1024 "$OUT/app-icon-1024.png"

# build_ico <源文件> <目标文件>：把 16/32/48 三种尺寸打包成多尺寸 .ico。
# sips 写不出真正的 ico，这里直接按 ICO 规范塞入 PNG 数据（现代浏览器均支持）。
build_ico() {
  local src="$1" dst="$2" tmp
  tmp="$(mktemp -d)"
  sips -s format png -z 16 16 "$src" --out "$tmp/16.png" >/dev/null
  sips -s format png -z 32 32 "$src" --out "$tmp/32.png" >/dev/null
  sips -s format png -z 48 48 "$src" --out "$tmp/48.png" >/dev/null
  python3 - "$dst" "$tmp/16.png" "$tmp/32.png" "$tmp/48.png" <<'PY'
import struct, sys

dst, *sources = sys.argv[1:]
blobs = [open(path, "rb").read() for path in sources]
header = struct.pack("<HHH", 0, 1, len(blobs))
offset = 6 + 16 * len(blobs)
entries = b""
for path, blob in zip(sources, blobs):
    size = int(path.rsplit("/", 1)[-1].split(".")[0])
    entries += struct.pack("<BBBBHHII", size, size, 0, 0, 1, 32, len(blob), offset)
    offset += len(blob)
with open(dst, "wb") as fh:
    fh.write(header + entries + b"".join(blobs))
PY
  rm -rf "$tmp"
  printf '  %-22s %s\n' "$(basename "$dst")" "16/32/48"
}

build_ico "$LOGO_SRC" "$OUT/favicon.ico"

if [[ "${1:-}" == "--no-deploy" ]]; then
  echo "已跳过部署。"
  exit 0
fi

echo "同步到 ${HOST}:${DEST}"
ssh "$HOST" "mkdir -p '$DEST'"
# 整站覆盖，顺带清掉旧版本残留的图片；.DS_Store 不上传也不留在服务器
rsync -avz --delete --delete-excluded --exclude='.DS_Store' "$ROOT/web/" "${HOST}:${DEST}/"
# 交给 nginx 读取的普通用户，与同目录其它站点保持一致
ssh "$HOST" "chown -R '$OWNER' '$DEST'"

echo "已更新 https://kylebing.cn/apple-app/wubi86-ios-ime/"
