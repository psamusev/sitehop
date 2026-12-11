# Releasing

How a maintainer publishes a version. Contributors don't need this page.

The only way to release is the **Release** workflow ([release.yml](../.github/workflows/release.yml)): open **Actions → Release → Run workflow**, choose `main`, and optionally type a version (`X.Y.Z`). Leave it empty to raise the patch number of `CFBundleShortVersionString`. The workflow refuses to run unless all of these hold:

- it runs on `main`;
- the version is `X.Y.Z`, strictly greater than the current one;
- the tag `vX.Y.Z` does not exist locally or on the remote;
- [CHANGELOG.md](../CHANGELOG.md) has entries under **Unreleased**.

It then sets `CFBundleShortVersionString` in [src/Info.plist](../src/Info.plist) to the version and adds 1 to `CFBundleVersion`; moves the **Unreleased** entries to a `## [<version>] - <date>` section (text under **Unreleased** before its first `###` heading, such as a note, is dropped, not moved, so put entries under `###` headings), leaves **Unreleased** empty, and updates the link references at the bottom; builds with `./build.sh` and runs `npm test`, with nothing committed yet, so a failure pushes nothing; commits "Release <version>" as `github-actions[bot]`, creates the annotated tag `v<version>`, and pushes both to `main` in one atomic push. Last, its Publish job publishes the release in the same run (a tag pushed with the built-in token starts no other workflow). Pushing a tag by hand releases nothing. The version and changelog logic is in [.github/scripts/release.mjs](../.github/scripts/release.mjs), which you can run by hand on a copy of the files.

The workflow **commits directly to `main`**. If branch protection that requires pull requests is added later, give the workflow a bypass (for example a ruleset bypass for GitHub Actions), or it can no longer release. One release runs at a time. GitHub keeps at most one waiting run per concurrency group, so if a second and a third are started while one runs, the newer replaces the waiting one; re-run whatever was cancelled once the first finishes. Releases are rare, and a dropped run changes nothing by itself.

The Publish job checks out the tag and fails unless the tag is `v` plus `CFBundleShortVersionString`. It then builds with `./build.sh` (Apple silicon only, not `UNIVERSAL=1`, as [Requirements](requirements.md) says), runs `npm test`, zips the app with `ditto -c -k --keepParent bin/SiteHop.app SiteHop-<version>.zip` (not `zip`, so the signature and extended attributes survive), and creates a GitHub release with that zip. The release notes give the zip's SHA-256 checksum, the **Open Anyway** step for the ad hoc signature, and the matching CHANGELOG section. A release is published at once, not as a draft or pre-release.

If a run fails:

- **Before the commit is pushed** (the version, tag, changelog or build step, or the tests): nothing was pushed. Fix the cause and run **Release** again.
- **After the push, in the Publish job**: `main` already has the "Release X.Y.Z" commit and the tag, and **Unreleased** is empty, so running **Release** again fails. Open the failed run and choose **Re-run failed jobs**; the tag still exists, so don't delete it. The publish step is safe to repeat: if a release for the tag exists, it replaces the zip and the notes instead of failing.
- **If the run is too old to re-run** (GitHub keeps re-runs for 30 days): delete any half-made release or draft on the Releases page, add an entry under **Unreleased**, and release the next version.
- **If the code must change**: release a new version. The fix needs its own entry under **Unreleased**, or the workflow refuses to run.

Developer ID signing and notarization can be added to this workflow in a later release, once there is a paid Apple Developer account.
