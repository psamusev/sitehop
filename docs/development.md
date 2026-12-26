# Development

Building, testing and debugging SiteHop. [CONTRIBUTING.md](../CONTRIBUTING.md) has the short version and the rules for every change.

## Tools

Everything in [Requirements](requirements.md), plus:

| Tool | Why | Install | Check |
| --- | --- | --- | --- |
| Xcode Command Line Tools with Swift 6.0 or later | `swiftc` compiles the app; `codesign` signs it. The full Xcode app also works but isn't needed | `xcode-select --install` | `swiftc --version` |
| Node.js 24 or later | Runs the end-to-end tests with its built-in test runner; nothing to install with npm. Not needed to build or for the unit tests | [nodejs.org](https://nodejs.org/) or `brew install node` | `node --version` |
| Swift Testing | Runs the unit tests (`npm run test:unit`). Included in the Command Line Tools and in Xcode 16 or later; XCTest isn't used | Part of the tools above | `swift test --help` |
| [VS Code](https://code.visualstudio.com/) with the Swift and LLDB DAP extensions (optional) | Editing with completion, the build, test and run tasks, and debugging. `Package.swift` needs Swift 6.0 or later | [code.visualstudio.com](https://code.visualstudio.com/) | `code --version` |

There is no Xcode project or third-party dependency: the app is a set of Swift files built with Apple's frameworks into one module. `Package.swift` lets editors index the sources and builds the unit tests; it doesn't build the app. Tested with Swift 6.4 and Node.js 24.

## Run from source

Build the app and open your build; quit any SiteHop that is already running first:

```sh
./build.sh
open bin/SiteHop.app
```

Using the app is the same as with a release (see [Using SiteHop](usage.md)), except that a build made on your Mac opens without the **Open Anyway** step. Your build and a release share the same data folder and settings.

## Project layout

| Path | Purpose |
| --- | --- |
| [src/SiteHop/](../src/SiteHop/) | The app's Swift sources, one module built by `build.sh` (see the table below) |
| [gluetun/compose.yaml](../gluetun/compose.yaml) | The Gluetun service. Each profile runs it as its own Compose project. `build.sh` copies it into the app bundle |
| [src/Info.plist](../src/Info.plist) | Bundle name, identifier, icon, and version |
| [src/AppIcon.png](../src/AppIcon.png) and [src/AppIcon.icns](../src/AppIcon.icns) | Icon artwork and macOS bundle icon |
| [tests/e2e/](../tests/e2e/) | End-to-end tests that run the built app, written as ES modules for Node's test runner (see [Test](#test)) |
| [tests/unit/](../tests/unit/) | Unit tests with Swift Testing for the check, server switch and ranking decisions (see [Test](#test)) |
| [tests/run-unit.sh](../tests/run-unit.sh) | Runs the unit tests: `swift test`, with the Command Line Tools' plugin folder named when they are the active developer folder |
| [package.json](../package.json) | Declares the minimum Node.js version and the `npm test`, `npm run test:unit` and `npm run test:intel` scripts. The tests have no npm dependencies |
| [.github/workflows/](../.github/workflows/) | GitHub Actions: `tests.yml` and `release.yml` (see [Continuous integration](#continuous-integration)) |
| [build.sh](../build.sh) | Compiles, bundles, and ad hoc signs the app |
| [Package.swift](../Package.swift) | Tells SourceKit-LSP that `src/SiteHop` is one module, and defines the unit test target. `build.sh` remains the build |
| [.vscode/](../.vscode/) | VS Code tasks, debug configurations and recommended extensions (see [VS Code](#vs-code)) |
| `bin/SiteHop.app` | Runnable build |

| Source file | Contents |
| --- | --- |
| [main.swift](../src/SiteHop/main.swift) | [Command-line tools](#command-line-tools), and the app start when there are no arguments, which hands over to a SiteHop that already runs |
| [LauncherWindow.swift](../src/SiteHop/LauncherWindow.swift) | The window and the app's menus: VPNs, sites, per-profile runs, checks, server switching, the 10-minute watch, reconnecting after a network change or sleep, browser launch, quitting |
| [CheckDecisions.swift](../src/SiteHop/CheckDecisions.swift) | What a check covers, whether a failure starts a server switch, what the 10-minute watch does and which servers a switch tries: plain functions the window calls, covered by unit tests |
| [Network.swift](../src/SiteHop/Network.swift) | Following the network with `NWPathMonitor` |
| [StatusMenu.swift](../src/SiteHop/StatusMenu.swift) | The menu bar icon and its menu |
| [Updates.swift](../src/SiteHop/Updates.swift) | Check for Updates and the automatic checks |
| [QuitReason.swift](../src/SiteHop/QuitReason.swift) | Telling the user's quit from logout, restart and shutdown, and what each does |
| [MainWindowViews.swift](../src/SiteHop/MainWindowViews.swift) | The window's sidebar of VPNs and its site rows |
| [SearchResults.swift](../src/SiteHop/SearchResults.swift) | The search results that take the place of the selected VPN |
| [SettingsWindow.swift](../src/SiteHop/SettingsWindow.swift) | The Settings window (General, Browser, Advanced) and the login item |
| [ServersPane.swift](../src/SiteHop/ServersPane.swift) | A profile's server list in Settings → Advanced, and the import sheet's zip choice |
| [Browser.swift](../src/SiteHop/Browser.swift) | Known Chromium browsers, usual and separate modes, launch arguments |
| [Domains.swift](../src/SiteHop/Domains.swift) | Domain validation, routes across profiles, overlap detection, PAC generation |
| [SiteSearch.swift](../src/SiteHop/SiteSearch.swift) | What a search finds across profiles, and which one a host goes through |
| [OpenVPNConfig.swift](../src/SiteHop/OpenVPNConfig.swift) | The check of an OpenVPN profile: which settings are kept, left out or refused |
| [Profiles.swift](../src/SiteHop/Profiles.swift) | OpenVPN profile import and its files, `.zip` unpacking, profile storage |
| [Settings.swift](../src/SiteHop/Settings.swift) | Per-profile domains and port |
| [Storage.swift](../src/SiteHop/Storage.swift) | Reading and writing `settings.json` and `servers.json`: format version, atomic writes, moving aside unreadable files |
| [ServerPool.swift](../src/SiteHop/ServerPool.swift) | DNS resolution, server lists, ranking and choosing, the runtime `profile.conf` |
| [Gluetun.swift](../src/SiteHop/Gluetun.swift) | Compose projects, per-profile lock, start, stop, removing leftover containers |
| [ServerTest.swift](../src/SiteHop/ServerTest.swift) | Server tests in temporary containers, several at once, their locks, cancelling them, and pausing the tunnel when the plan allows one connection |
| [Tunnel.swift](../src/SiteHop/Tunnel.swift) | One profile's tunnel state for the window |
| [DomainCheck.swift](../src/SiteHop/DomainCheck.swift) | Loading domains through a tunnel and directly, and the exit lookup |
| [EventLog.swift](../src/SiteHop/EventLog.swift) | The log of recent events: kinds and reasons as fixed codes |
| [Diagnostics.swift](../src/SiteHop/Diagnostics.swift) | The report of `--diagnose` and Copy Diagnostics |
| [Commands.swift](../src/SiteHop/Commands.swift) | Running programs, finding `docker`, waiting for the engine |
| [Colors.swift](../src/SiteHop/Colors.swift) | Green, orange, red and grey for result lines |

The app and the unit tests compile in the Swift 6 language mode, so the compiler checks which thread touches what. The window, the menu, Settings, each profile's run and tunnel, the network watch and update checks are `@MainActor`. Work on other queues reaches them through `DispatchQueue.main.async`. A callback that runs on another queue is `@Sendable`, and one that runs on the main thread is `@MainActor`. State shared across queues is guarded by a lock and marked `nonisolated(unsafe)`, with a comment that names the lock.

## Build

```sh
./build.sh
codesign --verify --strict bin/SiteHop.app
```

`build.sh` compiles every file in [src/SiteHop/](../src/SiteHop/) for `arm64`, or the `ARCH` you give, in the Swift 6 language mode with a macOS 15 deployment target, adds [src/Info.plist](../src/Info.plist), the icon and [gluetun/compose.yaml](../gluetun/compose.yaml), signs the bundle ad hoc, and copies it to `bin/SiteHop.app`. Quit a running SiteHop and open it again after a build to use the new version.

`DEBUG=1 ./build.sh` builds without optimization and writes the debug symbols to `bin/SiteHop.app.dSYM`, where the debugger finds them.

`ARCH=x86_64 ./build.sh` builds the app for Intel Macs instead; `npm run test:intel` runs the tests on it through Rosetta. Releases publish both.

## Command-line tools

The app's executable is also a command-line tool for scripting and diagnosing tunnels. It shares the window's code and data, and waits for the window through the tunnel locks. Without a name, a command uses the profile selected in the window.

```sh
exe='bin/SiteHop.app/Contents/MacOS/SiteHop'   # or /Applications/SiteHop.app/Contents/MacOS/SiteHop
"$exe" --list-profiles                     # profiles with port and domain count; * marks the window's profile
printf '%s\n' example.com example.org | "$exe" --set-domains 'Name'   # '*.com' is a whole zone; empty input turns the profile off
"$exe" --print-profiles-pac                # the PAC the browser gets, for all profiles
"$exe" --which www.example.com             # the profile a host or link goes through, by the same rules as the PAC
"$exe" --convert-profile ~/Downloads/vpn.zip [profile-in-zip]   # print the converted config, write nothing
"$exe" --import-profile ~/Downloads/vpn.zip 'Name' [profile-in-zip] < credentials   # username and password lines; a name in use is replaced
"$exe" --set-credentials 'Name' < credentials   # change the username and password in place
"$exe" --print-runtime-config [name] [address]   # the config Gluetun will read, for the chosen or given server
"$exe" --delete-profile 'Name'            # stop its tunnel and delete the profile's folder; the tunnel is removed only if the engine runs
"$exe" --rename-profile 'Name' 'New'     # rename a profile, keeping its domains, port, credentials and servers; quit SiteHop first
"$exe" --servers [name]                    # server list: * in use, [x] ticked, last result
"$exe" --test-servers [name]               # test every server with the profile's domains in temporary containers, tick those that pass;
                                           # -ServersTestedAtOnce 1…5 overrides the number in Settings
"$exe" --tick-servers 'Name' 1.2.3.4 ...   # tick exactly these servers
"$exe" --check-backend [name]              # start the profile's tunnel and wait until it is healthy
"$exe" --check-domains [name]              # the profile's domains through its tunnel and directly
"$exe" --exit [name]                       # the running tunnel's exit address and place
"$exe" --stop-backend [name]
"$exe" --diagnose [--include-sites]       # the report for a bug report, without names and addresses
"$exe" --clean-up-tunnels                  # remove sitehop-… tunnels no profile with domains owns; needs the engine running
```

`--check-domains` exits with status 1 if a domain fails through the tunnel; one that refuses every server tried doesn't count, and a zone such as `*.com` isn't checked. `--check-backend`, `--test-servers` and `--stop-backend` exit with status 1 when `docker` or its Compose plugin is missing. Other flags exist only for the tests, such as `--print-browser-arguments`, `--quit-plan`, `--overall-state` and `--check-release`; [main.swift](../src/SiteHop/main.swift) lists them all.

## Test

```sh
npm test               # end-to-end tests
npm run test:unit      # unit tests
```

`npm test` runs `node --test 'tests/e2e/*.test.js'`. The tests run the built app's command-line tools, `bin/SiteHop.app` or the executable in `SITEHOP_BIN`, and evaluate the PAC it writes the way the browser does. Each test gets its own data folder through `SITEHOP_DATA_DIR`, and `SITEHOP_DOCKER` points at a fake or missing `docker`, so no test touches your VPNs, your Docker engine or the network. One test, [quit.test.js](../tests/e2e/quit.test.js), starts the app itself and quits it; it runs a copy with its own bundle identifier, so a SiteHop you have open keeps running. Its icon shows in the menu bar for a moment.

`npm run test:unit` runs [tests/run-unit.sh](../tests/run-unit.sh), which runs `swift test` on the tests in [tests/unit/](../tests/unit/). They use Swift Testing (`import Testing`), which the Command Line Tools include; XCTest needs the full Xcode app, so it isn't used. They call the decision functions in [CheckDecisions.swift](../src/SiteHop/CheckDecisions.swift) and the ranking in [ServerPool.swift](../src/SiteHop/ServerPool.swift) directly, with made-up servers at `203.0.113.x`: no Docker, network, VPN or data folder. [SiteListTests.swift](../tests/unit/SiteListTests.swift) edits sites in the window's list, in a window that is never shown. With only the Command Line Tools, plain `swift test` fails with "plugin for module 'TestingMacros' not found", so the script names the plugin folder under `xcode-select -p`; with full Xcode that folder isn't there and it runs plain `swift test`. The tests import the app's module with `@testable import SiteHop`; importing doesn't start the app. They don't need `./build.sh`, and put their build in `.build/`, which git ignores.

## Continuous integration

[tests.yml](../.github/workflows/tests.yml) runs on every pull request and every push to `main`. A newer push to the same branch or pull request cancels the run it replaces.

| Job | Runner | What it does |
| --- | --- | --- |
| Build and test | `xcode-27`: macOS 27, Apple silicon | Builds both apps and runs the end-to-end tests on the Apple silicon one |
| Unit tests | `xcode-27` | Runs the unit tests, alongside the build |
| Apple silicon on macOS 15 | `macos-15` | Runs the end-to-end tests on the same build |
| Intel on macOS 15 | `macos-15-intel`: an Intel Mac | Runs the end-to-end tests on the same build |

The first two use the Command Line Tools instead of Xcode (`DEVELOPER_DIR`), so they build and test as on a Mac without Xcode. The action [build-apps](../.github/actions/build-apps/action.yml), which releases use too, builds and zips each app and checks its signature, its processor and its oldest macOS (15.0). The tests run on the apps from the zips. No Intel Mac runs macOS 27, so the Intel app isn't tested there; `npm run test:intel` tests it through Rosetta on your Mac. The end-to-end tests start the app but don't look at its window, so check changes to the window yourself.

If GitHub has no free Mac for a job, it cancels the job after a while. **Re-run failed jobs** starts it again, with the apps that were already built if it only waited for macOS 15.

### Releases

[release.yml](../.github/workflows/release.yml) is started by hand on `main`: **Actions → Release → Run workflow**, with the version, or empty for the next patch version.

1. It checks that the version is new and that **Unreleased** in the changelog has entries.
2. It builds both apps with the new version and tests them as for a pull request, on macOS 27 and 15, with the unit tests alongside.
3. Only if everything passed, it commits the version and the changelog to `main` and tags the commit. It stops if `main` has moved since the start.
4. It publishes the zips that were tested, with their checksums. Nothing is built again.

If it fails before the third step, nothing has changed. If publishing fails, use **Re-run failed jobs** within 30 days, while GitHub keeps the zips.

The workflows have read-only access to the repository, except for the release jobs that push the commit and publish. They use only actions GitHub maintains, by major version tag; pin any other action to a full commit SHA.

## VS Code

Open the project folder in VS Code and install the recommended extensions when asked: Swift (`swiftlang.swift-vscode`) for completion, navigation and errors, and LLDB DAP (`llvm-vs-code-extensions.lldb-dap`) for debugging. The Swift extension indexes the sources through `Package.swift`; its background compilation is off, because `build.sh` does the building.

| Action | How |
| --- | --- |
| Build | **⇧⌘B** runs the **Build** task (`./build.sh`). **Build (debug)** and **Build (Intel)** are under **Tasks: Run Build Task**. Compiler errors appear in the Problems panel |
| Test | **Tasks: Run Test Task** builds, then runs `npm test`. `npm run test:unit` runs the unit tests |
| Run | The **Open SiteHop** task builds, quits a running SiteHop (which stops its tunnels), and opens the new build |
| Debug the window | **Run and Debug** → **Debug SiteHop window** (F5) makes a debug build and starts the app under the debugger, so breakpoints in any file work |
| Debug a command | **Debug SiteHop command** asks which command-line tool to run, for the profile selected in the window |
| Command-line tools | Tasks **SiteHop: list profiles**, **start tunnel**, **check domains**, **servers** and **stop tunnel**. Those that take a profile ask for its name; leave it empty for the profile selected in the window |

Run tasks with **⇧⌘P** → **Tasks: Run Task**. The definitions are in [.vscode/tasks.json](../.vscode/tasks.json) and [.vscode/launch.json](../.vscode/launch.json).
