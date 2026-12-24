# Versions and releases

## Where the version comes from

The version lives in **git tags only**. Nothing in the code needs editing.

| You build… | Version shown |
|---|---|
| a commit tagged `v0.2.0` | `0.2.0` |
| commits after that tag | `0.2.0-dev` |
| with no tag in the repository | `0.0.0-dev` |
| with `VERSION=1.0.0 scripts/build-app.sh` | `1.0.0` |

The build number (`CFBundleVersion`) is the number of commits, so it always goes up.
The app shows both in **Leftover › About Leftover**; the command-line tool prints the version with `leftover --version`.

Use [Semantic Versioning](https://semver.org): `MAJOR.MINOR.PATCH`.

- **PATCH** (0.1.0 → 0.1.1): fixes, and new known-app entries.
- **MINOR** (0.1.0 → 0.2.0): new features, or rule changes that change suggestions.
- **MAJOR** (0.x → 1.0.0): when you consider it stable.
- Pre-releases: `v0.2.0-beta.1`. They are marked as pre-releases on GitHub.

## Releasing

1. In `CHANGELOG.md`, rename `## [Unreleased]` to the new version, such as `## [0.2.0]`, and add a fresh
   `## [Unreleased]` above it. That section becomes the release notes.
2. Commit, and get the commit onto `main`.
3. Tag that commit and push the tag:

   ```bash
   git tag -a v0.2.0 -m "Leftover 0.2.0"
   git push origin v0.2.0
   ```

4. The **Release** workflow runs three jobs:
   - **build** (Intel runner, read-only): fails unless the tagged commit is on `main`, then tests, packages, checks
     that the app and the tool are universal, signed and report the right version, and writes the release notes.
   - **test-apple-silicon** (read-only): runs the tests on Apple silicon.
   - **publish**: runs only when both pass. It is the only job with write access. It doesn't check out the code; it
     publishes the files the build job made.
5. The release has these files attached:
   - `Leftover-0.2.0.zip`: the app, universal (Apple silicon and Intel)
   - `leftover-cli-0.2.0.zip`: the command-line tool
   - `SHA256SUMS.txt`

The actions in the workflows are pinned to commit SHAs. To update one, replace the SHA and the version comment.

To try packaging locally: `scripts/package-release.sh` (output in `dist/`).

## Signing and notarization

Releases are **ad-hoc signed**, so macOS asks users to approve the app once in System Settings › Privacy & Security.
To remove that step, you need an Apple Developer Program membership ($99/year). Then:

1. Create a **Developer ID Application** certificate.
2. Build with `SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"`.
3. Notarize and staple: `xcrun notarytool submit Leftover.zip --wait …` then `xcrun stapler staple Leftover.app`.

The release workflow would need the certificate and an App Store Connect API key as repository secrets for this.
