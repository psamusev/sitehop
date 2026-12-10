# Using SiteHop

The window, step by step. The [README](../README.md#get-started) has the short version.

SiteHop lives in the menu bar, like most VPN apps: an icon at the top right of the screen and no Dock icon. The window answers one question: which sites go through which VPN, and do they work? Choices you make once, such as the browser, are in [Settings](#settings). The window opens the first time you start SiteHop and whenever there is no VPN; after that SiteHop starts in the menu bar with its VPNs connected, and you open the window from the menu. While the window or Settings is open, SiteHop is also in the Dock and in **⌘-Tab**, and its menus (SiteHop, Edit, Window, Help) are at the top of the screen; closing the last of them takes it back to the menu bar only. **Help → SiteHop Help** opens this page.

In SiteHop, the thing you add is a **VPN**: one OpenVPN profile from your provider, with its own list of **sites**. ("Profile" in Settings means the browser profile.)

**The menu bar icon** shows the state of all VPNs together:

| Colour | Meaning |
| --- | --- |
| Green | Every connected VPN works: its sites open through it. |
| Orange | A VPN is connecting, its sites are being checked, or servers are being switched. Orange wins while anything is in progress. |
| Red | A site doesn't open, or a VPN couldn't connect. |
| Grey | Nothing runs: no VPN has sites, or none is connected. |

**The menu** starts with a line per VPN with its dot and state, such as "Work: every site works". Click one of these lines to open the window on it. Hold the pointer over the icon for the state of all VPNs in words. Then the menu offers:

- **Open *browser*** / **Relaunch *browser*** does what the window's button does, and is available under the same conditions (and not while SiteHop is quitting or asking about the browser). Under **Relaunch**, a grey line says why: so the sites go through the VPNs. If it fails, the window opens with the message. When the browser already runs with SiteHop's current rules, the menu shows a greyed-out, ticked "*Browser* uses the VPNs" instead. With no supported browser installed it shows a greyed-out **Open Browser**, with "No supported browser installed" under it.
- **Open SiteHop…** brings the window to the front.
- **Settings…** opens [Settings](#settings), where Open at Login, automatic update checks and the version are.
- **Check for Updates…** looks for a newer version now and always answers: that SiteHop is up to date, that a new version is available (with the first lines of its release notes and **Download…**), or why it couldn't check. It is also in the SiteHop menu at the top left while the window is in front. When a newer version is known, the menu starts with **SiteHop *X.Y.Z* is available**, the first lines of its notes and **Download…**.
- **Quit SiteHop** disconnects the VPNs and asks about the browser, as described in step 9.

Checking sites and switching servers are about one VPN, so they are in the window, on the VPN's right-click menu.

Closing the window leaves SiteHop running in the menu bar; quit it from the menu (or **⌘Q** while the window is in front). While the window is in front, the usual shortcuts work: **Return** adds the site you typed, **Delete** removes the selected site, **⌘O** adds a VPN, **⌘R** checks the selected VPN's sites, **⌘,** opens Settings, **⌘W** closes the window and **⌘M** minimises it.

1. Check the [requirements](requirements.md) and keep your usual network connection up.
2. Open SiteHop: from your Applications folder when you downloaded a release (see [Get started](../README.md#get-started)), or `bin/SiteHop.app` when you [built it yourself](development.md#run-from-source). Click **Add VPN…** (or **⌘O**, or **+** under the list of VPNs) and choose your provider's OpenVPN file, an `.ovpn` or a provider's `.zip`. Enter the username and password if the provider uses them. If the zip holds several OpenVPN profiles, pick one. Add more VPNs the same way. SiteHop doesn't edit a VPN: to change its credentials or other settings, add its file again under the same name. That replaces what the provider supplied and keeps the VPN's sites.
3. **The VPNs** are in the sidebar, each with a dot in the menu bar's colours. **+** adds one and **−** removes the selected one after asking. Right-click a VPN for **Rename…**, **Show Servers** (Settings → Advanced on that VPN), **Check Sites**, **Switch Server** and **Remove VPN…** (also in the SiteHop menu). **Check Sites** checks every site of the VPN now, without waiting for the next check, for when a site shows ✓ but doesn't load in the browser; it is also in the SiteHop menu as **Check Sites** (**⌘R**) for the selected VPN. **Switch Server** leaves the VPN's server for the next ticked server that opens every site, the same switching that happens by itself when a site fails (step 6), for when a server works but you don't like it, such as a slow one. It tries up to 5 ticked servers and is greyed out while the VPN isn't connected, while it is being checked, or when it has no other ticked server. Removing a VPN disconnects it, removes its container and network (also one an earlier session started), and deletes its folder with its credentials, sites and server list. A browser that is already running keeps the old rules until you relaunch it. Renaming keeps the VPN's sites, credentials, servers and local port, so a running browser keeps working; the VPN reconnects under its new name.
4. **The header** shows the selected VPN's name and its state in plain words: "Connected through Frankfurt, DE." (the place its traffic leaves from, from ipinfo.io through the VPN), "Connecting…", "Checking sites…", "2 sites don't open.", "Off. Add a site to turn it on." or "Couldn't connect." with **Try Again**. While a site doesn't open, **Check Again** next to it checks every site of the VPN again now. When every site opens there is nothing to do, so there is no button.
5. **Add the sites** that should use this VPN in the last row: click anywhere on it and type a domain such as `example.com`, or paste a link, which is reduced to its host (`https://www.example.com/watch?v=1` becomes `www.example.com`). A site includes its subdomains. Press **Return** or click **+** to add it. Remove a site with its **−**, or select it and press **Delete**. Each change is saved at once, connects or disconnects the VPN to match (a VPN with no sites is off), and checks the new sites.

   Each site has one status:

   | Status | Meaning |
   | --- | --- |
   | ✓ | The site opens through this VPN. |
   | ✗ | It doesn't, with the reason under it: "Doesn't open through this VPN.", "Doesn't open through this VPN. 5 servers tried." or "Doesn't open over your normal connection either. The site may be down." |
   | Spinner | It is being checked. |
   | – | Not checked yet, or the VPN isn't connected. |

   A site is checked by loading it over HTTPS through the VPN and over your normal connection. The check runs when a VPN connects, when you add a site, after a server switch, and every 10 minutes. Results are kept per site and server, so adding a site checks only that one, and removing one needs no check. When two VPNs list the same site, an orange line under it says which VPN it goes through: the one that comes first in the sidebar. Hold the pointer over a site for its last check in technical terms.
6. **If a site fails,** SiteHop switches that VPN's server by itself. It tries up to 5 ticked servers, best results first, and stops at the first one that opens every site; the sites then show a spinner. If none of them opens a site, the server stays, and a later failure of only that site doesn't start another switch. A pass of that site, a change to the list or **Test All Servers** ends this. The servers are in **Settings → Advanced**; see [Settings](#settings). You rarely need them.
7. **Show Details** opens the technical log for the selected VPN: its local port, server, exit address and place, when it was last checked, each site's result through the VPN and directly (such as `✓ video.example: HTTP 200 through the tunnel (HTTP 403 direct)`), and each step of a server switch. **Copy** copies the log with SiteHop's version, for bug reports.
8. **The button at the bottom** appears only when there is something to do. **Open *browser*** opens the browser chosen in [Settings → Browser](#settings) with SiteHop's rules. **Relaunch *browser*** appears when the browser runs with old rules, with a line saying why, such as "*Browser* still uses the old list: example.com isn't routed yet. Relaunch it to apply." It also replaces **Open** when the browser is already open with your usual profile, since opening it with the rules quits and reopens it with your tabs. Browsers read the rules only at startup, so applying changed sites, VPNs or the browser choice needs a relaunch, which quits that browser first; a browser started earlier from here is quit as well. When the browser runs with the current rules, there is no button. The button stays disabled until every connected VPN has finished its check. If you click it while new sites are unchecked, SiteHop checks them first and opens the browser when they all work. Adding or removing a site or choosing another VPN cancels that, and a failing site stops it. After opening a page, the bottom line says **… loaded the proxy rules**: the browser fetched them, and the site check is the evidence that the VPNs work.

   With no supported browser installed, an orange note says so in place of the button, with **Which Browsers Work**. The VPNs and sites work as usual; only opening the sites needs a browser. SiteHop looks again when it comes to the front, when the menu opens and when Settings opens. If the browser you chose was uninstalled and another is installed, SiteHop uses that one and says so.
9. Keep SiteHop running while you browse. Closing the window leaves it running in the menu bar. Quitting it removes every Gluetun container and its network with `docker compose down`. The Gluetun image stays, so the next start is quick. A VPN with no sites is disconnected the same way. While SiteHop runs, it checks every connected VPN again every 10 minutes, with every site. A site that fails is handled as in step 6, except when it doesn't answer over your normal connection either: then the site is probably down and the server stays. A VPN that couldn't connect is retried at the same interval. A server switch restarts only that VPN's container on the same port, so the browser keeps working without a relaunch.

    If a browser started from SiteHop is still open, SiteHop asks about it first. That browser keeps SiteHop's rules until it relaunches, so once the VPNs disconnect, the listed sites stop loading in it. Nothing else was changed, so a relaunch without the rules is all it takes to return to normal.
    - **Usual profile:** **Relaunch *browser*** (the default) quits it and reopens it normally with your tabs. **Quit *browser*** closes it. **Leave It Running** keeps it as it is, and the listed sites stay broken there until you relaunch it yourself.
    - **Separate profile:** **Quit Both** (the default) closes it; its logins stay for the next launch. **Leave It Running** keeps it open.

    Logging out, restarting or shutting down your Mac asks nothing: the browser is quitting too, so SiteHop disconnects the VPNs (waiting at most a few seconds for the engine) and lets macOS go on. If the question is open at that moment, it closes.

## Settings

Open Settings with **⌘,** while the window is in front, from **Settings…** in the SiteHop menu, or from **Settings…** in the menu bar menu. It has three tabs; a change takes effect at once and is kept. **⌘W** closes it, and it opens where you left it.

- **General:** **Open at Login** starts SiteHop when you log in. It uses the system's login items, so it also shows, and can be switched off, in System Settings → General → Login Items. If macOS asks for approval, a note says so and opens Login Items. Moving SiteHop to the Applications folder first is the most reliable way to keep the login item working. **Check for updates automatically** turns on the daily check described under [Updates](#updates). Then the version you run, for bug reports, and **Check Now**.
- **Browser:** which browser SiteHop opens, and how:
  - **Your usual profile.** Launching quits the browser and reopens it with `--restore-last-session`, so your tabs, logins and extensions come back with the rules. Turn off any other extension that controls the browser's proxy settings.
  - **A separate SiteHop profile.** A second instance runs next to your usual one, with its own data folder under `~/Library/Application Support/SiteHop`. It starts without logins, bookmarks or extensions: sign in to the sites there once and the logins persist in that folder.

  A change applies the next time SiteHop opens the browser. If a browser started from here still runs, opening the new choice quits it, as in step 8. With no supported browser installed, the tab says so and links to the [requirements](requirements.md); the browser appears once you install one.
- **Advanced:** the servers of each VPN. Choose the VPN at the top. The list shows the servers behind the host name in its OpenVPN profile, with a tick for each and its last result. Only ticked servers are used. **Test All Servers** runs the site check through every server, then ticks exactly those where every site opens. If none passes, the ticks stay as they are. Results are kept per site and server, with the time of each, so a server you tested before shows which of the current sites it hasn't been tested with yet. **Test All Servers** tests each server only on the sites it has no result for from the last 24 hours, and skips a server that has one for every site. **Test Again** tests every site on every server.

## Updates

SiteHop doesn't update itself. It can tell you when a newer version exists:

- **Check for Updates…** (menu bar menu or SiteHop menu) or **Check Now** in Settings → General checks now. The answer is always shown. It only looks at the latest published release; drafts and pre-releases are ignored, and so is anything that isn't newer than the version you run.
- **Automatic checks are off until you allow them.** After your first successful browser launch, SiteHop asks once, the next time you open its menu or window. You can change the answer any time in Settings → General. When on, SiteHop checks at most once a day (when it starts or while running). Automatic checks stay quiet when they fail (no network, a rate limit); only a check you ask for says it couldn't check.
- When a newer version is known, the menu bar menu shows **SiteHop *X.Y.Z* is available**, the first lines of the release notes and **Download…**, which opens the release page in your browser. Nothing is downloaded or installed for you.
- **To install it,** download the zip from the release page, quit SiteHop (this removes its tunnels), replace SiteHop in Applications with the new one and open it. Releases aren't signed with an Apple Developer ID, so go through **Open Anyway** again, as in [Requirements](requirements.md). Your profiles and settings are kept.

## Privacy

SiteHop has no account, analytics or tracking, and sends nothing to its author. It makes network connections in these cases:

- **Site checks** load `https://<site>/` for each site on a list twice: through the VPN, and directly over your normal connection, so the site sees your own address. This happens when a VPN connects, when you add a site, when you click **Check Sites** or **Check Again**, and every 10 minutes while SiteHop runs.
- **The exit address and place** of each running tunnel are looked up through the tunnel at `ipinfo.io`, and at `api.ipify.org` if that fails.
- **VPN server host names** from your profile are resolved with your system's DNS, to list and switch servers.
- **Docker Hub:** when the Gluetun image isn't on your machine, Docker pulls it.
- **The Gluetun container** makes its own connections through the tunnel with Gluetun's default settings, such as DNS over TLS to Cloudflare for the proxied host names, a public-address lookup, a version check against GitHub, health-check connections and blocklist downloads. SiteHop doesn't change these; see the [Gluetun wiki](https://github.com/qdm12/gluetun-wiki) for what it does.
- **GitHub (`api.github.com`)**, for update checks only: one request for the latest release of SiteHop, when you click **Check for Updates…** and, if you turned on automatic checks, when SiteHop starts and then at most once a day. GitHub sees your IP address and the request: `SiteHop/<version>` as the User-Agent, `Accept-Language: en`, and the standard headers the system adds to any request. SiteHop sends no identifier, profile, domain or setting, and keeps no cookies.

See [Troubleshooting](troubleshooting.md) when a site doesn't load, and [How SiteHop works](how-it-works.md) for what happens behind each step.
