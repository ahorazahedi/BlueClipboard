# BlueClipboard

## GitHub Actions: only when the user says so

- GitHub Actions minutes are limited. Start the release workflow only when the user explicitly asks for a release or a CI run.
  A request to commit or push is not a request to run it.
- Keep `.github/workflows/` on `workflow_dispatch` only. Never add `push`, `pull_request`, tag or `schedule` triggers.
- To release, when asked: `gh workflow run release.yml -f version=X.Y.Z`. If the user gave no version, ask.
- Before starting a run, check everything locally: `swift test`, then
  `UNIVERSAL=1 OUT_DIR=<temporary folder> ./scripts/build-app.sh`.

## Commits

Never mention Claude or Anthropic in commit messages, trailers, pull requests or release notes.

## Local builds

Rebuilding `build/BlueClipboard.app` resets the user's Accessibility permission for the app. For checks, build into
another folder with `OUT_DIR`.
