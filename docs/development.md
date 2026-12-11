# Development

Building, testing and debugging SiteHop. [CONTRIBUTING.md](../CONTRIBUTING.md) has the short version and the rules for every change.

## Tools

Everything in [Requirements](requirements.md), plus:

| Tool | Why | Install | Check |
| --- | --- | --- | --- |
| Xcode Command Line Tools with Swift 5.7 or later | `swiftc` compiles the app; `codesign` signs it. The full Xcode app also works but isn't needed | `xcode-select --install` | `swiftc --version` |
| Node.js 24 or later | Runs the end-to-end tests with its built-in test runner; nothing to install with npm. Not needed to build | [nodejs.org](https://nodejs.org/) or `brew install node` | `node --version` |
| [VS Code](https://code.visualstudio.com/) with the Swift and LLDB DAP extensions (optional) | Editing with completion, the build, test and run tasks, and debugging. `Package.swift` needs Swift 5.9 or later | [code.visualstudio.com](https://code.visualstudio.com/) | `code --version` |

There is no Xcode project or third-party dependency: the app is a set of Swift files built with Apple's frameworks into one module. `Package.swift` exists only so editors can index the sources. Tested with Swift 6.4 and Node.js 24.

## Run from source

Build the app and open your build; quit any SiteHop that is already running first:

```sh
./build.sh
open bin/SiteHop.app
```

Using the app is the same as with a release (see [Using SiteHop](usage.md)), except that a build made on your Mac opens without the Gatekeeper step. Your build and a release share the same data folder and settings.

## Project layout

| Path | Purpose |
| --- | --- |
| [src/SiteHop/](../src/SiteHop/) | The app's Swift sources, one module built by `build.sh` (see the table below) |
| [gluetun/compose.yaml](../gluetun/compose.yaml) | The Gluetun service. Each profile runs it as its own Compose project. `build.sh` copies it into the app bundle |
| [src/Info.plist](../src/Info.plist) | Bundle name, identifier, icon, and version |
| [src/AppIcon.png](../src/AppIcon.png) and [src/AppIcon.icns](../src/AppIcon.icns) | Icon artwork and macOS bundle icon |
| [tests/e2e/](../tests/e2e/) | End-to-end tests that run the built app, written as ES modules for Node's test runner (see [Test](#test)) |
| [package.json](../package.json) | Declares the minimum Node.js version and the `npm test` script. The tests have no npm dependencies |
| [.github/workflows/](../.github/workflows/) | GitHub Actions: `tests.yml` and `release.yml` (the Release button; see [Continuous integration](#continuous-integration) and [Release](#release)) |
| [build.sh](../build.sh) | Compiles, bundles, and ad hoc signs the app |
| [Package.swift](../Package.swift) | For editors only: tells SourceKit-LSP that `src/SiteHop` is one module. `build.sh` remains the build |
| [.vscode/](../.vscode/) | VS Code tasks, debug configurations and recommended extensions (see [VS Code](#vs-code)) |
| `bin/SiteHop.app` | Runnable build |

| Source file | Contents |
| --- | --- |
| [main.swift](../src/SiteHop/main.swift) | Command-line tools, and the app start when there are no arguments |
| [LauncherWindow.swift](../src/SiteHop/LauncherWindow.swift) | The window and the app's menus: VPNs, sites, per-profile runs, checks, server switching, the 10-minute watch, browser launch, quitting |
| [StatusMenu.swift](../src/SiteHop/StatusMenu.swift) | The menu bar icon and its menu |
| [Updates.swift](../src/SiteHop/Updates.swift) | Check for Updates and the automatic checks |
| [QuitReason.swift](../src/SiteHop/QuitReason.swift) | Telling the user's quit from logout, restart and shutdown, and what each does |
| [MainWindowViews.swift](../src/SiteHop/MainWindowViews.swift) | The window's sidebar of VPNs and its site rows |
| [SettingsWindow.swift](../src/SiteHop/SettingsWindow.swift) | The Settings window (General, Browser, Advanced) and the login item |
| [ServersPane.swift](../src/SiteHop/ServersPane.swift) | A profile's server list in Settings → Advanced, and the import sheet's zip choice |
| [Browser.swift](../src/SiteHop/Browser.swift) | Known Chromium browsers, usual and separate modes, launch arguments |
| [Domains.swift](../src/SiteHop/Domains.swift) | Domain validation, routes across profiles, overlap detection, PAC generation |
| [PACServer.swift](../src/SiteHop/PACServer.swift) | The loopback server for the PAC |
| [Profiles.swift](../src/SiteHop/Profiles.swift) | OpenVPN profile conversion, `.zip` unpacking, profile storage |
| [Settings.swift](../src/SiteHop/Settings.swift) | Per-profile domains and port |
| [Storage.swift](../src/SiteHop/Storage.swift) | Reading and writing `settings.json` and `servers.json`: format version, atomic writes, moving aside unreadable files |
| [ServerPool.swift](../src/SiteHop/ServerPool.swift) | DNS resolution, server lists, ranking, the runtime `profile.conf` |
| [Gluetun.swift](../src/SiteHop/Gluetun.swift) | Compose projects, per-profile lock, start, stop, server tests |
| [Tunnel.swift](../src/SiteHop/Tunnel.swift) | One profile's tunnel state for the window |
| [DomainCheck.swift](../src/SiteHop/DomainCheck.swift) | Loading domains through a tunnel and directly, and the exit lookup |
| [Commands.swift](../src/SiteHop/Commands.swift) | Running programs, finding `docker`, waiting for the engine |
| [Colors.swift](../src/SiteHop/Colors.swift) | Green, orange, red and grey for result lines |

## Build

```sh
./build.sh
codesign --verify --strict bin/SiteHop.app
```

`build.sh` compiles every file in [src/SiteHop/](../src/SiteHop/) for `arm64` with a macOS 13 deployment target, adds [src/Info.plist](../src/Info.plist), the icon and [gluetun/compose.yaml](../gluetun/compose.yaml), signs the bundle ad hoc, and copies it to `bin/SiteHop.app`. Quit a running SiteHop and open it again after a build to use the new version.

`DEBUG=1 ./build.sh` builds without optimization and writes the debug symbols to `bin/SiteHop.app.dSYM`, where the debugger finds them.

For an Intel Mac on macOS 13–26, build a universal app with `UNIVERSAL=1 ./build.sh`. It adds an `x86_64` slice, joined with `lipo`. Its link prints `ignoring file ... libswiftCompatibilityPacks.a: fat file missing arch 'x86_64'`; that library back-deploys a Swift feature the app doesn't use. The Intel slice is off by default: on Apple silicon it can only run through Rosetta, which macOS 28 drops for apps like this one. Running it there, for example with `arch -x86_64`, makes macOS 27 show an "App Update Required" notice. The Intel slice has only been run under Rosetta, not on an Intel Mac.

## Test

```sh
npm test
```

`npm test` runs `node --test 'tests/e2e/*.test.js'`; either works. These are end-to-end tests: they run the built app's command-line tools as a user would, and evaluate the PAC it writes as JavaScript, the way the browser does. They use `bin/SiteHop.app`, or the executable in `SITEHOP_BIN`. Each test sets `SITEHOP_DATA_DIR` to its own temporary folder, so it never touches your real profiles. `SITEHOP_DOCKER` makes the app use that file as its `docker` command, and nothing else, instead of searching the `PATH` and the usual folders; every test sets it to a path that doesn't exist, so a test can never reach your real engine or its tunnels, and the Docker check tests point it at a fake script. None needs Docker, a VPN profile or the network beyond resolving `localhost`.

| Test file | Covers |
| --- | --- |
| [tests/e2e/pac.test.js](../tests/e2e/pac.test.js) | The PAC for one domain list: matching, bypasses, invalid input |
| [tests/e2e/profile-import.test.js](../tests/e2e/profile-import.test.js) | Conversion, credentials, permissions, replacing, zips, rejected profiles |
| [tests/e2e/server-pool.test.js](../tests/e2e/server-pool.test.js) | Server lists, `profile.conf`, ticks, unlisted servers, unresolvable hosts |
| [tests/e2e/profiles.test.js](../tests/e2e/profiles.test.js) | Several profiles: ports, domain lists, overlap warning, longest-match PAC, replacing keeps settings |
| [tests/e2e/delete-profile.test.js](../tests/e2e/delete-profile.test.js) | Deleting a profile: folder, list, PAC, unknown names |
| [tests/e2e/rename-profile.test.js](../tests/e2e/rename-profile.test.js) | Renaming a profile, and the site a typed domain or pasted link becomes |
| [tests/e2e/domain-results.test.js](../tests/e2e/domain-results.test.js) | Results per domain and server, older `servers.json` files, the reminders after an edit |
| [tests/e2e/storage.test.js](../tests/e2e/storage.test.js) | Format versions, permissions, defaults, damaged and newer files |
| [tests/e2e/docker-check.test.js](../tests/e2e/docker-check.test.js) | Missing `docker`, missing or old Compose |
| [tests/e2e/tunnel-cleanup.test.js](../tests/e2e/tunnel-cleanup.test.js) | Which leftover tunnels are removed, and image download failures |
| [tests/e2e/overall-state.test.js](../tests/e2e/overall-state.test.js) | The menu bar icon's state |
| [tests/e2e/quit-plan.test.js](../tests/e2e/quit-plan.test.js) | What quitting does for the user, logout, restart and shutdown |
| [tests/e2e/updates.test.js](../tests/e2e/updates.test.js) | Version comparison and reading a GitHub release |
| [tests/e2e/helpers.js](../tests/e2e/helpers.js) | Shared workspace, runner and PAC evaluation |

The live checks in [Command-line tools](command-line.md) and [Troubleshooting](troubleshooting.md) do use Docker and the real tunnels.

## Continuous integration

[tests.yml](../.github/workflows/tests.yml) runs on every pull request and every push to `main` on a macOS 15 Apple silicon runner: it sets up Node.js 24, runs `./build.sh` and then `npm test`. A newer push to the same branch or pull request cancels the run it replaces. The workflow has read-only access to the repository. The workflows use only actions GitHub maintains (`actions/checkout`, `actions/setup-node`), by major version tag (`@v7`), so they get that version's fixes automatically; move to the next major version by hand. Pin any action from another publisher to a full commit SHA, with the version in a comment.

## Release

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

## VS Code

Open the project folder in VS Code and install the recommended extensions when asked: Swift (`swiftlang.swift-vscode`) for completion, navigation and errors, and LLDB DAP (`llvm-vs-code-extensions.lldb-dap`) for debugging. The Swift extension indexes the sources through `Package.swift`; its background compilation is off, because `build.sh` does the building.

| Action | How |
| --- | --- |
| Build | **⇧⌘B** runs the **Build** task (`./build.sh`). **Build (debug)** and **Build (universal)** are under **Tasks: Run Build Task**. Compiler errors appear in the Problems panel |
| Test | **Tasks: Run Test Task** builds, then runs `npm test` |
| Run | The **Open SiteHop** task builds, quits a running SiteHop (which stops its tunnels), and opens the new build |
| Debug the window | **Run and Debug** → **Debug SiteHop window** (F5) makes a debug build and starts the app under the debugger, so breakpoints in any file work |
| Debug a command | **Debug SiteHop command** asks which command-line tool to run, for the profile selected in the window |
| Command-line tools | Tasks **SiteHop: list profiles**, **start tunnel**, **check domains**, **servers** and **stop tunnel**. Those that take a profile ask for its name; leave it empty for the profile selected in the window |

Run tasks with **⇧⌘P** → **Tasks: Run Task**. The definitions are in [.vscode/tasks.json](../.vscode/tasks.json) and [.vscode/launch.json](../.vscode/launch.json).
