# Using SiteHop

How to add VPNs and sites, open your browser through them, and remove SiteHop again. The [README](../README.md#get-started) has the short version.

In SiteHop you add a **VPN**: one OpenVPN profile from your VPN provider, with its own list of **sites**. Each site goes through its VPN; everything else keeps your normal connection.

![The SiteHop window: VPNs on the left, the selected VPN's sites on the right](images/window.png)

## Add a VPN

Click **Add VPN…** (or **+** under the list of VPNs) and choose the OpenVPN file from your provider: an `.ovpn` file or a `.zip`. Providers usually offer it under manual setup, router setup or OpenVPN. Enter the username and password if the provider uses them; they are often different from your account's login.

Right-click a VPN for:

- **Rename…**: the sites, credentials and servers stay.
- **Change Username and Password…**: reconnects with the new ones; the sites and servers stay.
- **Show Servers**: its servers in [Settings → Advanced](#settings).
- **Check Sites**: checks every site now.
- **Switch Server**: moves to another server that opens every site, for when one works but is slow.
- **Remove VPN…**: disconnects it and deletes it with its credentials, sites and servers. **−** under the list does the same.

Adding a file under a name that a VPN already has adds it as a new VPN, such as “Germany 2”.

## Add sites

Click the **Add a site** row, type a domain such as `example.com` or paste a link, and press **Return**. A site includes its subdomains, so `example.com` also covers `www.example.com` and `shop.example.com`. Remove a site with its **−**, or select it and press **Delete**. Every change is saved at once, and a VPN with no sites is off.

To fix a typo or narrow a site, such as `example.com` to `video.example.com`, edit it in place: double-click it, select it and press **Return**, or right-click it and choose **Edit**. Press **Return** or click elsewhere to save, or **Escape** to keep the site as it was. The edited site keeps its place and is checked again; the other sites keep their results.

SiteHop checks each new site by loading it through the VPN and over your normal connection:

| Status | Meaning |
| --- | --- |
| ✓ | The site opens through this VPN. |
| ✗ | It doesn't. The reason is under it, for example when the site doesn't open over your normal connection either and may be down. |
| ? | The site answers with an error, such as 403, on every server SiteHop tried. Some sites and file hosts do that at their home page and still work, others block VPNs, so try it in the browser. |
| Spinner | It is being checked. |
| Dashed circle | Not checked yet, or the VPN isn't connected. A [whole zone](#whole-zones) always shows it. |

If a page opens but parts of it don't work, the site probably loads them from another domain. Add that domain as a site too.

When two VPNs list overlapping sites, the more specific one wins: `shop.example.com` on one VPN beats `example.com` on another. The same site on two VPNs goes through the one higher in the list, and its row says so.

### Whole zones

To send every site of a zone through a VPN, type it with `*.` or `.` in front, such as `*.com`, `*.org` or `.net`: the list shows it as `*.net`. `com` alone isn't accepted, so a typo can't become a zone. For zones in other alphabets, type the encoded form, such as `*.xn--ses554g` for .网址.

- A site listed on another VPN still goes through that VPN, because the more specific entry wins.
- A zone has no page of its own, so SiteHop doesn't check it and it never starts a server switch. With only zones on a VPN, SiteHop checks just that the VPN connects. To have it notice when sites stop opening, add one of them, such as `example.com`, next to the zone.
- Only the last part of an address is a zone. `*.example.com` means the same as `example.com`, and `co.uk` counts as a single site, which SiteHop checks and which usually fails.

A zone sends far more through the VPN than a few sites do. All its sites share that VPN's speed and data allowance, and parts of other pages that come from the zone, such as scripts or videos, go through it too. If you need only a few sites, list them instead.

## Find a site

Type in **Search all sites** at the top right, or press **⌘F**, to search the sites of every VPN at once. The matching sites show under their VPN, with their status. Click one to go to it in its VPN; with a single match, **Return** does the same. **Escape** ends the search.

Type a whole address or paste a link to see where your browser sends it: "www.example.com goes through “Germany”, because of example.com." or "Not routed: www.example.com uses your normal connection." The list then also shows the sites and [zones](#whole-zones) that cover that address. A browser opened before you last changed your sites keeps its old rules until you relaunch it.

## Checks and servers

The line under the VPN's name says how it is doing: "Connected through Frankfurt, DE." names the place its traffic leaves from, "2 sites don't open." means something to look at, and "Couldn't connect." comes with **Try Again**.

SiteHop checks every site when a VPN connects and every 10 minutes while it runs. When you add a site, it checks only that one; the others keep their results, and removing a site checks nothing. When a site stops opening, SiteHop switches the VPN to another server by itself, trying up to 5, and keeps the first one that opens every site. Your VPN stays in use while the others are tested. It leaves the server alone when the site doesn't open over your normal connection either, because then the site itself is probably down. A site marked ? doesn't count as failing. While a site fails, **Check Again** next to the VPN's state checks again now.

When your Mac loses its network, each VPN says **Offline** and the checks wait, so a missing network isn't taken for a failing site or server. When the network comes back, when you join another network, and when the Mac wakes from sleep, each VPN reconnects and checks its sites again.

If Docker stops while your VPNs run, for example when you quit Docker Desktop, each VPN says **Docker isn’t running** and nothing switches servers. SiteHop doesn't start Docker again by itself: when you start it, the VPNs reconnect, and **Try Again** starts it for you.

**Show Details** opens the technical log: the server, each site's result and each step of a server switch. **Copy** copies it. It holds site names and server addresses, so for a bug report use [**Copy Diagnostics**](troubleshooting.md#report-a-bug) instead.

## Open the browser

The button at the bottom opens the browser chosen in [Settings](#settings) with SiteHop's rules: **Open Google Chrome**, for example. It is greyed out until every site has been checked.

Browsers read the rules only when they start. So when the browser already runs without the current rules, the button reads **Relaunch *browser***, with a line saying why. Relaunching quits the browser and opens it again with your tabs. When the browser already uses the current rules, there is no button.

With no supported browser installed, a note says so in place of the button. [Requirements](requirements.md) lists the browsers that work.

## The menu bar

![The menu bar menu: each VPN's state, the browser, and SiteHop's commands](images/menu.png)

SiteHop lives in the menu bar. Its icon is green when every VPN works, orange while something is connecting or being checked, red when a site doesn't open or a VPN couldn't connect, and grey when nothing runs. The menu shows each VPN's state (click one to open it in the window), the same browser button as the window, **Open SiteHop…**, **Settings…**, **Check for Updates…**, **Copy Diagnostics** (a report for [bug reports](troubleshooting.md#report-a-bug)) and **Quit SiteHop**.

The window opens the first time you start SiteHop. After that SiteHop starts in the menu bar with its VPNs connected, and closing the window leaves it running there. Only one SiteHop runs at a time: opening another copy, such as one left in Downloads, brings the running one's window forward instead.

## Quitting

**Quit SiteHop** (or **⌘Q** while the window is in front) disconnects the VPNs. Keep SiteHop running while you browse: once it quits, the sites on its lists open over your normal connection in a browser it opened, or don't load if you [block them](#settings). So if that browser is still open, SiteHop asks about it first:

- **Your usual profile:** **Relaunch *browser*** (the default) opens it again with your tabs and without the rules. **Quit *browser*** closes it. **Leave It Running** keeps it as it is, with the rules, until you relaunch it yourself. When you open SiteHop again, it recognises that browser, and the sites go through the VPNs in it again.
- **A separate SiteHop profile:** **Quit Both** (the default) closes it; its logins stay for the next time. **Leave It Running** keeps it open.

Logging out, restarting or shutting down your Mac asks nothing.

## Settings

Open Settings with **⌘,** or **Settings…** in the menu. Changes take effect at once.

- **General:** **Open at Login**, automatic update checks, and the version you run with **Check Now**.
- **Browser:** which browser SiteHop opens, and with which profile:
  - **Your usual profile:** your own tabs, logins and extensions, with the rules added. Turn off any other extension that controls the browser's proxy settings.
  - **A separate SiteHop profile:** a second copy of the browser next to your usual one, with its own logins and no extensions. Sign in to the sites there once and the logins are kept.

  A change applies the next time SiteHop opens the browser. If your usual profile has SiteHop’s rules then, it relaunches without them first, with its tabs.

  **Block listed sites when their VPN is off** decides what listed sites do while their VPN or SiteHop is off. It is off at first: the sites open over your normal connection, where they see your own address, and go through the VPN again within about 10 seconds of it coming back. Turn it on and they don't load in that browser until the VPN is back. A change needs a relaunch of the browser; the window offers it. With either choice, a site may not load while its VPN is still connecting.
- **Advanced:** each VPN's servers. Only ticked servers are used. **Test All Servers** checks every server with the VPN's sites and ticks those where every site opens. The VPN stays in use meanwhile, unless its plan allows only one connection, and keeps its server if that one passes. You rarely need this.

  **Servers to test at once** is 2 at first and applies to every VPN, also when SiteHop switches servers by itself. More servers make a long list go faster: 57 servers take about 10 minutes with 2 and about 7 with 3. A change counts from the next test on.

Each server under test, also when SiteHop switches by itself, uses one more connection to your VPN provider next to the one in use. Plans allow a limited number of connections, and your other devices count too. If your plan allows fewer than SiteHop tries, it notices, tests fewer servers at once and blames no server for it. If your plan allows no further connection, SiteHop notices, and pauses the VPN while it tests: its sites then behave as when the VPN is off, and the VPN connects again at the end. No server is blamed for the refused tests. SiteHop remembers this for a week, or until you change the VPN’s profile or login. To keep the VPN in use during tests, leave at least one of your plan’s connections free.

## Updates

SiteHop doesn't update itself. **Check for Updates…** tells you whether a newer version exists, and **Download…** opens its release page. You can also let SiteHop check once a day: it asks after you first open the browser, and the setting is in Settings → General.

To install a new version, quit SiteHop, replace it in your Applications folder with the new one and open it. The first open needs **Open Anyway** again, as when you [installed it](../README.md#get-started). Your VPNs, sites and settings are kept.

## Privacy

SiteHop has no account, analytics or tracking, and sends nothing to its author. It connects to:

- **The sites on your lists**, to check them, through the VPN and over your normal connection, where the site sees your own address.
- **ipinfo.io** (or api.ipify.org), through each VPN, to show where its traffic leaves from.
- **Your system's DNS**, to find your provider's servers.
- **Docker Hub**, to download the tunnel software the first time.
- **GitHub**, only to check for updates. GitHub sees your IP address and SiteHop's version; nothing else is sent.

**Video calls can show your own address.** Browsers send [WebRTC](https://en.wikipedia.org/wiki/WebRTC) traffic, used for calls and some live video, around the rules, because an HTTP proxy can't carry it. So a site that uses WebRTC, or only asks the browser for it, can see your own address even while its VPN is on. The pages themselves still go through the VPN. If that matters to you, set the browser to keep WebRTC to the proxy: Brave has **WebRTC IP handling policy** in its privacy settings, and for other browsers there are extensions that do it. Calls may stop working in every site then.

Other programs on your Mac can see the sites on your lists in the browser's launch arguments while it runs.

The tunnel software, [Gluetun](https://github.com/qdm12/gluetun), also makes its own connections through the VPN, such as DNS lookups; see the [Gluetun wiki](https://github.com/qdm12/gluetun-wiki).

## Uninstalling

1. Turn off **Open at Login** in Settings → General, then quit SiteHop.
2. Move **SiteHop** from your Applications folder to the Bin.
3. Delete the folder `~/Library/Application Support/SiteHop`: in Finder choose **Go → Go to Folder…** and paste the path. It holds your VPNs with their credentials, and the separate browser profile.
4. Delete SiteHop's remembered choices, such as the browser, in Terminal:

   ```sh
   defaults delete io.github.psamusev.sitehop
   ```

5. Remove the tunnel software from Docker, unless you use Gluetun yourself: `docker image ls qmcgaw/gluetun` lists it, and `docker image rm <image id>` removes it.

If you forgot step 1, remove SiteHop in **System Settings → General → Login Items**.

See [Troubleshooting](troubleshooting.md) when something doesn't work, and [How SiteHop works](how-it-works.md) for what happens behind the window.
