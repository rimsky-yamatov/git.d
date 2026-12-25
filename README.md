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
