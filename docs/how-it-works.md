# How SiteHop works

SiteHop is a macOS launcher that sends short lists of websites in a Chromium-based browser through other VPN exits, while the rest of the Mac keeps its normal network route. Each imported VPN profile has its own domain list and its own tunnel, so different sites can leave through different countries or providers. The browser can be either your usual profile or a separate SiteHop profile.

The app owns its whole VPN path. You import OpenVPN profiles (`.ovpn`, or a `.zip` that contains one with its certificate files). For each profile with domains, the app runs a Gluetun container defined in this project, which exposes an HTTP proxy on its own loopback port: `127.0.0.1:8888` for the first profile, then `8889`, and so on. The app serves one Proxy Auto-Config (PAC) script on a separate loopback port that sends each domain to its profile's port, and passes its URL to the browser at startup with `--proxy-pac-url`.

## Routing rules

| Request | Route |
| --- | --- |
| A hostname listed in a profile, or its subdomains | Browser → that profile's local Gluetun proxy → that profile's OpenVPN exit |
| Any other hostname | Browser → existing macOS network route |
| Other Mac apps | Existing macOS network route |

Matching is per request, across all tabs in the browser process. A third-party request embedded in a listed page still follows its own hostname rule. Rules match on domain boundaries, so `www.video.example` matches while `video.example.com` and `not-video.example` do not. Add a CDN hostname only after observing that the site needs it.

When rules overlap, the longest matching domain wins, so `video.example.com` in one profile beats `example.com` in another. A domain listed in two profiles goes through the profile that comes first in the profile list. The window warns about such domains in orange under the list, and `--list-profiles` prints a warning line.

Keep the primary WireGuard VPN connected. The PAC keyword `DIRECT` means the browser opens the connection without a proxy and lets macOS route it. The launcher does not start or verify the primary VPN. A matching PAC rule returns only that profile's Gluetun proxy, without a direct fallback. The browser can still fall back to its normal route if it cannot load the PAC itself.

## From a VPN profile to a tunnel

On import, the app rewrites the profile for Gluetun's custom OpenVPN provider. Files referenced by `ca`, `cert`, `key`, `tls-auth`, `tls-crypt`, `pkcs12` and similar directives are copied next to the profile, and their paths point to `/gluetun/profile/` inside the container. Inline `<ca>`-style blocks stay as they are, and `auth-user-pass` is reduced to the bare directive so Gluetun supplies the credentials from its secret files. The import refuses a profile that runs programs (`up`, `down`, `plugin` and so on), refuses files missing from the profile's folder, and refuses a zip's profile that refers to files outside the archive. Zips are size-checked with `zipinfo` before `ditto` unpacks them into a private temporary folder, which is removed afterwards. Importing again under an existing name replaces the configuration and credentials and keeps the domains and port.

