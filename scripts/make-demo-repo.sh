#!/bin/bash
# Creates a made-up repository with branches in every state Snip knows, for screenshots.
#
# Usage: scripts/make-demo-repo.sh [dir]     (default: $TMPDIR/snip-demo)
# Then:  SNIP_DEMO_PRS=<dir>/prs.json SNIP_DEMO_SELECT=feature/search-filters \
#            build/Snip.app/Contents/MacOS/Snip <dir>/acme-web
set -euo pipefail
dir="${1:-${TMPDIR:-/tmp}/snip-demo}"
rm -rf "$dir"
mkdir -p "$dir"
cd "$dir"
git init -q --bare -b main origin.git
git clone -q origin.git acme-web 2>/dev/null
cd acme-web
git config user.name "Sam Rivera"
git config user.email "sam@example.com"

at() { # at <days ago> <command…>: run a git command with that date
    local d; d=$(date -v-"$1"d -v-"$((RANDOM % 9))"H +%s); shift
    GIT_AUTHOR_DATE="@$d" GIT_COMMITTER_DATE="@$d" "$@"
}
commit() { # commit <days ago> <message>: change a file and commit
    local f="src/$(echo "$2" | tr 'A-Z' 'a-z' | tr -cs 'a-z0-9' '-' | cut -c1-30).txt"
    mkdir -p src
    echo "$2" >> "$f"
    git add "$f"
    at "$1" git commit -q -m "$2"
}

commit 140 "Initial commit"
commit 120 "Add landing page"
commit 110 "Set up CI"
git push -q -u origin main
git remote set-head origin --auto >/dev/null
git branch release/2.4 && git push -q origin release/2.4

# Merged with a merge commit, has a worktree.
git switch -q -c feature/dark-mode
commit 34 "Add dark color palette"
commit 32 "Switch theme with the system appearance"
git push -q -u origin feature/dark-mode
git switch -q main
at 30 git merge -q --no-ff -m "Merge pull request #37 from feature/dark-mode" feature/dark-mode

# Squash-merged, remote branch deleted.
git switch -q -c fix/login-redirect
commit 25 "Redirect to the original page after sign-in"
commit 24 "Keep the query string when redirecting"
git push -q -u origin fix/login-redirect
git push -q origin --delete fix/login-redirect
git switch -q main
git merge -q --squash fix/login-redirect >/dev/null
at 23 git commit -q -m "Fix login redirect after sign-in (#41)"

# Rebase-merged.
git switch -q -c refactor/settings-api
commit 18 "Move settings into their own module"
commit 17 "Validate settings on load"
git push -q -u origin refactor/settings-api
git switch -q main
at 16 git cherry-pick main..refactor/settings-api >/dev/null

commit 12 "Update dependencies"
commit 9 "Speed up image loading"
git push -q
git branch -f deploy/production && git push -q origin deploy/production

# Open PR, pushed, has a worktree.
git switch -q -c feature/export-csv
commit 8 "Export reports as CSV"
commit 6 "Add column picker to the export dialog"
commit 3 "Stream large exports"
git push -q -u origin feature/export-csv

# Open PR, two commits not pushed yet.
git switch -q main
git switch -q -c feature/search-filters
commit 5 "Filter search results by date"
commit 4 "Filter search results by author"
git push -q -u origin feature/search-filters
commit 1 "Remember the last used filters"
commit 0 "Clear filters with Escape"

# Never pushed, worktree with uncommitted changes.
git switch -q main
git switch -q -c spike/new-parser
commit 2 "Try a hand-written parser"

git switch -q main
commit 1 "Fix typo on pricing page"
git push -q

git worktree add -q ../acme-web-dark-mode feature/dark-mode
git worktree add -q ../acme-web-export feature/export-csv
git worktree add -q ../acme-web-parser spike/new-parser
echo "WIP" >> ../acme-web-parser/src/try-a-hand-written-parser.txt
echo "notes" > ../acme-web-parser/NOTES.md

cat > ../prs.json <<JSON
{
  "feature/dark-mode": {"number": 37, "state": "MERGED", "headOid": "$(git rev-parse feature/dark-mode)"},
  "feature/export-csv": {"number": 48, "state": "OPEN"},
  "feature/search-filters": {"number": 52, "state": "OPEN"}
}
JSON
echo "$dir/acme-web"
