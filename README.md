<img src="Resources/AppIcon.png" width="128" alt="">

# Snip

A small macOS app that lists the branches and worktrees of one git repository and helps you delete the ones you're done with.

![Snip showing the branches of a repository](docs/screenshot.png)

Run `git snip` inside a repository and you get a table of its branches: which ones are merged (also squash- and rebase-merged), which have an open pull request, which have unpushed commits or uncommitted changes, and which are worktrees. Select one, check its commits, delete it. Deleting a branch also removes its worktree.

## Requirements

- macOS 26 or newer
- Swift 6 (Xcode or the Command Line Tools)
- `git`
- [`gh`](https://cli.github.com), logged in. Optional: Snip uses it for pull requests and branch protection. Without it everything else still works.

## Install

Download `Snip-x.y.z.zip` from the [releases](../../releases), unzip it, move `Snip.app` to `/Applications`, then install the command once:

```sh
/Applications/Snip.app/Contents/MacOS/Snip --install    # writes ~/.local/bin/git-snip
```

Or build it yourself (needs [just](https://github.com/casey/just)):

```sh
just install    # builds build/Snip.app and installs the command for it
```

`--install` (or **Snip → Install Command Line Tool…**) writes a small launcher to `~/.local/bin/git-snip`, which must be on your `PATH`. It never overwrites a file it didn't write itself. If you move `Snip.app` somewhere else, for example to `/Applications`, run `--install` again from there.

Then, in any repository:

```sh
git snip
```

The launcher starts the app from your shell so it inherits your `PATH` and finds `git` and `gh` (also when they come from mise, Homebrew and the like). Without installing, `./git-snip [path]` in this folder does the same and builds the app first if needed.

## The window

The toolbar switches between **Local** (the default: local branches and worktrees) and one view per remote (your own branches on that remote, by the author of the tip commit). ↻ or ⌘R runs `git fetch --prune` on all remotes and reloads.

The first column shows what Snip thinks of a branch:

| Symbol | Meaning |
|---|---|
| 🗑 | Merged, nothing would be lost. Safe to delete. |
| ⚠ | Deleting would lose work: unpushed commits, uncommitted changes in its worktree, never pushed. |
| 🔒 | Protected. Can't be deleted from Snip. |
| (none) | Work in progress, for example an open pull request. |

The **State** column says why, for example `merged (squash)`, `remote gone`, `↑2 unpushed`, `3 uncommitted`, `12 ahead of main` or `PR #123 open`. The **Worktree** column has a checkmark when a worktree is checked out on the branch; hover for its path. Click a column header to sort.

The panel below the table lists the last 50 commits of the selected branch:

- ↑, in black: not in the base branch yet
- ✓, in gray: the commit itself isn't in the base branch, but its content is (squash, rebase or cherry-pick)
- gray, no symbol: already in the base branch

Double-click a commit to open it on GitHub; right-click to copy its SHA or message.

## Deleting

Delete a branch with **Delete Branch…** above the commits, the context menu, or ⌫. Every delete asks first and lists exactly what will happen. For a local branch:

1. `git worktree remove` its worktree, if it has one
2. `git branch -D`
3. `git push <remote> --delete`, only if you tick the checkbox in the dialog

In a remote view, Delete removes the branch on that remote only.

Before deleting, Snip appends a line with the branch name, its SHA and a restore command to `~/.local/state/snip/deleted.log`. As long as git hasn't garbage-collected the commit, `git branch <name> <sha>` brings the branch back.

## Protected branches

These can't be deleted from Snip:

- the base branch (`origin/HEAD`, usually `main`), plus `main`, `master`, `develop` and `trunk`
- the branch checked out in the main worktree and the worktree Snip was started from
- branches matching `deploy/*`, `release/*`, `production` or `staging`
- branches protected on GitHub (classic branch protection and rulesets), for `origin`
- your own patterns, per repository:

  ```sh
  git config --add snip.protected "hotfix/*"
  ```

## How "merged" is decided

All checks are read-only and compare against the base branch:

- **merge**: the branch tip is an ancestor of the base branch
- **rebase**: every commit has an equivalent in the base branch (`git cherry`)
- **squash**: the branch's whole diff appears as one commit in the base branch (`git patch-id`)
- **PR**: GitHub says the pull request for this branch was merged, and the local tip is one of the pull request's commits. Commits you added locally after the merge keep the branch from counting as merged.

Pull requests are looked up by branch name in the repository `gh` resolves for `origin`. Branches on other remotes never get a pull request attached.

## Development

```sh
just build                          # build/Snip.app, signed ad hoc
.build/release/Snip --dump [path]   # prints the table as text, no window
just icon                           # redraws Resources/AppIcon.{png,icns} from scripts/make-icon.swift
```

### Releasing

```sh
just notary-setup       # once: stores notarization credentials in the keychain
git tag v1.0.0
just release v1.0.0     # signs with Developer ID, notarizes, staples: build/release/Snip-1.0.0.zip
just publish v1.0.0     # pushes main and the tag, creates the GitHub release with the zip
```

| File | Contents |
|---|---|
| `Sources/Snip/Model.swift` | Reading the repository, merge detection, pull requests, protection, deleting |
| `Sources/Snip/Store.swift` | App state, loading, sorting, filtering |
| `Sources/Snip/Views.swift` | Table, commit panel, delete dialog |
| `Sources/Snip/App.swift` | App, window and menu commands |
| `Sources/Snip/Install.swift` | The `git-snip` launcher installer |
| `Sources/Snip/Shell.swift` | Running `git` and `gh` |
