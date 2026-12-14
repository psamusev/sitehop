# SiteHop compared with other options

Other tools can also put a website in another country. This page explains where SiteHop fits, and when something else suits you better. Products change: check a product's current features before you rely on this page.

## In short

SiteHop is for one situation: **a few websites need another country, and nothing else should change.** Your other sites, your other apps and a VPN you already keep on all stay as they are. Several countries can work at once, each with its own sites, using the OpenVPN files your provider already gives you.

If you want your whole Mac in another country, or apps other than the browser to move, a regular VPN app is simpler.

## Side by side

| Option | What moves to the other country | Several countries at once | Works alongside a VPN you already keep on | What you need |
| --- | --- | --- | --- | --- |
| **SiteHop** | Only the sites you list, with their subdomains, in a Chromium-based browser | Yes, one list of sites per VPN | Yes | A Docker engine, OpenVPN files from your provider |
| **An OpenVPN client** (OpenVPN Connect, Tunnelblick) | The whole Mac, or the IP address ranges you set up by hand | Not usually | Usually not: two VPNs on one Mac clash over routes and DNS | The same OpenVPN files |
| **A VPN provider's app** | The whole Mac; some apps leave chosen apps or addresses out (split tunnelling), where macOS supports it | No, one location at a time | Usually not | An account with that provider |
| **A VPN browser extension** | The browser, or sometimes chosen sites | Not usually | Yes, it only affects the browser | An account with that provider; the extension can usually see every page you open |
| **A proxy-switcher extension with your own proxies** | Chosen sites in the browser | Yes, if you have a proxy in each country | Yes | Proxies in each country, which OpenVPN files don't give you |
| **Doing it by hand** (a Gluetun container plus a PAC file) | Chosen sites in the browser | Yes | Yes | Writing and running it all yourself |

macOS itself has no setting that sends chosen websites through a VPN. Its per-app VPN is meant for company-managed Macs.

## What SiteHop adds

- **Per site, not per Mac.** Only listed sites and their subdomains go through a VPN. Everything else, including other apps, keeps your normal connection and any VPN you already use.
- **Several countries at once.** Each VPN has its own list, so some sites can go through Germany and others through Japan at the same time.
- **Your provider's own files.** Any OpenVPN provider works, without another account, subscription or extension.
- **It keeps itself working.** SiteHop checks that each site opens through its VPN, switches to another server when one stops working, and checks again every 10 minutes and after a network change. Doing it by hand gives you the routing, but not this.
- **Nothing on your Mac changes.** No system proxy settings, no change to the Mac's routes, no browser extension. Every local service listens only on your own Mac (`127.0.0.1`).
- **A listed site never falls back to your normal connection.** If its VPN is down, the site doesn't load, rather than quietly showing your real location.

## When something else suits you better

- **Other apps or the whole Mac should move:** SiteHop only routes the browser. Use your provider's app or an OpenVPN client.
- **You use Safari or Firefox:** SiteHop works only in Chromium-based browsers ([Requirements](requirements.md) explains why).
- **You can't or don't want to run Docker:** each VPN runs in its own container. Running without Docker is planned for WireGuard ([#11](https://github.com/psamusev/sitehop/issues/11)), not for OpenVPN.
- **Your provider only offers WireGuard:** SiteHop imports OpenVPN files only for now ([#11](https://github.com/psamusev/sitehop/issues/11)).
- **You change your lists all the time:** the browser reads the rules when it starts, so a new site needs a browser relaunch. SiteHop restores your tabs.
- **You're on Linux or Windows:** SiteHop runs only on macOS. [#57](https://github.com/psamusev/sitehop/issues/57) collects interest in other platforms.
