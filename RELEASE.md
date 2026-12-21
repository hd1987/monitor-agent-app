# Release Guide

## Branch Strategy

- `develop` — active development branch, all work happens here
- `main` — protected release branch, only accepts pull requests from develop

## Release Flow

### 1. Agent prepares the release (on develop)

When you say "release vX.Y.Z", the agent will:

1. Confirm the worktree state and keep unrelated user changes untouched
2. Move `[Unreleased]` entries in `CHANGELOG.md` to `[X.Y.Z] - YYYY-MM-DD`
3. Add a new empty `[Unreleased]` section at top
4. Run the [verification commands](#verification-commands) below
5. Commit with exactly `Release vX.Y.Z`
6. Tag the same commit as `vX.Y.Z`

### 2. You publish the prepared branch and create PR (manual)

1. `git push origin develop --tags`
2. Create a PR from develop → main on GitHub
3. Merge the PR

Pushing tags alone does not publish a release. The tagged commit must become reachable from `main`.

### 3. GitHub Actions builds and publishes

Triggered by push to `main`. The workflow (`.github/workflows/release.yml`):

1. Finds the latest tag reachable from `main`
2. Skips if no tag is reachable or the GitHub Release already exists
3. Reads release metadata from that tag and checks out the exact tagged commit
4. Selects Xcode 27.3 on the GitHub-hosted `xcode-27` runner
5. Verifies the selected macOS SDK is 27.3, matching local development builds
6. Builds the release binary with an explicit Clang SDK root and checks the linked SDK and minimum macOS version before packaging
7. Packages `MonitorAgent.app` with `Info.plist` values derived from the tag and changelog (`CFBundleShortVersionString`, `CFBundleVersion`, `MonitorAgentGitCommit`, `MonitorAgentReleaseDate`, `LSUIElement=true`)
8. Copies `AppIcon.icns` and the SwiftPM resource bundle into the app bundle. For nested SwiftPM bundles, link `Icons` to `Contents/Resources/Icons` before signing so v0.15.14 and v0.16.0 can validate the menu-bar icon
9. Ad-hoc code signs the app (`codesign -s -`)
10. Compresses to `MonitorAgent.zip` via `ditto`
11. Runs the v0.15.14 installer against the signed ZIP in a temporary directory and verifies replacement, version and code signature
12. Extracts release notes from the tagged `CHANGELOG.md`
13. Creates a GitHub Release with `MonitorAgent.zip` attached

### Result

Users download `MonitorAgent.zip` from the GitHub Releases page, unzip it, drag `MonitorAgent.app` to Applications, and open it.

Do not call the release published until the `main` workflow finishes and the GitHub Release exists.

## Changelog Convention

Maintain `CHANGELOG.md` using [Keep a Changelog](https://keepachangelog.com/) format:

- **Added** — new features
- **Changed** — modifications to existing features
- **Fixed** — bug fixes
- **Removed** — removed features

Update `[Unreleased]` with every code change. The agent handles this during development.

For release notes, keep user-visible changes concise and grouped under:

- **Added** — new features
- **Changed** — modifications to existing features
- **Fixed** — bug fixes
- **Removed** — removed features

## Version Numbering

Semantic versioning: `MAJOR.MINOR.PATCH`

- PATCH: bug fixes, minor UI tweaks
- MINOR: new features, new data dimensions
- MAJOR: breaking changes, architecture overhaul

## Verification Commands

Use these before release prep and after documentation/process changes:

```bash
swift test
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
link_flags=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk_path")
swift build "${link_flags[@]}"
swift build -c release "${link_flags[@]}"
xcrun vtool -show-build .build/debug/MonitorAgent
xcrun vtool -show-build .build/release/MonitorAgent
git diff --check
```

With Xcode 27.3, SwiftPM can select SDK 27.3 while the linker records the deployment target as the SDK version. Passing `-isysroot` to Clang during linking keeps the two versions distinct. Both binaries should report `platform MACOS`, `minos 14.0` and `sdk 27.3`. CI rejects a release binary with missing or mismatched values.
