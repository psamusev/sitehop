# Changelog

All notable changes to SiteHop are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

The first public release will be 1.0.0. Until then, this section lists what it contains.

### Fixed

- Logging out, restarting or shutting down no longer waits on SiteHop's question about the browser: on those, SiteHop asks nothing (and closes the question if it is open), leaves the browser alone, stops the tunnels within a few seconds and lets macOS go on. **Quit SiteHop** and **⌘Q** still ask. `--quit-plan` prints what quitting would do, for tests.

### Added

- A **Settings** window (**⌘,**, or **Settings…** in the SiteHop menu and the menu bar menu) with General (**Open at Login**, automatic update checks, the version and **Check Now**), Browser (the browser, and your usual or a separate SiteHop profile, each with one line on what it means) and Advanced (each profile's servers, with ticks, **Test All Servers** and **Test Again**, and its local port). The browser choices and **Servers…** left the main window. With no supported browser installed, the Browser tab and the main window say so.
- **Check for Updates…** in the menu bar menu and the SiteHop menu looks at the latest GitHub release (drafts and pre-releases ignored) and always answers: up to date, a new version with the first lines of its release notes and **Download…**, or why it couldn't check. Automatic checks are opt-in (asked once after the first successful browser launch, or **Check Automatically** in the menu), happen at most once a day, fail quietly and send nothing but the request. When a newer version is known the menu shows **SiteHop *X.Y.Z* is available** with **Download…**; nothing is downloaded or installed. Usage describes updates and what SiteHop contacts. `--compare-versions` and `--check-release` expose the version comparison and release parsing for tests.
- SiteHop is a menu bar app: an icon at the top right of the screen and no Dock icon. The icon is green when every running tunnel works, orange while one is starting, checking or switching servers, red when a site fails or a tunnel didn't start, and grey when no profile has domains or no tunnel is running. Its menu lists each profile with its state, exit place and server, and offers **Check Domains** (all running profiles), **Switch Server** (names its profile), **Launch Browser** / **Relaunch Browser**, **Open SiteHop…**, **Open at Login** (through `SMAppService`, so it also shows in System Settings → General → Login Items), **About SiteHop** with the version, and **Quit SiteHop**, which asks about the browser as before.
- The window opens on the first start and when there are no profiles, and from **Open SiteHop…**; otherwise SiteHop starts in the menu bar with its tunnels running. Closing the window leaves SiteHop running. **⌘C**, **⌘V**, **⌘X**, **⌘A**, **⌘Z**, **⌘W**, **⌘M** and **⌘Q** work while the window is in front.
- Switching servers is faster when a site fails on every server. A switch tries at most 5 ticked servers, and a domain that loaded on none of them doesn't start another switch until it passes, the list changes or **Test All Servers** runs. Server tests give a site that doesn't answer 5 seconds and then 10, and the domain check 10 and then 20, instead of 20 twice.
- `--overall-state` prints the icon's state for a list of profile healths, for tests.
- The window shows when a domain change still needs a step: next to **Domains for *profile*** while the list is not saved or not checked, with **Check Domains** as the default button, and in a note that names the added and removed domains when the running browser still has the old rules, with the button reading **Relaunch *browser* to Apply**. `--set-domains` and `--list-profiles` print the same reminders.
- Domain results are kept per domain and server, with their time. After an edit only new domains are checked, removing domains needs no check, and **Test All Servers** tests only domains without a recent result (**Test Again** re-tests everything). Older `servers.json` files still load.

- Send chosen websites through a VPN tunnel and leave everything else on the normal connection, in any Chromium-based browser, using a proxy rules (PAC) file served on loopback.
- Several VPN profiles at once, each with its own domain list, port and tunnel, and a warning when two profiles list the same domain.
- Import OpenVPN profiles (`.ovpn`, or a provider's `.zip`) with their certificate files and credentials, run in a Gluetun container per profile.
- Works with any Docker engine through the plain `docker` command: Docker Desktop, OrbStack, Colima, Rancher Desktop or a remote engine.
- Domain checks through the tunnel and over the normal route, with automatic server switching when a site fails.
- A server list per profile, with ticks, results and **Test All Servers**.
- A re-check of every running tunnel every 10 minutes, and each tunnel's exit address and place.
- Launch the browser with your usual profile (tabs restored) or a separate SiteHop profile with its own logins.
- On quit, an offer to restart or quit the browser so it doesn't keep SiteHop's rules, and removal of every container and network.
- The tunnel software downloads as its own step on the first start, with a longer limit and a status line, and a failed download says whether the connection, the registry or the time limit is at fault. Saved files are flushed to disk before they replace the old ones, and a file that can't be read is left alone instead of being replaced.
- When SiteHop starts with the engine running, it removes leftover tunnels that no profile with domains owns, such as after a crash, a force quit or a deleted profile. A profile's own tunnel is reused, not removed, and a profile whose settings come from a newer SiteHop keeps its tunnel. Tunnels no longer restart by themselves.
- **Delete Profile…** in the window (a **Delete…** button and the SiteHop menu) and on the command line: stops the profile's tunnel, removes its tunnel container and network and its folder, and updates the list and the proxy rules. Re-importing under the same name remains how credentials are changed.
- SiteHop checks for the docker command and its Compose plugin (with `up --wait-timeout`) when it starts and each time it comes to the front, so installing one needs no restart. A banner says what is missing, with **How to Install** (the Requirements page) and **Check Again**, and **Launch** and **Test All Servers** wait; importing profiles and editing domains stay available. `--check-backend`, `--test-servers` and `--stop-backend` report the same problem and exit with an error. No message names a particular engine.
- Command-line tools for scripting and diagnosing tunnels.
- Credentials, certificates and keys are excluded from Time Machine and other backups; domain lists and settings stay in them.
- Saved domain lists and server lists carry a format version and are written atomically, so a crash never leaves half a file. A later version can add fields without losing anyone's lists, and a file from a newer SiteHop is refused instead of misread.
- A saved file that can't be read is moved aside as `<name>.unreadable-<date>` and the profile starts fresh; the window and the command line say which profile it was.
- GitHub Actions workflows: build and tests on every pull request and push to main, and a **Release** button in the Actions tab that sets the version, updates the changelog, tags it and publishes a release with the zipped app and its SHA-256 checksum.

[Unreleased]: https://github.com/psamusev/sitehop/commits/main
