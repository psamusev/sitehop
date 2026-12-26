# Changelog

All notable changes to SiteHop are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.0] - 2026-12-26

### Added

- **Whole zones.** Type a zone such as `*.com`, `*.org` or `.net` in **Add a site** to send every site in it through a VPN. A zone isn't checked and never makes SiteHop switch servers; a site listed on another VPN still goes through that one.
- **Block listed sites when their VPN is off**, in Settings → Browser, keeps listed sites from loading while their VPN or SiteHop is off.
- **Edit a site in place.** Double-click a site, press **Return** on it or right-click it and choose **Edit** to change it, for example to fix a typo, without removing it and adding it again. Only the edited site is checked again.
- **Search every VPN's sites** with the field at the top right of the window, or **⌘F**. Type a whole address or paste a link to see which VPN it goes through, or that it uses your normal connection. `--which` answers the same in Terminal.
- **Copy Diagnostics**, in the app menu and the menu bar menu, copies a report for bug reports: the state of SiteHop, Docker, each VPN and its sites, and recent events. It has no passwords, VPN names, site names or server addresses. `--diagnose` prints the same report in Terminal.

### Changed

- **Servers are tested 2 at a time**, by **Test All Servers** and by server switches, so a long list takes about half as long. **Servers to test at once** in Settings → Advanced sets 1 to 5. Each uses one more connection to your VPN provider; if your plan allows fewer, SiteHop tests fewer at once instead of blaming the servers.
- A site that isn't checked yet shows a dashed circle instead of a dash, so it isn't taken for a remove button.
- **Your VPN stays in use while SiteHop tests other servers**, for a server switch as well as **Test All Servers**. Each server is tested in a temporary container of its own, and the VPN moves at most once, at the end. After **Test All Servers** it keeps its server if that one passed. A test uses one more connection to your VPN provider; if your plan doesn’t allow it, SiteHop notices and pauses the VPN during tests instead of blaming the servers.
- Listed sites now open over your normal connection while their VPN or SiteHop is off, instead of not loading, and go through the VPN again within about 10 seconds of it coming back. To keep them from loading, as before, turn on the new setting.
- On macOS 26 and later, SiteHop's windows and controls have the current macOS look. The downloads are now built with the macOS 27 SDK.

### Fixed

- The browser keeps SiteHop's rules after SiteHop quits, crashes or is force-quit. It now gets the rules themselves when it starts, instead of loading them from SiteHop, and no longer loses them after a network change.
- SiteHop recognises a browser that still has its rules after **Leave It Running** or a crash: it no longer offers to add them again while they are current, asks about that browser when you quit, and doesn't give a new VPN a port that browser still uses for a removed one.
- An open update message no longer holds up the checks and server switches.
- Adding a site no longer checks the sites that already have results again, also when the new site makes SiteHop switch servers. A server that has just passed a switch or **Test All Servers** isn't checked a second time.
- Adding a link that holds another link, such as `example.com/login?next=https://other.example`, adds the first site instead of the second.
- A site whose home page answers 404, as file and API hosts often do, no longer counts as failing. One that answers with an error such as 403 on every server tried shows **?** instead of ✗, and no longer keeps servers from passing or makes SiteHop switch again.
- A VPN whose server stops working moves to another ticked server when it reconnects, instead of trying the same one again and again. Servers are marked as failed only once another one connects.
- When Docker stops during a server test, the test ends and no server is marked as failed, unticked or removed for it.
- "Docker isn't running" goes away by itself once Docker is back, also with engines that have no app.
- Changing a server's tick during a test no longer leaves the VPN stuck on "testing servers…", and a tick always changes the server it is next to.
- **Test All Servers** leaves the tick of a server that it couldn't test.
- Quitting right after a VPN stopped waits until its container is gone.
- Quitting or stopping a VPN no longer waits up to 2 minutes for Docker to answer.
- Server results are no longer lost when the app and a command-line tool store them at the same moment.
- Renaming a VPN to a name that starts with dots and spaces no longer hides it.

### Security

- **OpenVPN profiles and zips are checked more strictly**, when you add a VPN and each time it connects. We recommend this update to everyone, especially if you add profiles from sources you don't fully trust. If a VPN you added earlier is refused, get a new profile from your provider.

## [1.0.0] - 2026-12-11

### Added

- The first release of SiteHop, a menu bar app that sends the sites you list through another country's VPN and leaves everything else, other apps included, on your normal connection.
- Several VPNs at once, each with its own list of sites. Add your provider's OpenVPN file (`.ovpn` or `.zip`); each VPN runs in its own [Gluetun](https://github.com/qdm12/gluetun) container on any Docker engine.
- Runs on Macs with Apple silicon or Intel, with a separate download for each.
- Works in Chromium-based browsers (Chrome, Edge, Brave, Vivaldi, Opera, Arc and others), with your usual browser profile or a separate one, and changes no system or browser settings.
- Checks that each site opens through its VPN, switches to another server when one stops working, and checks again every 10 minutes, after a network change and after sleep. While the network or Docker is gone, the VPNs wait for it instead of blaming their servers.
- A small window for VPNs and sites, a Settings window, Open at Login, and opt-in checks for updates.
- Command-line tools for scripting and diagnosing tunnels.

[Unreleased]: https://github.com/psamusev/sitehop/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/psamusev/sitehop/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/psamusev/sitehop/releases/tag/v1.0.0
