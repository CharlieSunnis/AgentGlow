#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "用法: ./scripts/release.sh <版本号>  例如: ./scripts/release.sh 0.2.0"
  exit 1
fi

VERSION="$1"
TAG="v${VERSION}"

echo "🚀 准备发布版本 ${TAG}..."

# 更新 package.json 版本号
node -e "
const fs = require('fs');
const pkg = JSON.parse(fs.readFileSync('package.json', 'utf8'));
pkg.version = '${VERSION}';
fs.writeFileSync('package.json', JSON.stringify(pkg, null, 2) + '\n');
"

pnpm run build

git add package.json
git commit -m "chore(release): ${TAG}"
git tag "${TAG}"

echo "✅ 已创建提交与标签 ${TAG}"
echo "👉 运行以下命令推送到 GitHub 并触发 Win + Mac 自动打包："
echo "   git push origin main --tags"
