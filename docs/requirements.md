# Requirements to run SiteHop

What SiteHop needs on your Mac, and how to check each item.

| Requirement | Why | Check |
| --- | --- | --- |
| macOS 13 Ventura or later on Apple silicon | Releases are `arm64` builds for macOS 13 and later; Swift `Regex` sets that floor. On an Intel Mac, build from source with `UNIVERSAL=1` (see [Build](development.md#build)) | `sw_vers -productVersion`, `uname -m` prints `arm64` |
| A Docker engine with the `docker` command and the Compose v2 plugin: [Docker Desktop](https://www.docker.com/products/docker-desktop/), [OrbStack](https://orbstack.dev/), [Colima](https://github.com/abiosoft/colima), Rancher Desktop or a remote engine | Runs the Gluetun containers through plain `docker compose` commands, with `up --wait --wait-timeout`. The app uses whatever engine `docker` talks to (its current context or `DOCKER_HOST`) | `docker info` works and `docker compose up --help` lists `--wait-timeout` |
| `docker` on your `PATH` | Apps opened from Finder get a minimal `PATH`, so the app also looks in `/usr/local/bin`, `/opt/homebrew/bin`, `~/.docker/bin`, `~/.orbstack/bin`, `~/.rd/bin`, `/opt/local/bin` and Docker Desktop's bundle, and finally asks your login shell (`command -v docker`) | `command -v docker` |
| The engine can mount folders under `/Users` (the default for Docker Desktop, OrbStack and Colima) | Each VPN's OpenVPN profile and credentials are mounted from `~/Library/Application Support/SiteHop` | — |
| A Chromium-based browser: Google Chrome (also Beta, Dev, Canary), Chromium, Microsoft Edge, Brave, Vivaldi, Opera, Arc or Yandex Browser | The app launches it with the proxy rules. The window lists those that are installed | `open -Ra "Google Chrome"` |
| An OpenVPN profile (`.ovpn`, or a provider's `.zip`) per VPN, plus its username and password if the provider uses them | The VPNs that sites go through | — |
| Ports `8888` and up free on `127.0.0.1`, one per VPN with sites | Each VPN's container publishes its proxy on its own port | `lsof -nP -iTCP:8888 -sTCP:LISTEN` should print nothing |
| Internet access on the first start | Docker downloads the Gluetun image (about 60 MB, pinned by digest, available for `arm64` and `amd64`) | — |
| Your usual VPN or network connection | Every site not on a list goes through it. SiteHop neither starts nor checks it | — |

SiteHop checks for the `docker` command and the Compose plugin when it starts and each time it comes to the front. If either is missing, the window shows a banner with **How to Install** (this page) and **Check Again**, and the VPNs, opening the browser and **Test All Servers** wait until the check passes. Adding VPNs and sites still works.

If the engine isn't running, the app opens Docker Desktop, OrbStack or Rancher Desktop when one of them is installed, purely as a convenience, and waits up to two minutes. Engines without an app, such as Colima, must already be running. The app never uses an engine's own API, only the `docker` command.

`zipinfo` and `ditto`, used to unpack `.zip` profiles, ship with macOS. Nothing needs Homebrew, Python or Node.js at run time.

SiteHop is not yet signed with an Apple Developer ID or notarized (see the [roadmap](roadmap.md#first-public-release-100)). macOS therefore blocks the first open of a downloaded copy: open **System Settings → Privacy & Security** and click **Open Anyway** next to the SiteHop message. A copy you built on your own Mac opens without this.

Safari and Firefox are not supported. Safari has no per-app proxy setting: routing it would mean changing the Mac-wide proxy settings, which SiteHop never does. Firefox ignores a proxy rules file given on the command line. Neither is planned (see the [roadmap](roadmap.md#safari-and-firefox)).

Tested with macOS 27.2 on Apple silicon, Docker Desktop 29.10 with Compose 5.8, and Chrome 158. Other engines and browsers in the lists above are supported by design but untested.
