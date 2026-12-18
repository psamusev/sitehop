# SiteHop

Send chosen websites through another country's VPN, and leave everything else on your normal connection. A macOS app for Chromium-based browsers.

Some websites only work from certain countries. The usual fix, switching your whole Mac to a VPN there, slows down everything else, changes the location every other site sees and clashes with a VPN you already keep on. SiteHop sends only the sites you list through another country's VPN:

- **Per site, not per Mac.** Sites such as `example.com`, with their subdomains, or [a whole zone](docs/usage.md#whole-zones) such as `*.com`, go through the VPN you choose; every other site and every other app keep your normal connection and your existing VPN.
- **Several VPNs at once.** Each VPN has its own list of sites, so some sites can leave through Germany and others through Japan at the same time.
- **Simple setup.** Add the `.ovpn` or `.zip` file your VPN provider gives you, type the sites, and open your browser. No system settings, browser extensions or proxy configuration to touch.
- **Keeps itself working.** SiteHop checks that each site opens through its VPN, switches to another server when one stops working, and checks again every 10 minutes and whenever the network changes.

![The SiteHop window: a VPN named Germany, connected through Frankfurt, with three sites that each show ✓](docs/images/window.png)

It runs in the menu bar and works in Chromium-based browsers (Chrome, Edge, Brave, Opera and others), in your usual browser profile or a separate one. Each VPN runs in its own [Gluetun](https://github.com/qdm12/gluetun) container, so it needs a Docker engine.

## Why SiteHop

A regular VPN app or OpenVPN client moves your whole Mac, usually to one country at a time, and often can't run alongside a VPN you already use. VPN browser extensions tie you to one provider and location, and some ask to read every site you open. SiteHop moves only the sites you list, through several countries at once, with compatible OpenVPN files from your provider. It also checks that each site actually opens through its VPN, and tries another server when a VPN is connected but the site still refuses it. In exchange it needs Docker and a Chromium-based browser. [SiteHop compared with other options](docs/comparison.md) has the details, including when another tool suits you better.

## Get started

You need:

- macOS 13 or later, on a Mac with Apple silicon or Intel;
- a Docker engine with `docker compose`, running: Docker Desktop, OrbStack, Colima or similar;
- a Chromium-based browser: Chrome, Edge, Brave, Vivaldi or another;
- an OpenVPN profile from your VPN provider (`.ovpn` or `.zip`), with its username and password if it uses them.

[Requirements](docs/requirements.md) has the full list and how to check each item.

1. Download the zip for your Mac from the [latest release](https://github.com/psamusev/sitehop/releases/latest), `apple-silicon` or `intel` (**Apple menu → About This Mac** shows which you have), unzip it, and move **SiteHop** to your Applications folder.
2. Open SiteHop. The first time, macOS stops it from opening: go to **System Settings → Privacy & Security**, click **Open Anyway** next to the SiteHop message, and confirm. Later opens work normally.
3. Click **Add VPN…** and choose your provider's `.ovpn` or `.zip`, then enter the username and password if the provider uses them.
4. Add the sites that should use this VPN: type a domain or paste a link and press **Return**. SiteHop connects the VPN and shows ✓ next to each site that opens through it.
5. Click **Open Chrome** (or the browser you chose in Settings). The listed sites now go through the VPN; everything else doesn't.

Keep SiteHop running while you browse; quitting it disconnects the VPNs. [Using SiteHop](docs/usage.md) covers the rest, including how to uninstall.

## Privacy

SiteHop has no account, analytics or tracking. It contacts the sites on your lists to check them, ipinfo.io or api.ipify.org through each VPN to show where it leaves from, Docker Hub for the tunnel software, and GitHub to check for updates. [Privacy](docs/usage.md#privacy) has the details, and [SECURITY.md](SECURITY.md) explains how your credentials are stored and how to report a security problem.

## Contributing

Contributions are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build and test, the rules every change must follow, and how to send a pull request. In short:

```sh
./build.sh                       # build bin/SiteHop.app
npm test                         # end-to-end tests (Node.js 24+); no Docker or VPN needed
```

## Documentation

For users:

- [Requirements](docs/requirements.md): what SiteHop needs, and how to check it
- [Comparison](docs/comparison.md): SiteHop compared with VPN apps, OpenVPN clients and browser extensions
- [Using SiteHop](docs/usage.md): VPNs, sites, the browser, Settings, uninstalling
- [Troubleshooting](docs/troubleshooting.md): sites that don't open, VPNs that don't connect
- [Changelog](CHANGELOG.md): what changed in each release
- [Security](SECURITY.md): reporting a vulnerability, how credentials are stored

For contributors:

- [CONTRIBUTING.md](CONTRIBUTING.md): how to send a change
- [Development](docs/development.md): building, testing, the command-line tools
- [How SiteHop works](docs/how-it-works.md): routing, tunnels, servers, stored data
- [AGENTS.md](AGENTS.md): build, test and rules for coding agents
- [Issues](https://github.com/psamusev/sitehop/issues): bugs and planned work, grouped into milestones

## License

SiteHop is released under the [MIT License](LICENSE). It isn't affiliated with any VPN provider, or with Docker or Gluetun.
