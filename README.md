# SiteHop

Send chosen websites through another country's VPN, and leave everything else on your normal connection. A macOS app for Chromium-based browsers.

## Main idea

Some websites only work from certain countries: a streaming service shows "not available in your region", or a site answers with an error page. The usual fix is to switch your whole Mac to a VPN in that country. That slows down everything else, changes the location every other site sees, and has to be switched back afterwards. It also clashes with a VPN you already keep on, such as a work or privacy VPN.

SiteHop sends only the sites you list through another country's VPN, and nothing else:

- **Per site, not per Mac.** You list domains such as `example.com`. Those sites, and their subdomains, go through the VPN exit you choose; every other site and every other app keeps your normal connection and your existing VPN.
- **Several exits at once.** Each VPN profile you import has its own list, so one group of sites can leave through, say, Germany and another through Japan, at the same time.
- **Simple setup.** Import the `.ovpn` file or `.zip` your VPN provider gives you, type the domains, and click Launch. SiteHop starts the tunnels, checks that each listed site actually loads through them, and opens your browser with the rules. No system settings, browser extensions or proxy configuration to touch.
- **Keeps itself working.** VPN servers come and go and some sites block particular servers. SiteHop tests each server, switches to one that works when a site stops loading, and checks again every 10 minutes while it runs.

SiteHop works in Chromium-based browsers (Chrome, Edge, Brave, Vivaldi and others), either in your usual browser profile or in a separate one with its own logins. It routes websites in the browser, not whole Mac apps.

Under the hood, each VPN profile runs in its own [Gluetun](https://github.com/qdm12/gluetun) container with a local proxy, and the browser gets routing rules that send each listed domain to its profile's proxy. [How SiteHop works](docs/how-it-works.md) has the details.

## Get started

You need:

- macOS 13 or later on a Mac with Apple silicon;
- a Docker engine with `docker compose`, running: Docker Desktop, OrbStack, Colima or similar;
- a Chromium-based browser: Chrome, Edge, Brave, Vivaldi or another;
- an OpenVPN profile from your VPN provider (`.ovpn` or `.zip`), with its username and password if it uses them.

[Requirements](docs/requirements.md) has the full list and how to check each item.

1. Download the SiteHop `.zip` from the latest release on the project's GitHub **Releases** page, unzip it, and move **SiteHop** to your Applications folder.
2. Open SiteHop. Releases aren't signed with an Apple Developer ID yet, so macOS blocks the first open: go to **System Settings → Privacy & Security** and click **Open Anyway** next to the SiteHop message. Later opens work normally.
3. Click **Import…** and choose your `.ovpn` or `.zip`, then enter the username and password if the provider uses them.
4. Type the domains that should use this VPN, one per line, and click **Check Domains**. SiteHop starts the tunnel and shows in green which sites load through it.
5. Choose your browser and click **Launch**. The listed sites now go through the VPN; everything else doesn't.

Keep SiteHop running while you browse; quitting it stops the tunnels. [Using SiteHop](docs/usage.md) covers several profiles, servers, browser modes and the automatic checks.

No release has been published yet. Until then, build the app yourself as described under [Contributing](#contributing).

## Contributing

Besides the [Get started](#get-started) requirements, building needs the Xcode Command Line Tools (`xcode-select --install`), and the end-to-end tests need Node.js 24 or later. There are no other dependencies.

```sh
./build.sh                       # build bin/SiteHop.app
open bin/SiteHop.app             # run your build
npm test                         # end-to-end tests (Node.js 24+); no Docker or VPN needed
DEBUG=1 ./build.sh               # build with debug symbols
```

The sources are in [src/SiteHop/](src/SiteHop/), one file per concern, and the end-to-end tests in [tests/e2e/](tests/e2e/). [Development](docs/development.md) describes the layout, the build options, the tests and the editor setup.

Two rules for every change:

- **Keep credentials out of the project.** Never add VPN profiles, credentials, private keys, signed media URLs or raw browser logs to the repository or the app bundle. SiteHop stores them in `~/Library/Application Support/SiteHop`.
- **Keep the routing narrow.** Only listed domains and their subdomains may leave through a tunnel. Keep every local listener on loopback, and don't change the primary VPN, the browser's usual profile folder or the Mac's proxy settings.

## Documentation

| Page | What it covers |
| --- | --- |
| [Requirements](docs/requirements.md) | Everything SiteHop needs to run, and how to check it |
| [Using SiteHop](docs/usage.md) | The window step by step: profiles, domains, checks, servers, browsers, the 10-minute watch |
| [How SiteHop works](docs/how-it-works.md) | Routing rules, from VPN profile to tunnel, server lists, data on your Mac |
| [Command-line tools](docs/command-line.md) | Scripting and diagnosing tunnels without the window |
| [Troubleshooting](docs/troubleshooting.md) | Sites that don't load, slow exits, comparing routes by hand |
| [Development](docs/development.md) | Tools, project layout, build options, tests, editor and debugger setup |
| [Roadmap](docs/roadmap.md) | What the first public release needs, planned work after it, and what is out of scope |
| [Handoff for code agents](docs/handoff.md) | Current state, what is verified, rules to keep |
