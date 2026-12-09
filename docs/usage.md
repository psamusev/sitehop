# Using SiteHop

The window, step by step. The [README](../README.md#get-started) has the short version.

SiteHop lives in the menu bar, like most VPN apps: an icon at the top right of the screen and no Dock icon. The window is for importing profiles and editing domain lists; choices you make once, such as the browser, are in [Settings](#settings). It opens the first time you start SiteHop and whenever there are no profiles; after that SiteHop starts in the menu bar with its tunnels running, and you open the window from the menu.

**The menu bar icon** shows the state of all profiles together:

| Colour | Meaning |
| --- | --- |
| Green | Every running tunnel works: its domains load through it. |
| Orange | A tunnel is starting, its domains are being checked, or servers are being switched. Orange wins while anything is in progress. |
| Red | A site fails or a tunnel didn't start. |
| Grey | Nothing runs: no profile has domains, or no tunnel is running. |

**The menu** lists each profile with its state, exit place and server, then offers:

- **Check Domains** checks all running profiles (every profile whose tunnel is starting, ready or failed), using the lists as saved. If the window has an edit that isn't saved, the menu opens the window instead, so you decide about the edit first.
- **Switch Server (*profile*)** leaves that profile's server for the next ticked server that loads every domain (the same switching that happens by itself when a site fails). With several running profiles it is **Switch Server** with a submenu naming each profile. It tries up to 5 ticked servers, like the automatic switch, and is unavailable for a profile with no other ticked server.
- **Launch Browser** / **Relaunch Browser** does what the window's button does, and is available under the same conditions (and, like the other actions, not while SiteHop is quitting or asking about the browser). With an unsaved edit in the window, it opens the window instead. If the launch fails, the window opens with the message.
- **Open SiteHop…** brings the window to the front.
- **Settings…** opens [Settings](#settings).
- **Open at Login** starts SiteHop when you log in. It uses the system's login items, so it also shows, and can be switched off, in System Settings → General → Login Items. A checkmark means it is on. If macOS asks for approval, the item says so and opens Login Items. Moving SiteHop to the Applications folder first is the most reliable way to keep the login item working. It is the same switch as in Settings → General.
- **Check for Updates…** looks for a newer version now and always answers: that SiteHop is up to date, that a new version is available (with the first lines of its release notes and **Download…**), or why it couldn't check. It is also in the SiteHop menu at the top left while the window is in front.
- **Check Automatically** turns on the daily check described under [Updates](#updates), the same switch as in Settings → General. When a newer version is known, the menu starts with **SiteHop *X.Y.Z* is available**, the first lines of its notes and **Download…**.
- **About SiteHop** shows the version; include it in bug reports.
- **Quit SiteHop** stops the tunnels and asks about the browser, as described in step 13.

Closing the window leaves SiteHop running in the menu bar; quit it from the menu (or **⌘Q** while the window is in front). While the window is in front, the usual shortcuts work: **⌘C**, **⌘V**, **⌘X**, **⌘A** and **⌘Z** in the domain list, **⌘,** to open Settings, **⌘W** to close the window and **⌘M** to minimise it.

1. Check the [requirements](requirements.md) and keep your usual network connection up.
2. Open SiteHop: from your Applications folder when you downloaded a release (see [Get started](../README.md#get-started)), or `bin/SiteHop.app` when you [built it yourself](development.md#run-from-source). Click **Import…** (or **⌘O**) and choose an `.ovpn` file or a provider's `.zip`. Enter the username and password if the provider uses them. If the zip holds several profiles, pick one. Import more profiles the same way; each gets the next free port. SiteHop doesn't edit a profile: to change its credentials or other settings, import the profile again under the same name. That replaces what the provider supplied and keeps the profile's domains and port.
3. Choose a profile in **VPN profile** and type its domains, one per line. A new profile starts with no domains, and a profile with no domains is off and has no tunnel. The orange note under the list warns about domains another profile lists too, and says which profile carries them.
4. Click **Check Domains**. It saves the list, starts or stops that profile's tunnel to match, and loads each domain over HTTPS through the tunnel and over the normal route, e.g. `✓ video.example: HTTP 200 through the tunnel (HTTP 403 direct)`. The check also runs on its own whenever a tunnel becomes ready. Results are per profile; choosing another profile shows its results.

   A change to the list goes through three states, and each shows where you look:

   | State | What you see | What moves it on |
   | --- | --- | --- |
   | **Not saved** | Orange text next to **Domains for *profile***, such as "1 domain added, not checked yet". **Check Domains** is the default button (**Return**). | **Check Domains**, **Launch**, switching profiles, importing or quitting saves the list. |
   | **Not checked** | The new domains show "checking…" in the results, and the text next to the label counts them until the check ends. Domains you didn't touch keep their results, and removed domains need no check. | The check. Only the new domains are checked, on the server in use, and **Launch** is available as soon as they pass. |
   | **Not in the browser** | An orange note above the buttons names the added and removed domains (a few, then "and 3 more"): "*Browser* still uses the old list: example.com isn't routed yet." The button reads **Relaunch *browser* to Apply**. The note stays until the browser has loaded the new rules. | **Relaunch**, because browsers read the rules only at startup. |

   The command-line `--set-domains` and `--list-profiles` print the same reminders.
5. The lines under the profile row show every profile: its port, the server in use, the exit address and place (from ipinfo.io through the tunnel), and when it was last checked. Green means the check passed, orange that a domain failed, red that the tunnel didn't start.
6. If a domain fails, the app switches that profile's server automatically. It tries up to 5 ticked servers, best results first, and stops at the first one that loads every domain. The check area shows each step: which domain failed on which server, each server it tries, and the one it settled on. The check then runs again on that server. If none of them loads a domain, the server stays, and a later failure of only that domain doesn't start another switch: an orange note says the domain didn't load on any server tried. A pass of that domain, a change to the list or **Test All Servers** ends this.
7. The servers of each profile are in **Settings → Advanced**; see [Settings](#settings). You rarely need them: SiteHop picks a working server and switches by itself.
8. **Delete…** (also **Delete Profile…** in the SiteHop menu) removes the selected profile after you confirm. It stops the profile's tunnel, removes the tunnel's container and network (also one an earlier session started), and deletes the profile's folder with its credentials, domains and server list. The list and the proxy rules no longer include it; a browser that is already running keeps the old rules until you relaunch it.
9. Click **Launch**. It opens the browser chosen in [Settings → Browser](#settings), in the way chosen there. The button stays disabled until every running tunnel has finished its domain check, and again after any tunnel restart until the next check finishes. After you add domains it waits only for those; removing domains needs no new check. If you click **Launch** while new domains are unchecked, SiteHop checks them first and launches the browser when they all pass. Editing the list, clicking **Check Domains** or choosing another profile cancels that launch, and a failing domain stops it. If no supported browser is installed, an orange note says so in place of the browser's name, and **Launch** stays disabled; SiteHop looks again whenever it comes to the front.
10. Look for **… loaded the proxy rules** after opening a page. This means the browser fetched the PAC; the domain check is the evidence that the tunnels work.
11. While the launcher runs, it checks every running tunnel again every 10 minutes, with every domain. A domain that fails is handled as in step 6, except when it doesn't answer over the normal route either: then the site is probably down, the server stays, and an orange note says so. A tunnel that failed to start is retried at the same interval. A server switch restarts only that profile's container on the same port, so the browser keeps working without a relaunch.
12. Browsers read proxy settings only at startup, so applying changed lists, profiles or browser needs **Relaunch**, which quits that browser first. A browser started earlier from here is quit as well, since its rules end with the new launch.
13. Keep the launcher running while you browse. Closing the window leaves it running in the menu bar. Quitting it removes every Gluetun container and its network with `docker compose down`. The Gluetun image stays, so the next start is quick. Turning a profile off (emptying its list) removes its container the same way.

    If a browser started from SiteHop is still open, SiteHop asks about it first. That browser keeps SiteHop's rules until it restarts, so once the tunnels stop, the listed sites stop loading in it. Nothing else was changed, so a restart without the rules is all it takes to return to normal.
    - **Usual profile:** **Restart *browser*** (the default) quits it and reopens it normally with your tabs. **Quit *browser*** closes it. **Leave It Running** keeps it as it is, and the listed sites stay broken there until you restart it yourself.
    - **Separate profile:** **Quit Both** (the default) closes it; its logins stay for the next launch. **Leave It Running** keeps it open.

    Logging out, restarting or shutting down your Mac asks nothing: the browser is quitting too, so SiteHop stops the tunnels (waiting at most a few seconds for the engine) and lets macOS go on. If the question is open at that moment, it closes.

## Settings

Open Settings with **⌘,** while the window is in front, from **Settings…** in the SiteHop menu, or from **Settings…** in the menu bar menu. It has three tabs; a change takes effect at once and is kept. **⌘W** closes it, and it opens where you left it.

- **General:** **Open at Login** and **Check for updates automatically** (the same switches as in the menu bar menu), the version you run and **Check Now**.
- **Browser:** which browser SiteHop opens, and how:
  - **Your usual profile.** Launching quits the browser and reopens it with `--restore-last-session`, so your tabs, logins and extensions come back with the rules. Turn off any other extension that controls the browser's proxy settings.
  - **A separate SiteHop profile.** A second instance runs next to your usual one, with its own data folder under `~/Library/Application Support/SiteHop`. It starts without logins, bookmarks or extensions: sign in to the sites there once and the logins persist in that folder.

  A change applies the next time SiteHop opens the browser. If a browser started from here still runs, **Launch** quits it, as in step 12. With no supported browser installed, the tab says so and links to the [requirements](requirements.md); the browser appears once you install one.
- **Advanced:** the servers of each profile. Choose the profile at the top, next to its local port. The list shows the servers behind the profile's host name, with a tick for each and its last result. Only ticked servers are used. **Test All Servers** runs the domain check through every server, then ticks exactly those where every domain loads. If none passes, the ticks stay as they are. Results are kept per domain and server, with the time of each, so a server you tested before shows which of the current domains it hasn't been tested with yet. **Test All Servers** tests each server only on the domains it has no result for from the last 24 hours, and skips a server that has one for every domain. **Test Again** tests every domain on every server.

## Updates

SiteHop doesn't update itself. It can tell you when a newer version exists:

- **Check for Updates…** (menu bar menu or SiteHop menu) or **Check Now** in Settings → General checks now. The answer is always shown. It only looks at the latest published release; drafts and pre-releases are ignored, and so is anything that isn't newer than the version you run.
- **Automatic checks are off until you allow them.** After your first successful browser launch, SiteHop asks once, the next time you open its menu or window. You can change the answer any time in Settings → General or with **Check Automatically** in the menu bar menu. When on, SiteHop checks at most once a day (when it starts or while running). Automatic checks stay quiet when they fail (no network, a rate limit); only a check you ask for says it couldn't check.
- When a newer version is known, the menu bar menu shows **SiteHop *X.Y.Z* is available**, the first lines of the release notes and **Download…**, which opens the release page in your browser. Nothing is downloaded or installed for you.
- **To install it,** download the zip from the release page, quit SiteHop (this removes its tunnels), replace SiteHop in Applications with the new one and open it. Releases aren't signed with an Apple Developer ID, so go through **Open Anyway** again, as in [Requirements](requirements.md). Your profiles and settings are kept.

## Privacy

SiteHop has no account, analytics or tracking, and sends nothing to its author. It makes network connections in these cases:

- **Domain checks** load `https://<domain>/` for each domain on a list twice: through the profile's tunnel, and directly over your normal connection, so the site sees your own address. This happens when a tunnel becomes ready, when you click **Check Domains**, and every 10 minutes while SiteHop runs.
- **The exit address and place** of each running tunnel are looked up through the tunnel at `ipinfo.io`, and at `api.ipify.org` if that fails.
- **VPN server host names** from your profile are resolved with your system's DNS, to list and switch servers.
- **Docker Hub:** when the Gluetun image isn't on your machine, Docker pulls it.
- **The Gluetun container** makes its own connections through the tunnel with Gluetun's default settings, such as DNS over TLS to Cloudflare for the proxied host names, a public-address lookup, a version check against GitHub, health-check connections and blocklist downloads. SiteHop doesn't change these; see the [Gluetun wiki](https://github.com/qdm12/gluetun-wiki) for what it does.
- **GitHub (`api.github.com`)**, for update checks only: one request for the latest release of SiteHop, when you click **Check for Updates…** and, if you turned on **Check Automatically**, when SiteHop starts and then at most once a day. GitHub sees your IP address and the request: `SiteHop/<version>` as the User-Agent, `Accept-Language: en`, and the standard headers the system adds to any request. SiteHop sends no identifier, profile, domain or setting, and keeps no cookies.

See [Troubleshooting](troubleshooting.md) when a site doesn't load, and [How SiteHop works](how-it-works.md) for what happens behind each step.
