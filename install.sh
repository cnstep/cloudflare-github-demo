#!/usr/bin/env bash
# install.sh — 一键安装 Git 自动检查与同步环境
#
# 在新机器上 clone 本仓库后，进入仓库目录运行：
#   ./install.sh
#
# 它会：
#   1. 检查依赖（git / gh / python3 / gh 登录状态）
#   2. 把 hooks/ 下的模板安装到 .git/hooks/
#   3. 运行一次 check-sync.sh 验证当前状态
#
# 安装完成后，每次 git commit 会自动：
#   - 提交前：检查本地与远端一致性（警告模式，不阻断）
#   - 提交后：通过 GitHub API 自动同步到远端（无需 git push）

set -uo pipefail

echo "=== Git 自动同步环境安装 ==="
echo

# ---------- 1. 检查是否在 git 仓库 ----------
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[ERROR] 当前目录不是 Git 仓库。请先 'git clone' 本仓库并 cd 进去。" >&2
  exit 1
fi
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT" || exit 1
echo "✓ 仓库根目录: $REPO_ROOT"

# ---------- 2. 检查必需文件 ----------
for f in sync-to-remote.py check-sync.sh hooks/pre-commit hooks/post-commit; do
  if [ ! -f "$f" ]; then
    echo "[ERROR] 缺少文件: $f —— 请确认已 clone 完整仓库。" >&2
    exit 1
  fi
done
echo "✓ 必需文件齐全"

# ---------- 3. 检查 git ----------
if ! command -v git >/dev/null 2>&1; then
  echo "[ERROR] 未找到 git。" >&2
  exit 1
fi
echo "✓ git: $(git --version)"

# ---------- 4. 检查 gh ----------
if command -v gh >/dev/null 2>&1; then
  GH="$(command -v gh)"
elif [ -x "/c/Program Files/GitHub CLI/gh.exe" ]; then
  GH="/c/Program Files/GitHub CLI/gh.exe"
else
  echo "[ERROR] 未找到 GitHub CLI (gh)。请先安装：winget install --id GitHub.cli -e" >&2
  exit 1
fi
echo "✓ gh: $("$GH" --version | head -1)"

# ---------- 5. 检查 gh 登录 ----------
if ! "$GH" auth status >/dev/null 2>&1; then
  echo "[ERROR] gh 尚未登录。请先运行: gh auth login" >&2
  exit 1
fi
GH_USER="$("$GH" api user --jq '.login' 2>/dev/null || echo 'unknown')"
echo "✓ gh 已登录: $GH_USER"

# ---------- 6. 检查 python3 ----------
if ! command -v python3 >/dev/null 2>&1; then
  echo "[ERROR] 未找到 python3（post-commit 同步脚本需要）。" >&2
  exit 1
fi
echo "✓ python3: $(python3 --version 2>&1)"

# ---------- 7. 检查 origin ----------
if ! git remote get-url origin >/dev/null 2>&1; then
  echo "[ERROR] 没有 origin 远端。" >&2
  exit 1
fi
echo "✓ origin: $(git remote get-url origin)"

# ---------- 8. 安装 hook ----------
HOOKS_DIR="$(git rev-parse --git-path hooks)"
mkdir -p "$HOOKS_DIR"

for hook in pre-commit post-commit; do
  cp "hooks/$hook" "$HOOKS_DIR/$hook"
  chmod +x "$HOOKS_DIR/$hook"
  echo "✓ 已安装 $HOOKS_DIR/$hook"
done

# 同步脚本也需可执行
chmod +x sync-to-remote.py check-sync.sh

echo
echo "=== 安装完成，验证当前状态 ==="
echo
./check-sync.sh
RC=$?

echo
if [ $RC -eq 0 ]; then
  echo "✅ 环境就绪。以后每次 git commit 会自动检查并同步到远端。"
else
  echo "⚠ 环境已安装，但当前本地与远端存在差异（见上方报告）。"
  echo "   如需对齐，可运行 ./check-sync.sh 查看详情。"
fi
exit 0
