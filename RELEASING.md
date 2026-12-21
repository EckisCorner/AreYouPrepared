# Releasing

1. Add the new version on top of `CHANGELOG.md` (e.g. `## 1.0.2`).
2. Commit, then tag and push: `git tag 1.0.2 && git push --tags`.
3. The GitHub Action builds `AreYouPrepared-1.0.2.zip`, uploads it to CurseForge
   (project 1891846) with the changelog, and creates a GitHub release.

The `## Version:` line in the .toc stays `@project-version@`; the packager fills in the tag.
Needs the repository secret `CF_API_KEY` (CurseForge API token).
