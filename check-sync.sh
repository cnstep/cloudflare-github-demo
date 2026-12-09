#!/usr/bin/env bash
# check-sync.sh — 比对本地 Git 仓库与 GitHub 远端是否一致
#
# 特点：通过 GitHub API 读取远端状态，不依赖 git fetch/push
#       （适用于 Git 传输被代理阻断的环境）
#
# 用法：./check-sync.sh [分支名]     默认 main
# 依赖：git、gh（需已登录），gh 内置 --jq，无需额外安装 jq

set -uo pipefail

BRANCH="${1:-main}"

# ---------- 环境检查 ----------
if command -v gh >/dev/null 2>&1; then
  GH="$(command -v gh)"
elif [ -x "/c/Program Files/GitHub CLI/gh.exe" ]; then
  GH="/c/Program Files/GitHub CLI/gh.exe"
else
  echo "[ERROR] 找不到 GitHub CLI (gh)，请先安装。" >&2
  exit 2
fi

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[ERROR] 当前目录不是 Git 仓库。" >&2
  exit 2
fi

REMOTE_URL="$(git remote get-url origin 2>/dev/null || true)"
if [ -z "$REMOTE_URL" ]; then
  echo "[ERROR] 没有 origin 远端。" >&2
  exit 2
fi

# 兼容 https://github.com/owner/repo.git 与 git@github.com:owner/repo.git
REPO="$(printf '%s' "$REMOTE_URL" | sed -E 's#.*github\.com[:/]([^/]+)/([^/]+)#\1/\2#' | sed -E 's#\.git$##')"
if [ -z "$REPO" ]; then
  echo "[ERROR] 无法从 origin 解析仓库: $REMOTE_URL" >&2
  exit 2
fi

echo "仓库: $REPO"
echo "分支: $BRANCH"
echo

STATUS=0

# ---------- 1. HEAD 提交 ----------
LOCAL_HEAD="$(git rev-parse "refs/heads/$BRANCH" 2>/dev/null || true)"
REMOTE_HEAD="$("$GH" api "repos/$REPO/commits/$BRANCH" --jq '.sha' 2>/dev/null || true)"

echo "=== 1. HEAD 提交 ==="
echo "  本地: ${LOCAL_HEAD:-<不存在>}"
echo "  远端: ${REMOTE_HEAD:-<获取失败>}"
if [ -n "$LOCAL_HEAD" ] && [ "$LOCAL_HEAD" = "$REMOTE_HEAD" ]; then
  echo "  [OK] 一致"
else
  echo "  [FAIL] 不一致"
  STATUS=1
fi

# ---------- 2. 提交历史（最近 20 条） ----------
echo
echo "=== 2. 提交历史（最近 20 条） ==="
LOCAL_LOG="$(git log --format='%H %s' "$BRANCH" 2>/dev/null | head -20)"
REMOTE_LOG="$("$GH" api "repos/$REPO/commits?sha=$BRANCH&per_page=20" \
  --jq '.[] | (.sha + " " + (.commit.message | split("\n")[0]))' 2>/dev/null || true)"

if [ "$LOCAL_LOG" = "$REMOTE_LOG" ]; then
  echo "  [OK] 一致（$(printf '%s\n' "$LOCAL_LOG" | grep -c . ) 条）"
else
  echo "  [FAIL] 不同："
  diff <(printf '%s\n' "$LOCAL_LOG") <(printf '%s\n' "$REMOTE_LOG") | sed 's/^/    /' || true
  STATUS=1
fi

# ---------- 3. 文件树（路径 + blob SHA） ----------
echo
echo "=== 3. 文件树 ==="
LOCAL_TREE="$(git ls-tree -r "$BRANCH" 2>/dev/null | awk '{print $3" "$4}' | sort)"
REMOTE_TREE="$("$GH" api "repos/$REPO/git/trees/$BRANCH?recursive=1" \
  --jq '.tree[] | select(.type=="blob") | (.sha + " " + .path)' 2>/dev/null | sort || true)"

if [ "$LOCAL_TREE" = "$REMOTE_TREE" ]; then
  echo "  [OK] 一致（$(printf '%s\n' "$LOCAL_TREE" | grep -c . ) 个文件）"
else
  echo "  [FAIL] 不同："
  diff <(printf '%s\n' "$LOCAL_TREE") <(printf '%s\n' "$REMOTE_TREE") | sed 's/^/    /' || true
  STATUS=1
fi

# ---------- 4. 工作区状态 ----------
echo
echo "=== 4. 工作区状态 ==="
DIRTY="$(git status --porcelain)"
if [ -z "$DIRTY" ]; then
  echo "  [OK] 干净"
else
  echo "  [WARN] 有未提交或未跟踪的改动："
  printf '%s\n' "$DIRTY" | sed 's/^/    /'
fi

# ---------- 结论 ----------
echo
if [ "$STATUS" -eq 0 ]; then
  echo "结论: 本地与远端完全一致 ✅"
else
  echo "结论: 存在差异 ❌（需重新对齐）"
fi
exit "$STATUS"
