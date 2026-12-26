# How SiteHop works

What happens behind the window, for contributors: how a site is routed, how a VPN becomes a tunnel, and what SiteHop stores. In the code and the command-line tools a VPN is a *profile*, after the OpenVPN profile it comes from, and a site is a *domain*.

For each profile with domains, SiteHop runs a [Gluetun](https://github.com/qdm12/gluetun) container that serves an HTTP proxy on its own loopback port: `127.0.0.1:8888` for the first profile, then `8889`, and so on. One Proxy Auto-Config (PAC) script sends each domain to its profile's port. The browser gets the script itself at startup, as a `data:` URL in `--proxy-pac-url`. It installs no extension and never changes the Mac's proxy settings.

## Routing rules

| Request | Route |
| --- | --- |
| A domain listed in a profile, or its subdomains | Browser → that profile's Gluetun proxy → its OpenVPN exit |
| The same, while nothing listens on the proxy's port | Browser → the Mac's normal route, or an error with **Block listed sites when their VPN is off** |
| Any other host | Browser → the Mac's normal route (`DIRECT`) |
| Other Mac apps | The Mac's normal route |

Matching is per request and on domain boundaries: `example.com` matches `www.example.com` but not `example.com.au` or `notexample.com`. A third-party request inside a listed page follows its own host's rule. When rules overlap, the longest matching domain wins. A zone such as `*.com` is stored with its mask and becomes the rule `com`, so any listed site in it is longer and wins; a domain listed in two profiles goes through the profile that comes first.

**Without the VPN.** With **Block listed sites when their VPN is off**, a matching rule returns only the proxy (`PROXY 127.0.0.1:8888`), so the site doesn't load while the tunnel is down. Without it, the default, the rule returns three routes in order: `PROXY 127.0.0.1:8888; PROXY t<number>.localhost:8888; DIRECT`. Chromium avoids a proxy that failed for 5 minutes, so with `DIRECT` alone as the fallback, a server switch of a few seconds would keep sites off the VPN for that long. The second route is the same port under a name that changes every 10 seconds, which the browser hasn't marked as failed, so it finds the tunnel again soon. Browsers resolve `*.localhost` to the loopback themselves, `::1` first; another program on `::1` with the same port could answer there, so this name is used only after the plain address failed.

A browser falls back only when nothing listens on the port. While a container runs but its VPN is still connecting or has lost its connection, its proxy answers with an error and the site doesn't load, whatever the setting. SiteHop removes the container when a start fails, so that its sites open.

Browsers load the PAC at startup and again at times, for example after a network change. A browser that can't load it opens every site directly, so the PAC isn't served from an address: in the launch argument it stays with the browser after SiteHop quits or crashes. Other programs on the Mac can read launch arguments, so they can see the listed domains. A running browser can't be given a new PAC. The window remembers the routes it launched the browser with and compares them with the saved lists; when they differ, its button reads **Relaunch *browser***.

## From an OpenVPN profile to a tunnel

**Import.** The profile is rewritten for Gluetun's custom OpenVPN provider. Files referenced by `ca`, `cert`, `key`, `tls-auth`, `tls-crypt`, `pkcs12` and similar directives are copied next to it, and `auth-user-pass` becomes the bare directive, so Gluetun reads the credentials from its secret files. A referenced file must be in the profile's own folder or zip and hold the kind of certificate or key the directive needs. The lines are read by OpenVPN's own rules (quotes, backslashes, a leading `--`, where a block ends) and written out again in one plain form. Directives that only describe the connection are kept; those about Windows or the computer OpenVPN runs on, such as `block-outside-dns`, `script-security`, `user` and `log`, are left out. The import refuses a profile that runs programs (`up`, `down`, `plugin` and so on), logs in to another proxy, or uses a directive SiteHop doesn't know. The same check runs before every start, for profiles imported by an earlier version. A `.zip` is size-checked with `zipinfo`, unpacked with `ditto` into a private temporary folder and measured again while it unpacks. Importing again under the same name replaces the configuration and credentials and keeps the domains and port.

**Servers.** Gluetun connects to one IP address, but each `remote` host name in a profile stands for a pool of servers. SiteHop keeps a server list per profile in `servers.json`, resolves the host names again at every start, and adds new addresses ticked. Providers rotate which addresses DNS returns, so an address missing from the answer is kept until the tunnel fails on it or DNS hasn't listed it for 14 days. When a tunnel start doesn't connect on its server, up to 5 other ticked ones are tried, best first. The servers that didn't connect are marked as failed only once another one does; when none does, the network or the provider is more likely to blame, so all results stay. A refused login ends the search. SiteHop uses the current server while it is ticked and hasn't failed, otherwise the best ticked one (passed, then untested, then failed), and writes only that address into `profile.conf`. The container carries a `sitehop.config` label with the SHA-256 of that file, so Compose recreates it when the server changes.

**Checks.** Each server keeps each domain's last result with its time, so editing a list re-checks only the new domains. A check loads `https://<domain>/`: 2xx, 3xx, 404, 405 and 410 pass, because the site was reached; 451, 5xx and no answer fail. Any other 4xx, such as 403, is a refusal: it fails too, unless every server tried (all ticked ones, or 6) gets one. Then switching can't help, so the domain is marked `unclear`, counts against no server and starts no switch until a server opens it. A server passes when every current domain passes or is unclear. A tunnel start, **Check Again** and the 10-minute check cover the whole list; **Test All Servers** skips results from the last 24 hours. When a new site fails and starts a server switch, the other servers are checked for that site and for any site without a pass from the last 24 hours, and servers that need the fewest checks go first. Other switches check the whole list on each server they try. After a switch or a test, only sites without a recent pass on the chosen server are checked again. A site can fail on one server and load on another, because some sites block certain VPN addresses.

A zone such as `*.com` has no page to load, so it is left out of every check and never counts as unchecked. For a profile with only zones, a server passes once its tunnel has started, and the 10-minute check asks for the exit address through the tunnel instead; without an answer it starts the tunnel again, without switching servers.

**Network changes.** `NWPathMonitor` reports the network going, coming back or moving to another network; a state counts once it has held for 2 seconds. Only a Wi-Fi, Ethernet or cellular interface with an address counts, because a VPN app that routes the whole Mac keeps the path satisfied after the Wi-Fi goes, and a new IPv4 address means another network. Offline, checks, server switches and tunnel starts wait, and a check or server test under way is dropped, so a missing network never counts against a site or server. Back online, on another network, or 5 seconds after a wake, every tunnel restarts and checks its whole list.

**Docker stopping.** When an engine app (Docker Desktop, OrbStack, Rancher Desktop) quits and `docker info` no longer answers, the tunnels wait as they do offline, without reopening the app. Before a failed check switches servers, SiteHop also asks `docker info`, which covers engines without an app. A server test asks it too before it blames a server, and ends without recording anything when the engine is gone. While the engine is away SiteHop asks `docker info` every few seconds and restarts every tunnel once it answers; **Try Again** also opens the engine app.

**Containers.** Each profile is its own Compose project, `sitehop-<name>-<hash>`, with its folders and port in `SITEHOP_PROFILE_DIR`, `SITEHOP_SECRETS_DIR` and `SITEHOP_PORT`. Every start and stop holds an `flock` on the profile's `.tunnel.lock`, so the window and the command line never switch servers under each other. A start waits for the engine, pulls the image as its own step on the first run (with a 10-minute limit), runs `docker compose up --wait`, and checks that the port is published on loopback. Stopping or quitting runs `docker compose down`. The Compose file sets `restart: "no"`, so a crash of SiteHop doesn't leave containers that come back after every reboot; instead SiteHop removes `sitehop-…` projects that no profile with domains owns when it starts with the engine running.

**Server tests.** A server switch and **Test All Servers** test a few servers at once, 2 unless Settings says otherwise, each in a temporary Compose project, `sitehop-<name>-<hash>-test-<n>`, on a free loopback port and with a config file of its own (`.sitehop-test-<n>.conf`, next to `profile.conf`). The profile's tunnel keeps running and stays in use; it moves at most once, when the test ends. After **Test All Servers** it stays on its server if that one passed. A test holds an `flock` on `.test-<n>.lock`, which macOS releases even when SiteHop crashes, so a cleanup removes the test projects a crash left and never one that still runs. When the network or Docker goes, the VPN is removed or SiteHop quits, the test ends at once, its container is removed and nothing is recorded. During a switch, the first server that passes ends the other tests.

**Plans with one connection.** A test needs one more VPN connection next to the tunnel's. SiteHop suspects that the plan doesn't allow it when the provider refuses the login (`AUTH_FAILED` in the test container's log), when two servers in a row don't connect, or the only one, and no test has ever connected next to this tunnel, or when the tunnel stops answering during a test and comes back after it. In the first two cases it stops the tunnel and tests the server again on its own. If that connects, the limit is confirmed: the refused tests are repeated and the remaining ones run with the tunnel stopped. If not, the server is recorded as failed and the tunnel starts again; a further pause then takes twice as many failures. Failures that the limit may have caused are recorded only once it is ruled out. `servers.json` keeps the outcome as `extraConnection`: that a second connection works, for good; a limit, for 7 days. Importing the profile again or changing its login clears it.

**Several tests at once.** Each test under way takes one more connection. SiteHop tests servers one at a time until one has connected, then starts as many as Settings allows and the next one whenever a test ends. If the login is refused, or a test connected but no longer reaches the internet at its end, the plan may allow fewer connections than that. So may a server that doesn't connect, as long as that many tests have never been seen working together. SiteHop then starts no more tests, waits for the running ones and tests those servers again one at a time. A server that fails again is recorded as failed. If one connects on its own, or if the profile's tunnel stopped answering during the tests and comes back after them, SiteHop tests one fewer at once from then on. `servers.json` keeps this as `testsAtOnce`: the most that worked together, for good, and a limit, for 7 days. It is cleared together with `extraConnection`.

**Docker.** SiteHop only runs the `docker` command, so any engine works. Apps opened from Finder get a minimal `PATH`, so it also looks in `/usr/local/bin`, `/opt/homebrew/bin`, `~/.docker/bin`, `~/.orbstack/bin`, `~/.rd/bin`, `/opt/local/bin` and Docker Desktop's bundle, then asks the login shell. Compose must support `up --wait-timeout`, and the engine must be able to mount folders under `/Users`.

## The app

SiteHop is a menu bar app (`LSUIElement`). While the main window or Settings is open it switches to a regular app, because an accessory app gets no menus at the top of the screen, and back when the last one closes. One state per profile feeds the window and the menu bar icon: the tunnel's state, whether a check or server test runs, and whether a domain fails. The icon shows the worst: orange (in progress) before red, then green, and grey when nothing runs. Open at Login uses `SMAppService`.

Quitting is told apart by who asks: logout, restart and shutdown arrive as `NSWorkspace.willPowerOffNotification` and the quit Apple event's `keyAEQuitReason`. For the user's quit, `applicationShouldTerminate` asks about a browser SiteHop launched. For a system quit it asks nothing, leaves the browser alone and stops the tunnels within 4 seconds.

## Data on your Mac

Everything lives in `~/Library/Application Support/SiteHop`:

| Path | Contents |
| --- | --- |
| `profiles/<name>/settings.json` | Domains and port |
| `profiles/<name>/servers.json` | Server list, ticks, each domain's last result per server, and how many connections the plan allows |
| `profiles/<name>/openvpn/` | The imported profile (`profile.source.conf`), its certificate and key files, and the generated `profile.conf` |
| `profiles/<name>/openvpn_user`, `openvpn_password` | Credentials |
| `profiles/<name>/.tunnel.lock`, `.test-<n>.lock`, `.servers.lock` | The locks of the tunnel, of server tests and of changes to `servers.json` |
| `events.log` | Recent events for the diagnostics report |
| `Browsers/<bundle id>/` | A browser's separate SiteHop profile, such as `Browsers/com.google.Chrome/` |

**Events and diagnostics.** SiteHop notes starts and quits, connections, server switches, and network and Docker changes in `events.log`, one JSON object per line. The app and the command-line tools share it, and it outlives a crash. Past 64 KB it keeps the newer half. It stores no names, addresses or error messages: a VPN is its local port, a server its number in the list at that moment, and a reason one of a fixed set of codes. The report is built the same way: what Docker and the profiles say is matched against known values, never copied. Its times are UTC, because a time zone says where the Mac is.

Storage rules:

- Folders are `0700` and files `0600`. Credentials are protected like `~/.ssh` keys rather than with the Keychain.
- `openvpn/` and the credentials are excluded from Time Machine and other backups; the lists are not.
- `settings.json` and `servers.json` carry `"version": 1` and are written to a temporary file, flushed and renamed. A missing key reads as its default and an unknown key is ignored.
- A file that can't be decoded is moved to `<name>.unreadable-<date>` and the profile starts fresh. A file from a newer version is left alone and not used.

The browser, its mode and how many servers to test at once are kept in `UserDefaults` under the bundle identifier `io.github.psamusev.sitehop`.
