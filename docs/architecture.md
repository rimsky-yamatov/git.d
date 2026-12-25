# Architecture

Each module depends only on the ones described before it.

## Objects

`objects.d` reads loose and packed objects; `pack.d` and `delta.d` decode packfiles and write `.idx` files.

## Refs

`refs.d` handles loose refs, `packed-refs` and symbolic refs. `revision.d` parses `~` and `^` and walks history.

## Index and work tree

`index.d` reads versions 2 and 3 and writes version 2. `worktree.d` turns files into blobs and back.

## Merge

`diff.d` implements Myers. `merge.d` does a diff3 style line merge using the newest best common ancestor.

## Transport

Protocol version 0 over curl, ssh or a local process. `fetch.d` negotiates with `have` lines, `push.d` sends undeltified packs.

## Safety

Paths from trees and indexes are rejected if they are absolute or contain `..` or `.git`.
Parent symlinks are never followed on checkout, and ssh host names starting with `-` are refused.
