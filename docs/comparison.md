# SiteHop compared with other options

Other tools can also put a website in another country. This page explains where SiteHop fits, and when something else suits you better. Products change: check a product's current features before you rely on this page.

## In short

SiteHop is for one situation: **a few websites need another country, and nothing else should change.** Your other sites, your other apps and a VPN you already keep on stay as they are. Several countries can work at once, each with its own sites, using compatible OpenVPN files from your provider.

For example: your work VPN stays on and keeps carrying your work apps and every site you haven't listed. A German site goes through a German VPN in SiteHop, and an American site through an American one, at the same time, with no switching and no browser extension. This works as long as your network and your work VPN allow the extra VPN connections.

If you want your whole Mac in another country, or apps other than the browser to move, a regular VPN app is simpler.

## Side by side

| Option | What moves | Several countries at once | Alongside a VPN you keep on | What you need |
| --- | --- | --- | --- | --- |
| **SiteHop** | The sites you list, with their subdomains, or whole zones such as `*.com`, in a Chromium-based browser | Yes, one list of sites per VPN | Designed for it, as long as that VPN allows it | A Docker engine, compatible OpenVPN files |
| **OpenVPN Connect** | The whole Mac | No, one connection at a time | Usually not: VPNs on one Mac clash over routes and DNS | OpenVPN files |
| **Tunnelblick** | The whole Mac, or address ranges you set up by hand | Possible, but every connection changes the Mac's own routes and DNS, so they can clash | Usually not, for the same reason | OpenVPN files |
| **A VPN provider's app** | The whole Mac; some leave chosen apps or addresses out. Windscribe's apps can also include or exclude chosen hostnames | No, one location at a time | Usually not | An account with that provider |
| **A VPN browser extension**, such as Proton VPN's | The browser: every site, or only chosen sites in some extensions | No, one location at a time | Yes, it only affects the browser | An account with that provider; some extensions ask to read every site you open |
| **Proxifier** and similar tools | Apps and hosts, by rule, to proxies you set up | Yes, with a proxy in each country | Yes | A proxy in each country; they don't set up VPNs themselves |
| **[Wayfork](https://github.com/fosteev/Wayfork)** | Chosen domains, apps or addresses, for every app | Yes, OpenVPN, WireGuard and others side by side | It takes over the Mac's default route and DNS while on | A privileged helper; macOS 14 or later, or Windows |
| **Doing it by hand** (a Gluetun container plus a PAC file) | Chosen sites in the browser | Yes | Yes | Writing and running it all yourself |

macOS has no built-in way to send chosen websites through a particular VPN. Its per-app VPN is meant for company-managed Macs.

## What SiteHop adds

- **Per site, not per Mac.** Only listed sites and their subdomains go through a VPN, or every site of a zone you list, such as `*.com`. Everything else, including other apps, keeps your normal connection and any VPN you already use.
- **Several countries at once.** Each VPN has its own list and runs in its own container, so some sites can go through Germany and others through Japan at the same time without the VPNs touching each other or the Mac's network.
- **Checks the sites, not just the VPN.** A VPN can be connected while a site still refuses its address: many sites block known VPN servers. SiteHop loads each listed site through its VPN and keeps the result per server. When a site stops working, it switches to another server, preferring ones where the sites passed before. It checks again every 10 minutes and after a network change, and while you're offline or Docker is stopped it waits instead of blaming the servers. [How SiteHop works](how-it-works.md) has the details.
- **Your provider's own files.** Compatible OpenVPN files from any provider work, without another account, subscription or extension.
- **No change to the Mac's network.** No change to macOS routes or system proxy settings, and no browser extension. Every local service listens only on your own Mac (`127.0.0.1`).
- **You choose what happens without the VPN.** While a VPN or SiteHop is off, its listed sites open over your normal connection, where they see your own address. Turn on **Block listed sites when their VPN is off** and they don't load in a browser opened by SiteHop instead, also after SiteHop quits or stops unexpectedly. Even then, SiteHop is not a system-wide kill switch: other apps, sites you haven't listed and a browser opened without SiteHop's rules use your normal connection.
- **Open source.** You can read exactly what it does and runs.

To check the sites, SiteHop also loads each one over your normal connection, where the site sees your own address. [Privacy](usage.md#privacy) lists every connection SiteHop makes.

## When something else suits you better

- **Other apps or the whole Mac should move:** SiteHop only routes the browser. Use your provider's app, an OpenVPN client or a tool such as Wayfork.
- **You use Safari or Firefox:** SiteHop works only in Chromium-based browsers ([Requirements](requirements.md) explains why).
- **You can't or don't want to run Docker:** each VPN runs in its own container, and a Docker engine on a Mac runs a small virtual machine that uses more memory and battery than a native client or a browser extension. Running without Docker is planned for WireGuard ([#11](https://github.com/psamusev/sitehop/issues/11)), not for OpenVPN.
- **Your provider only offers WireGuard:** SiteHop imports OpenVPN files only for now ([#11](https://github.com/psamusev/sitehop/issues/11)).
- **One location is enough and you already pay for it:** your provider's browser extension, if it can include only chosen sites, needs no Docker.
- **You change your lists all the time:** the browser reads the rules when it starts, so a new site needs a browser relaunch. SiteHop restores your tabs.
- **A site loads from many other hosts:** pages often load sign-in, video or API files from other hostnames, and each may need its own entry in the list ([#8](https://github.com/psamusev/sitehop/issues/8)).
- **You're on Linux or Windows:** SiteHop runs only on macOS. [#57](https://github.com/psamusev/sitehop/issues/57) collects interest in other platforms.
