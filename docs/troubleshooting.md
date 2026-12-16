# Troubleshooting

What to do when a site doesn't open, a VPN doesn't connect, or the first start doesn't get going.

## A site shows ✗

VPN servers are sometimes slow. A ✗ that clears after **Check Again** was slowness, not a fault. A ✗ that stays, while the site opens over your normal connection, means the site doesn't open through this VPN's servers: SiteHop has already tried up to 5 of them. **Test All Servers** in Settings → Advanced tries every one; a VPN in another city or from another provider may work where these don't.

## A site shows ?

It answered with an error, such as 403, on every server SiteHop tried. Open it in the browser from SiteHop. If it works, or the pages that need it do, there is nothing to fix: its home page just has nothing to show. If it doesn't, the site probably blocks this VPN's servers; a VPN from another provider may work.

## A site shows ✓ but doesn't work in the browser

- Relaunch the browser from SiteHop: browsers read SiteHop's rules only when they start.
- Turn off any browser extension that controls proxy settings, such as another VPN extension.
- The page may load parts of itself from another domain. Add that domain as a site too.
- The site may place the VPN's server in another country than the one SiteHop shows. Try another server with **Switch Server**.

## A site opens without the VPN

While a VPN or SiteHop is off, its sites open over your normal connection. A page opened then may keep that connection, so reload it once the VPN is back. To have the sites not load instead, turn on **Block listed sites when their VPN is off** in Settings → Browser and relaunch the browser.

## "Couldn't connect."

**Show Details** has the reason. Usually the username or password is wrong (it is often not your account's login; right-click the VPN and choose **Change Username and Password…**), the provider's OpenVPN file has expired (download a new one, add it as a new VPN and move the sites to it), or the engine isn't running. "Another program or container already uses port 8888" means something else holds the VPN's local port; quit that program.

## Docker isn't found or isn't running

A banner with **How to Install** means SiteHop can't find the `docker` command or its Compose plugin; [Requirements](requirements.md) lists the options. If the engine is installed but stopped, SiteHop opens Docker Desktop, OrbStack or Rancher Desktop itself; start any other engine, such as Colima, yourself.

## The tunnel software doesn't download

The first start on a Mac downloads the Gluetun image (tens of megabytes), and the window shows "Downloading the tunnel software (first start only)…". If it fails, the message says which kind of failure it was:

- **No internet connection, or the registry can't be reached.** Connect, check that the VPN or proxy you use allows Docker Hub, and try again. To see the details, run `docker pull` in Terminal with the image named in SiteHop's [`gluetun/compose.yaml`](../gluetun/compose.yaml).
- **The registry refused it.** Docker Hub limits anonymous downloads per address. Wait a while, sign in with `docker login`, or try from another network.
- **It took longer than 10 minutes.** SiteHop gives up then. Check your connection and try again; a partly downloaded image continues where it stopped.

Once the image is on your Mac, later starts don't download it again.

## Containers left running

SiteHop removes its tunnels when you stop them or quit. After a crash or force quit, the containers named `sitehop-…` can stay; the next time SiteHop starts with the engine running, it removes those that no VPN with sites owns, such as one you removed. A VPN's own container is reused, not removed. To remove them by hand, run `docker compose ls --all --filter name=sitehop-` and then `docker compose -p <project> down`, or run the `--clean-up-tunnels` [command-line tool](development.md#command-line-tools).

## Report a bug

Choose **Copy Diagnostics** in the menu bar menu, or in the SiteHop menu while a window is open, and paste the report into your [bug report](https://github.com/psamusev/sitehop/issues/new?template=bug.yml). It says how SiteHop, Docker and each VPN are doing, how many sites work, and what happened lately, such as server switches and failed connections. VPNs and servers are numbers; passwords, VPN names, site names and server addresses are left out.

If SiteHop doesn't start, Terminal prints the same report:

```sh
/Applications/SiteHop.app/Contents/MacOS/SiteHop --diagnose
```

Add `--include-sites` if you're fine with sharing the names of your sites.

## Compare routes by hand

For the technically minded: whether a site answers through the VPN and directly. In Terminal, with the VPN's local port from **Show Details**:

```sh
url='https://example.com/'   # a site on the VPN's list
curl --noproxy '' --proxy http://127.0.0.1:8888 -LsS -o /dev/null -w '%{http_code}\n' "$url"
curl --noproxy '*' -LsS -o /dev/null -w '%{http_code}\n' "$url"
docker ps --filter label=com.docker.compose.service=gluetun   # one container per connected VPN
docker logs <container name> | tail -30
```

A site that blocks your region typically answers HTTP 200 through the VPN and 403 directly.
