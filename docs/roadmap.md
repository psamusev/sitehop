# SiteHop roadmap

The plan for SiteHop. The [README](../README.md) describes what the app does today. The work itself is tracked in [GitHub issues](https://github.com/psamusev/sitehop/issues), where each issue has the details; this page gives the overview and the decisions behind it.

## First public release (1.0.0)

Version 1.0.0 is the first public release: the repository becomes public and the first build appears on GitHub Releases at the same time. It doesn't wait for Apple Developer ID signing, so the first open needs the **Open Anyway** step that [Requirements](requirements.md) describes; signing and notarization can come in any later release. The features are done and listed under **Unreleased** in the [changelog](../CHANGELOG.md). What is left is in the [1.0.0 milestone](https://github.com/psamusev/sitehop/milestone/1):

| Issue | What |
| --- | --- |
| [#13](https://github.com/psamusev/sitehop/issues/13) Walk through the documentation | Read every page as a new user and a new contributor: correct, concise, easy to navigate, relevant to its reader |
| [#6](https://github.com/psamusev/sitehop/issues/6) Test the app by hand | Go through the whole app on a clean Mac account, other browsers and other Docker engines |
| [#1](https://github.com/psamusev/sitehop/issues/1) Prepare the repository to go public | No secrets in the history, author emails, licence, README, repository settings, contributor files |
| [#7](https://github.com/psamusev/sitehop/issues/7) Release version 1.0.0 | The last step: run the **Release** workflow for 1.0.0 |

## After the first release

| Issue | What |
| --- | --- |
| [#8](https://github.com/psamusev/sitehop/issues/8) Find the extra hostnames a site needs | Record a browsing session and offer the hostnames that only load through the VPN |
| [#9](https://github.com/psamusev/sitehop/issues/9) Keep the routing rules when SiteHop stops unexpectedly | Keep serving the proxy rules if SiteHop crashes or is force-quit |
| [#10](https://github.com/psamusev/sitehop/issues/10) Test servers in parallel | Bring **Test All Servers** down to about a minute |
| [#11](https://github.com/psamusev/sitehop/issues/11) WireGuard profiles, then running without Docker | WireGuard through Gluetun first, then a user-space WireGuard client with no Docker. OpenVPN keeps using Docker, because it has no maintained user-space client that serves a proxy |
| [#12](https://github.com/psamusev/sitehop/issues/12) Swift package with unit tests | Separate modules and Swift Testing unit tests, next to the end-to-end tests |
| [#14](https://github.com/psamusev/sitehop/issues/14) Route the current site through a VPN in one click | From the menu bar, add the site in the browser's current tab to a VPN and relaunch the browser to apply it |
| [#43](https://github.com/psamusev/sitehop/issues/43) Route a whole domain zone through a VPN | Accept `*.ru` to send every site in a zone through one VPN |

## Out of scope

### Routing whole Mac apps

SiteHop routes websites in a browser. Sending whole native apps through a tunnel needs a signed Network Extension (a transparent proxy that sees which app opened each connection) and is a different product. If it happens, it will be a separate app and project rather than part of SiteHop.

### Safari and Firefox

Neither can take per-browser proxy rules the way SiteHop sets them; [Requirements](requirements.md) explains why. SiteHop supports Chromium-based browsers.
