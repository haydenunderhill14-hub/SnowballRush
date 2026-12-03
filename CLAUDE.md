# Snowball Rush: notes for Claude sessions

- Read `docs/cannon-launch.md` and check Graphify's map of the relevant scripts before changing the launch system. If the map is missing or stale, read the actual files and update it. The files are the source of truth.
- After a change, update `docs/cannon-launch.md` with important systems, connections and decisions (keep it focused on what helps future changes), save a short note with Graphify `remember`, and log it in the Obsidian vault (`C:\Users\hayde\Downloads\Obsidian Vault\Game Dev`).
- Review-first workflow (see `docs/review-workflow.md`): never push to or merge into `main`. Work on a feature branch, commit freely, push the branch, and open a PR into `main` for the owner to review. Never merge it.
- Graphify indexes `main`, so it updates only after the owner merges a PR.
- Fixes found by inspecting Graphify (mistakes, unused code) go in a separate PR for review.
