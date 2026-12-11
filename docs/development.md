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
| [.github/workflows/](../.github/workflows/) | GitHub Actions: `tests.yml` and `release.yml` (see [Continuous integration](#continuous-integration) and [Releasing](releasing.md)) |
| [build.sh](../build.sh) | Compiles, bundles, and ad hoc signs the app |
| [Package.swift](../Package.swift) | For editors only: tells SourceKit-LSP that `src/SiteHop` is one module. `build.sh` remains the build |
| [.vscode/](../.vscode/) | VS Code tasks, debug configurations and recommended extensions (see [VS Code](#vs-code)) |
| `bin/SiteHop.app` | Runnable build |

| Source file | Contents |
| --- | --- |
| [main.swift](../src/SiteHop/main.swift) | [Command-line tools](#command-line-tools), and the app start when there are no arguments |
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

For an Intel Mac, `UNIVERSAL=1 ./build.sh` adds an `x86_64` slice. It has only been run under Rosetta, not on an Intel Mac.

## Command-line tools

The app's executable is also a command-line tool for scripting and diagnosing tunnels. It shares the window's code and data, and waits for the window through the tunnel locks. Without a name, a command uses the profile selected in the window.

```sh
exe='bin/SiteHop.app/Contents/MacOS/SiteHop'   # or /Applications/SiteHop.app/Contents/MacOS/SiteHop
"$exe" --list-profiles                     # profiles with port and domain count; * marks the window's profile
printf '%s\n' video.example example.com | "$exe" --set-domains 'Name'   # empty input turns the profile off
"$exe" --print-profiles-pac                # the PAC the browser gets, for all profiles
"$exe" --convert-profile ~/Downloads/vpn.zip [profile-in-zip]   # print the converted config, write nothing
"$exe" --import-profile ~/Downloads/vpn.zip 'Name' [profile-in-zip] < credentials   # username and password lines
"$exe" --print-runtime-config [name] [address]   # the config Gluetun will read, for the chosen or given server
"$exe" --delete-profile 'Name'            # stop its tunnel and delete the profile's folder; the tunnel is removed only if the engine runs
"$exe" --rename-profile 'Name' 'New'     # rename a profile, keeping its domains, port, credentials and servers; quit SiteHop first
"$exe" --servers [name]                    # server list: * in use, [x] ticked, last result
"$exe" --test-servers [name]               # test every server with the profile's domains, tick those that pass
"$exe" --tick-servers 'Name' 1.2.3.4 ...   # tick exactly these servers
"$exe" --check-backend [name]              # start the profile's tunnel and wait until it is healthy
"$exe" --check-domains [name]              # the profile's domains through its tunnel and directly
"$exe" --exit [name]                       # the running tunnel's exit address and place
"$exe" --stop-backend [name]
"$exe" --clean-up-tunnels                  # remove sitehop-… tunnels no profile with domains owns; needs the engine running
```

`--check-domains` exits with status 1 if a domain fails through the tunnel. `--check-backend`, `--test-servers` and `--stop-backend` exit with status 1 when `docker` or its Compose plugin is missing. Other flags exist only for the tests, such as `--quit-plan`, `--overall-state` and `--check-release`; [main.swift](../src/SiteHop/main.swift) lists them all.

## Test

```sh
npm test
```

`npm test` runs `node --test 'tests/e2e/*.test.js'`; either works. These are end-to-end tests: they run the built app's command-line tools as a user would, and evaluate the PAC it writes as JavaScript, the way the browser does. They use `bin/SiteHop.app`, or the executable in `SITEHOP_BIN`. Each test sets `SITEHOP_DATA_DIR` to its own temporary folder, so it never touches your real profiles. `SITEHOP_DOCKER` makes the app use that file as its `docker` command, and nothing else, instead of searching the `PATH` and the usual folders; every test sets it to a path that doesn't exist, so a test can never reach your real engine or its tunnels, and the Docker check tests point it at a fake script. None needs Docker, a VPN profile or the network beyond resolving `localhost`.

The [command-line tools](#command-line-tools) are how to check real tunnels.

## Continuous integration

[tests.yml](../.github/workflows/tests.yml) runs on every pull request and every push to `main` on a macOS 15 Apple silicon runner: it sets up Node.js 24, runs `./build.sh` and then `npm test`. A newer push to the same branch or pull request cancels the run it replaces. The workflow has read-only access to the repository. The workflows use only actions GitHub maintains, by major version tag; pin any other action to a full commit SHA.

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
