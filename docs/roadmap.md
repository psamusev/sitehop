# SiteHop roadmap

Where SiteHop is going, and what it won't do. Each item is a [GitHub issue](https://github.com/psamusev/sitehop/issues) with the details.

## Planned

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
