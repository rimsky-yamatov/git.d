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
