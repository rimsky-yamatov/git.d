# gitd

A Git reimplementation written in D.

## Requirements

- LDC (or another D compiler)
- zlib
- `curl` for HTTP(S) remotes, `ssh` for SSH remotes
- `git` for local path remotes (`git-upload-pack` / `git-receive-pack`) and for tests
- Linux or macOS (Windows is not supported)

## Build

```sh
make            # builds ./gitd
make test       # unit and interoperability tests
```

## Quick start

```sh
gitd init demo && cd demo
echo hello > a
gitd add a
gitd commit -m "first"
gitd log --oneline
```

## Remotes

`clone`, `fetch`, `pull` and `push` work with HTTP(S), SSH and local paths.
For HTTPS authentication, export a personal access token:

```sh
export GITD_TOKEN=...
gitd push -u origin main
```

gitd does not read git's credential helpers.

## Not implemented

gitd is **not** a complete replacement for git. Missing: rebase, cherry-pick, revert, stash, blame,
reflog, bisect, hooks, submodule commands, worktrees (`.git` files), rename detection, `.gitattributes`
and CRLF conversion, delta compression when writing packs, shallow clone, protocol v2, SHA-256
repositories, index version 4, config includes and `HEAD:path` revision syntax.

SSH transport is implemented but not covered by the tests.