Gluetun accepts only an IP address on `remote` and connects to one server. Each `remote` hostname in a profile stands for a pool of servers, so the app keeps a server list per profile in `servers.json`. At every start it resolves the hostnames again, and new addresses are added ticked. Providers rotate which part of their pool DNS returns (one provider's hostname for a city has returned two sets of ten addresses with no overlap), so an address missing from the current answer is kept and marked as not currently listed. It is dropped when the tunnel fails to start on it, or once DNS hasn't listed it for 14 days. The app then picks a server: the one in use while it is ticked and hasn't failed, otherwise the best ticked one (passed, then untested, then failed). It writes that address into `profile.conf` and leaves out other `remote` lines. Gluetun reads its profile only at startup, so the container carries a `sitehop.config` label with the SHA-256 of the `profile.conf` it started with. Compose recreates the container whenever that label differs from the config being started.

Each profile runs as its own Compose project, `sitehop-<name>-<hash>`, with its folders and port passed in `SITEHOP_PROFILE_DIR`, `SITEHOP_SECRETS_DIR` and `SITEHOP_PORT`. The window and command-line runs share these containers. Every tunnel start, stop and server test holds an `flock` on the profile's `.tunnel.lock`, so a second SiteHop process waits instead of switching servers under the first one's checks, while different profiles' tunnels start in parallel. Stopping a tunnel, or quitting, runs `docker compose down`, so no container or network is left behind.

The Compose file sets `restart: "no"` on purpose. With `unless-stopped`, a crash or force quit of SiteHop would leave the containers running with their ports, and they would start again whenever the engine restarts, even after a reboot, with nothing to route traffic to them (the proxy rules file is served by the app itself). Gluetun already reconnects its own VPN connection inside the container, so the policy would only matter if Gluetun itself exited, and SiteHop's periodic check starts the tunnel again in that case. A later feature that keeps routing alive after a crash can revisit this. As a safety net, when the app starts and the engine is already running, it lists the Compose projects named `sitehop-…` and runs `docker compose down` for those that no profile with domains owns, such as a profile that has since lost its domains. It never starts the engine just to clean up. `--clean-up-tunnels` does the same from the command line.

Each server keeps the last result for every domain separately, with its time, so an edit to the list keeps the results of the domains that are still in it. A server passes when every current domain has a passing result; one with no failing result but some untested domains is "not tested yet". The window checks only domains without a result on the server in use after an edit, and **Test All Servers** only those without a result from the last 24 hours; a tunnel start or restart, a server switch and the 10-minute check cover the whole list. An older `servers.json` that stored one result for a whole list is read as that result for each of its domains, and written in the new form the next time it is saved. The file keeps `"version": 1`: the new `results` key is optional, so older and newer files read each other without loss.

Browsers read the proxy rules once, at startup, so the window remembers the routes it launched the browser with and compares them with the saved lists. When they differ, it names the domains that aren't routed yet or are still routed, and the launch button reads **Relaunch to Apply**.

Testing a server means starting the tunnel on it and loading every listed domain through it, so each server takes 10–40 seconds. A server can fail for one site and work for another: some sites' hosting doesn't answer certain VPN addresses. In testing, one site got no answer through some servers of a location while another site loaded through all of them.

`startGluetun()` waits for the Docker engine, downloads the Gluetun image as its own step when the engine doesn’t have it (the first start on a Mac, with a 10-minute limit instead of the 90 seconds of `up`), runs `docker compose up --wait`, and checks that Docker published the profile's port on loopback. If something else holds that port, the tunnel status says so.

## Data on your Mac

SiteHop keeps everything it stores in `~/Library/Application Support/SiteHop`, outside the project and the app bundle:

| Path | Purpose |
| --- | --- |
| `~/Library/Application Support/SiteHop/profiles/<name>/` | One imported profile: `settings.json` (domains and port), `openvpn/profile.source.conf` and its certificate and key files, the generated `openvpn/profile.conf`, `servers.json` (server list, ticks, and each domain's last result on each server with its time), `openvpn_user` / `openvpn_password`, and `.tunnel.lock`. Folders are `0700` and files `0600`. `settings.json` and `servers.json` carry `"version": 1` and are written through a temporary file and a rename. A missing key reads as its default (a missing port becomes the lowest free one) and an unknown key is ignored; a file whose content can't be decoded is moved to `<name>.unreadable-<date>` and the profile starts fresh, and importing a profile again keeps those files; a file that can't be read at all, or one with a newer version, is left alone and not used (a newer settings file still reserves its port and keeps its tunnel, but no tunnel starts for it). Files are flushed to disk before they replace the old ones. The `openvpn/` folder, `openvpn_user` and `openvpn_password` are excluded from Time Machine and other backups; `settings.json` and `servers.json` are not |
| `~/Library/Application Support/SiteHop/Browsers/<bundle id>/` | Data folder of a browser's separate SiteHop profile, such as `Browsers/com.google.Chrome/`. The launcher finds a separate instance through the `SingletonLock` in its folder |

Imported profiles and credentials stay out of this project and out of the app bundle. Credentials are protected by file permissions like `~/.ssh` keys, not the Keychain, and are kept out of backups so a backup disk never holds a copy. Profiles imported by an earlier version are excluded the first time SiteHop loads them.

The launcher does not install an extension or change macOS proxy settings. The selected profile, browser and mode persist through `UserDefaults`; each profile's domains and port live in its own `settings.json`. The bundle identifier is `io.github.psamusev.sitehop`.
