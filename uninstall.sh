#!/usr/bin/env bash
# uninstall.sh — 一键卸载 Git 自动检查与同步环境
#
# 在仓库目录运行：
#   ./uninstall.sh
#
# 它会：
#   1. 删除 .git/hooks/ 下的 pre-commit 和 post-commit
#   2. 保留仓库内的脚本与模板（check-sync.sh / sync-to-remote.py / hooks/ / install.sh）
#      —— 这样随时可以重新运行 ./install.sh 恢复，不会丢失任何代码
#
# 注意：卸载后 git commit 不再自动检查或同步，需要手动 push 或重新运行 ./install.sh

set -uo pipefail

echo "=== Git 自动同步环境卸载 ==="
echo

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[ERROR] 当前目录不是 Git 仓库。" >&2
  exit 1
fi
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT" || exit 1

HOOKS_DIR="$(git rev-parse --git-path hooks)"
REMOVED=0

for hook in pre-commit post-commit; do
  target="$HOOKS_DIR/$hook"
  if [ -f "$target" ]; then
    rm -f "$target"
    echo "✓ 已删除 $target"
    REMOVED=$((REMOVED+1))
  else
    echo "· $hook 未安装，跳过"
  fi
done

echo
echo "保留的仓库文件（可随时 ./install.sh 恢复）："
for f in check-sync.sh sync-to-remote.py install.sh hooks/pre-commit hooks/post-commit; do
  [ -f "$f" ] && echo "  - $f"
done

echo
if [ $REMOVED -gt 0 ]; then
  echo "✅ 已卸载 $REMOVED 个 hook。以后 git commit 不再自动检查/同步。"
else
  echo "✅ 没有需要卸载的 hook，环境已是干净状态。"
fi
echo "   如需恢复，运行: ./install.sh"
exit 0
