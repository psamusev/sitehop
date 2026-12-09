# SiteHop roadmap

The plan for SiteHop. The [README](../README.md) describes what the app does today. The work itself is tracked in [GitHub issues](https://github.com/psamusev/sitehop/issues), where each issue has the details; this page gives the overview and the decisions behind it.

## First public release (1.0.0)

Version 1.0.0 is the first public release: the repository becomes public and the first build appears on GitHub Releases at the same time. It doesn't wait for Apple Developer ID signing, so the first open needs the **Open Anyway** step that [Requirements](requirements.md) describes; signing and notarization can be added in any later release. Until then the app stays at a 0.x version. The [1.0.0 milestone](https://github.com/psamusev/sitehop/milestone/1) tracks the work:

| Issue | What |
| --- | --- |
| [#1](https://github.com/psamusev/sitehop/issues/1) Prepare the repository to go public | No secrets in the history, author emails, licence, README, repository settings, contributor files |
| [#2](https://github.com/psamusev/sitehop/issues/2) Delete a profile | Remove an imported profile from the window or the command line. SiteHop doesn't edit profiles: to change credentials, import the profile again |
| [#3](https://github.com/psamusev/sitehop/issues/3) Keep credentials out of backups | Exclude credential files from Time Machine. They are `0600` files like `~/.ssh` keys, so the Keychain isn't needed |
| [#4](https://github.com/psamusev/sitehop/issues/4) Menu bar app | Run in the menu bar like most VPN apps, with no Dock icon, a status icon, quick actions and Open at Login |
| [#15](https://github.com/psamusev/sitehop/issues/15) Check for Docker up front | At startup and when the app comes to the front, check for the `docker` command and Compose; if missing, show how to fix it and block only what needs Docker |
| [#16](https://github.com/psamusev/sitehop/issues/16) Keep saved profiles readable across versions | Read saved files so later versions can add fields, never overwrite an unreadable file, add a format version, and settle the bundle ID |
| [#17](https://github.com/psamusev/sitehop/issues/17) Don't interrupt logout, restart or shutdown | Ask about the browser only when the user quits SiteHop, not when macOS does |
| [#18](https://github.com/psamusev/sitehop/issues/18) Download the tunnel image up front and clean up leftover tunnels | A clear first start on a new Mac, and no containers left running after a crash or a deleted profile |
| [#20](https://github.com/psamusev/sitehop/issues/20) Show when domain changes still need a check or a relaunch | Mark a changed list as not saved, not checked, or not yet in the running browser, and make the next step the default button |
| [#19](https://github.com/psamusev/sitehop/issues/19) Check for updates | **Check for Updates…** against GitHub Releases, automatic checks opt-in; download stays manual |
| [#5](https://github.com/psamusev/sitehop/issues/5) Automatic builds and releases | GitHub Actions: tests on every push, and a Release button that sets the version, tags it and publishes the release |
| [#13](https://github.com/psamusev/sitehop/issues/13) Walk through the documentation | Read every page as a new user and a new contributor: correct, concise, easy to navigate, relevant to its reader |
| [#6](https://github.com/psamusev/sitehop/issues/6) Test the app by hand | Go through the whole app on a clean Mac account, other browsers and other Docker engines |
| [#7](https://github.com/psamusev/sitehop/issues/7) Release version 1.0.0 | The last step: run the **Release** workflow for 1.0.0 |

## After the first release

| Issue | What |
| --- | --- |
| [#8](https://github.com/psamusev/sitehop/issues/8) Find the extra hostnames a site needs | Record a browsing session and offer the hostnames that only load through the tunnel |
| [#9](https://github.com/psamusev/sitehop/issues/9) Keep the routing rules when SiteHop stops unexpectedly | Keep serving the PAC if SiteHop crashes or is force-quit |
| [#10](https://github.com/psamusev/sitehop/issues/10) Test servers in parallel | Bring **Test All Servers** down to about a minute |
| [#11](https://github.com/psamusev/sitehop/issues/11) WireGuard profiles, then running without Docker | WireGuard through Gluetun first, then a user-space WireGuard client with no Docker. OpenVPN keeps using Docker, because it has no maintained user-space client that serves a proxy |
| [#12](https://github.com/psamusev/sitehop/issues/12) Swift package with unit tests | Separate modules and Swift Testing unit tests, next to the end-to-end tests |
| [#14](https://github.com/psamusev/sitehop/issues/14) Route the current site through a profile in one click | From the menu bar, add the site in the browser's current tab to a profile and restart the browser to apply it |

## Out of scope

### Routing whole Mac apps

SiteHop routes websites in a browser. Sending whole native apps through a tunnel needs a signed Network Extension (a transparent proxy that sees which app opened each connection) and is a different product. If it happens, it will be a separate app and project rather than part of SiteHop.

### Safari and Firefox

Safari has no per-app proxy setting: routing it would mean changing the Mac-wide proxy settings, which SiteHop never does. Firefox ignores a proxy rules file given on the command line and would need its own profile with settings written into it. Neither is planned; SiteHop supports Chromium-based browsers. [Requirements](requirements.md) says so.
