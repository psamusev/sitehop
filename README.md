# SiteHop

Send chosen websites through another country's VPN, and leave everything else on your normal connection. A macOS app for Chromium-based browsers.

Some websites only work from certain countries. The usual fix, switching your whole Mac to a VPN there, slows down everything else, changes the location every other site sees and clashes with a VPN you already keep on. SiteHop sends only the sites you list through another country's VPN:

- **Per site, not per Mac.** Sites such as `example.com`, with their subdomains, go through the VPN you choose; every other site and every other app keep your normal connection and your existing VPN.
- **Several VPNs at once.** Each VPN has its own list of sites, so some sites can leave through Germany and others through Japan at the same time.
- **Simple setup.** Add the `.ovpn` or `.zip` file your VPN provider gives you, type the sites, and open your browser. No system settings, browser extensions or proxy configuration to touch.
- **Keeps itself working.** SiteHop checks that each site opens through its VPN, switches to another server when one stops working, and checks again every 10 minutes.

It runs in the menu bar and works in Chromium-based browsers (Chrome, Edge, Brave, Opera and others), in your usual browser profile or a separate one. Each VPN runs in its own [Gluetun](https://github.com/qdm12/gluetun) container, so it needs a Docker engine.

## Get started

You need:

- macOS 13 or later on a Mac with Apple silicon;
- a Docker engine with `docker compose`, running: Docker Desktop, OrbStack, Colima or similar;
- a Chromium-based browser: Chrome, Edge, Brave, Vivaldi or another;
- an OpenVPN profile from your VPN provider (`.ovpn` or `.zip`), with its username and password if it uses them.

[Requirements](docs/requirements.md) has the full list and how to check each item.

1. Download the SiteHop `.zip` from the [latest release](https://github.com/psamusev/sitehop/releases/latest), unzip it, and move **SiteHop** to your Applications folder.
2. Open SiteHop. macOS blocks the first open, because releases aren't signed with an Apple Developer ID yet: go to **System Settings → Privacy & Security** and click **Open Anyway** next to the SiteHop message.
3. Click **Add VPN…** and choose your provider's `.ovpn` or `.zip`, then enter the username and password if the provider uses them.
4. Add the sites that should use this VPN: type a domain or paste a link and press **Return**. SiteHop connects the VPN and shows ✓ next to each site that opens through it.
5. Click **Open Chrome** (or the browser you chose in Settings). The listed sites now go through the VPN; everything else doesn't.

Keep SiteHop running while you browse; quitting it disconnects the VPNs. [Using SiteHop](docs/usage.md) covers the rest, including how to uninstall.

No release has been published yet. Until then, build the app yourself as described under [Contributing](#contributing).

## Contributing

Contributions are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build and test, the rules every change must follow, and how to send a pull request. In short:

```sh
./build.sh                       # build bin/SiteHop.app
npm test                         # end-to-end tests (Node.js 24+); no Docker or VPN needed
```

## Documentation

| Page | What it covers |
| --- | --- |
| [Requirements](docs/requirements.md) | Everything SiteHop needs to run, and how to check it |
| [Using SiteHop](docs/usage.md) | The menu bar, the window and Settings step by step, updates, privacy and uninstalling |
| [How SiteHop works](docs/how-it-works.md) | Routing rules, from OpenVPN profile to tunnel, server lists, data on your Mac |
| [Command-line tools](docs/command-line.md) | Scripting and diagnosing tunnels without the window |
| [Troubleshooting](docs/troubleshooting.md) | Sites that don't load, slow exits, comparing routes by hand |
| [Development](docs/development.md) | Tools, project layout, build options, tests, editor and debugger setup |
| [Roadmap](docs/roadmap.md) | What the first public release needs, planned work after it, and what is out of scope |
| [Changelog](CHANGELOG.md) | What changed in each release |

## License

SiteHop is released under the [MIT License](LICENSE).
