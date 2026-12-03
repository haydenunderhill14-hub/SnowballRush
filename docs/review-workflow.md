# Review-first workflow

`main` only changes when the owner approves and merges a pull request. Graphify indexes `main`, so it re-indexes only after a merge.

## For Claude sessions
1. Branch off `main` (`feature/...` or `docs/...`). Never push to or merge into `main`.
2. Before changing scripts: read `docs/cannon-launch.md` and check Graphify's map; confirm against the real files.
3. Make the change, update the docs, commit, push the branch, and open a PR into `main` using the template. Do not merge it.
4. Fixes found by inspecting Graphify (mistakes, unused code) go in their own PR, never mixed into feature work and never merged automatically.

## For the owner
- Review each PR on GitHub, then merge it (or request changes). Approving and merging is the only way work reaches `main`.
- After the merge, Graphify re-indexes `main` automatically; its map reflects the last indexed commit.
- Optional: enforce this on GitHub under Settings > Branches > add a rule for `main` that requires a pull request before merging.
