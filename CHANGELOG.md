# Changelog

All notable changes to SiteHop are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

The first public release will be 1.0.0. Until then, this section lists what it contains.

### Added

- Send chosen websites through another country's VPN and leave everything else on your normal connection. It works in any Chromium-based browser (Chrome, Edge, Brave, Vivaldi, Opera, Arc and others), through a proxy rules (PAC) file served on loopback, with nothing to change in macOS or the browser.
- Several VPNs at once, each with its own list of sites and its own tunnel, so different sites can leave through different countries. A site lists its subdomains too; when two VPNs list the same site, the first one in the sidebar wins and the site's row says so.
- **Add VPN…** imports an OpenVPN profile from your provider (`.ovpn`, or a `.zip` with its certificate files) and its username and password. Each VPN runs in its own [Gluetun](https://github.com/qdm12/gluetun) container on any Docker engine that the `docker` command reaches: Docker Desktop, OrbStack, Colima, Rancher Desktop or a remote one. A VPN can be renamed or removed; to change its credentials, add its file again under the same name.
- A menu bar app. The icon is green when every connected VPN works, orange while one is connecting, checking or switching servers, red when a site doesn't open or a VPN couldn't connect, and grey when nothing runs. Its menu lists each VPN with its state, and offers **Open *browser*** or **Relaunch *browser***, **Open SiteHop…**, **Settings…**, **Check for Updates…** and **Quit SiteHop**. While the window or Settings is open, SiteHop is also in the Dock and **⌘-Tab**, with its menus at the top of the screen and the usual shortcuts.
- A small main window. A sidebar of VPNs with a status dot each, **+** and **−** under it, and **Rename…**, **Show Servers**, **Check Sites** (**⌘R**), **Switch Server** and **Remove VPN…** on right-click. The selected VPN's state in plain words, such as "Connected through Frankfurt, DE.". Its sites with ✓, ✗ and the reason, a spinner or a dash, and an **Add a site** row that takes a domain or a pasted link. Each change is saved and checked at once. One button at the bottom, only when there is something to do: **Open *browser***, or **Relaunch *browser*** with the reason when the browser runs with old rules. **Show Details** has the technical log, with **Copy** for bug reports.
- Site checks through the VPN and over your normal connection: when a VPN connects, when a site is added, after a server switch, every 10 minutes, and on demand with **Check Sites** or, while a site fails, **Check Again**. Results are kept per site and server, so an edit checks only the new sites.
- Server lists per VPN, from the host names in its OpenVPN profile. When a site stops opening, SiteHop switches to another ticked server by itself, up to 5 of them, and leaves the server alone when the site doesn't open over your normal connection either. **Switch Server** does the same on request, and the header shows where the traffic leaves from.
- A **Settings** window (**⌘,**). General: **Open at Login** (a system login item), automatic update checks, the version and **Check Now**. Browser: which browser, with your usual profile (tabs restored) or a separate SiteHop profile with its own logins. Advanced: each VPN's servers, with ticks, **Test All Servers** and **Test Again**.
- Quitting SiteHop removes every container and network, and first asks about a browser it started, which would otherwise keep rules pointing at stopped VPNs: relaunch it without them, quit it, or leave it running. Logging out, restarting or shutting down asks nothing and doesn't hold macOS up.
- A clear first start: the window explains what SiteHop does, and the tunnel software downloads as its own step with a status line and a message that says whether the connection, the registry or the time limit is at fault. SiteHop checks for the `docker` command and its Compose plugin when it starts and comes to the front, and says what is missing with **How to Install**. Tunnels left behind by a crash or a removed VPN are removed at the next start.
- **Check for Updates…** looks at the latest GitHub release and always answers. Automatic checks, at most once a day, are off until you allow them. Nothing is downloaded or installed for you.
- Credentials, certificates and keys are readable only by you and kept out of Time Machine and other backups. Saved files carry a format version and are written atomically; a file that can't be read is moved aside rather than overwritten.
- Command-line tools for scripting and diagnosing tunnels without the window.
- GitHub Actions: build and tests on every pull request, and a **Release** button that sets the version, updates this changelog, tags it and publishes the zipped app with its SHA-256 checksum.

[Unreleased]: https://github.com/psamusev/sitehop/commits/main
