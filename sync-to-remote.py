#!/usr/bin/env python3
"""把本地提交通过 GitHub API 同步到远端（绕开被代理阻断的 git push）。

用法: sync-to-remote.py <local_head> <remote_head> <repo> <gh_path> <branch>
逐笔同步 remote_head..local_head 之间的提交，保证远端 SHA 与本地完全一致。
"""
import subprocess
import json
import sys
import base64
import re
from datetime import datetime, timezone, timedelta


def run(cmd, input=None):
    return subprocess.run(cmd, input=input, capture_output=True)


def gh_api(gh, method, endpoint, payload):
    p = run([gh, "api", "-X", method, endpoint, "--input", "-"],
            input=json.dumps(payload).encode())
    if p.returncode != 0:
        err = p.stderr.decode().strip() or p.stdout.decode().strip()
        raise RuntimeError(f"API {method} {endpoint} 失败: {err[:300]}")
    out = p.stdout.decode().strip()
    if not out:
        return None
    return json.loads(out) if out[0] in "{[" else out


def parse_ident(line):
    m = re.match(r"^(.*?) <(.*?)> (\d+) ([+-]\d{4})$", line)
    if not m:
        raise RuntimeError(f"无法解析身份行: {line}")
    return m.group(1), m.group(2), int(m.group(3)), m.group(4)


def iso_date(ts, tz):
    sign = 1 if tz[0] == "+" else -1
    off = timedelta(hours=int(tz[1:3]), minutes=int(tz[3:5])) * sign
    dt = datetime.fromtimestamp(ts, timezone(off))
    return dt.strftime("%Y-%m-%dT%H:%M:%S") + tz[:3] + ":" + tz[3:]


def main():
    local_head, remote_head, repo, gh, branch = sys.argv[1:6]

    # 本地领先远端的提交（旧→新）
    p = run(["git", "rev-list", "--reverse", f"{remote_head}..{local_head}"])
    commits = p.stdout.decode().split()
    if not commits:
        print("[sync] 已是最新")
        return 0

    print(f"[sync] 需同步 {len(commits)} 笔提交")
    remote_tip = remote_head

    for sha in commits:
        # 1. 读取 commit 原始对象（保留 message 换行与作者时区）
        raw = run(["git", "cat-file", "commit", sha]).stdout
        header, _, message = raw.partition(b"\n\n")
        author_line = committer_line = None
        for line in header.decode().split("\n"):
            if line.startswith("author "):
                author_line = line[7:]
            elif line.startswith("committer "):
                committer_line = line[10:]

        an, ae, ats, atz = parse_ident(author_line)
        cn, ce, cts, ctz = parse_ident(committer_line)
        msg = message.decode("utf-8", errors="replace")

        # 2. 找出相对父提交变更的文件
        parent = run(["git", "rev-parse", sha + "^"]).stdout.decode().strip()
        diff_args = ["git", "diff-tree", "--no-commit-id", "--name-status", "-r", parent, sha]
        changed = run(diff_args).stdout.decode().splitlines()

        # 父提交的 tree 作为 base_tree
        base_tree = run(["git", "rev-parse", parent + "^{tree}"]).stdout.decode().strip()

        tree_entries = []
        for line in changed:
            if not line.strip():
                continue
            parts = line.split("\t")
            status, path = parts[0], parts[-1]
            if status.startswith("D"):
                tree_entries.append({"path": path, "mode": "100644", "type": "blob", "sha": None})
                continue
            # 新增/修改：上传 blob
            blob_sha = run(["git", "rev-parse", f"{sha}:{path}"]).stdout.decode().strip()
            blob_raw = run(["git", "cat-file", "blob", blob_sha]).stdout
            gh_api(gh, "POST", f"repos/{repo}/git/blobs", {
                "content": base64.b64encode(blob_raw).decode(),
                "encoding": "base64",
            })
            ls = run(["git", "ls-tree", sha, "--", path]).stdout.decode().split()
            mode = ls[0] if ls else "100644"
            tree_entries.append({"path": path, "mode": mode, "type": "blob", "sha": blob_sha})

        # 3. 创建 tree（复用父 tree + 变更条目）
        new_tree = gh_api(gh, "POST", f"repos/{repo}/git/trees", {
            "base_tree": base_tree,
            "tree": tree_entries,
        })["sha"]

        # 4. 创建 commit（保留原始 message 换行与时区 → SHA 一致）
        payload = {
            "message": msg,
            "tree": new_tree,
            "parents": [remote_tip],
            "author": {"name": an, "email": ae, "date": iso_date(ats, atz)},
            "committer": {"name": cn, "email": ce, "date": iso_date(cts, ctz)},
        }
        new_commit = gh_api(gh, "POST", f"repos/{repo}/git/commits", payload)["sha"]

        if new_commit != sha:
            raise RuntimeError(f"SHA 不匹配: 远端 {new_commit[:8]} vs 本地 {sha[:8]}")

        # 5. 更新远端分支 ref
        gh_api(gh, "PATCH", f"repos/{repo}/git/refs/heads/{branch}",
               {"sha": new_commit, "force": True})
        remote_tip = new_commit
        print(f"[sync] ✓ {sha[:8]} {msg.splitlines()[0] if msg else ''}")

    print(f"[sync] 完成，远端 {branch} = {remote_tip[:8]}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        print(f"[sync] ✗ {e}", file=sys.stderr)
        sys.exit(1)
