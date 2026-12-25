# Architecture

Each module depends only on the ones described before it.

## Objects

`objects.d` reads loose and packed objects; `pack.d` and `delta.d` decode packfiles and write `.idx` files.

## Refs

`refs.d` handles loose refs, `packed-refs` and symbolic refs. `revision.d` parses `~` and `^` and walks history.
