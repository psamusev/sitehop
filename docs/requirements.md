# Requirements to run SiteHop

What SiteHop needs on your Mac, and how to check each item.

| Requirement | Why | Check |
| --- | --- | --- |
| macOS 15 Sequoia or later, on a Mac with Apple silicon or Intel | Each release has a zip for each kind of Mac | **Apple menu → About This Mac** shows the chip and the macOS version |
| A Docker engine, running: [Docker Desktop](https://www.docker.com/products/docker-desktop/), [OrbStack](https://orbstack.dev/), [Colima](https://github.com/abiosoft/colima), Rancher Desktop or another engine with the `docker` command and its Compose plugin | Each VPN runs in its own container | `docker compose version` in Terminal prints a version |
| A Chromium-based browser: Google Chrome (also Beta, Dev, Canary), Chromium, Microsoft Edge, Brave, Vivaldi, Opera, Arc or Yandex Browser | SiteHop opens it with the rules for your sites | It is in your Applications folder |
| An OpenVPN profile (`.ovpn`, or a provider's `.zip`) per VPN, with its username and password if the provider uses them | The VPNs that sites go through | Your provider's site, under manual or router setup |
| Free local ports from `8888` up, one per VPN with sites | Each VPN's container listens on its own port on your Mac | `lsof -nP -iTCP:8888 -sTCP:LISTEN` prints nothing |
| Internet access on the first start | Docker downloads the tunnel software, [Gluetun](https://github.com/qdm12/gluetun), about 60 MB | — |

SiteHop checks for the `docker` command and the Compose plugin when it starts and each time it comes to the front. If either is missing, the window shows a banner with **How to Install** (this page) and **Check Again**; adding VPNs and sites still works. If the engine isn't running, SiteHop opens Docker Desktop, OrbStack or Rancher Desktop itself and waits up to two minutes. Start any other engine, such as Colima, yourself.

Your usual network connection, or a VPN you keep on, carries everything that isn't on a list. SiteHop doesn't touch it.

SiteHop routes websites in the browser, not other apps. Safari and Firefox are not supported, and neither is planned. Safari has no proxy setting of its own: routing it would mean changing the proxy settings of the whole Mac, which SiteHop never does. Firefox can't be given the rules when it starts.

Tested with macOS 27.2 on Apple silicon, Docker Desktop 29.10 with Compose 5.8, and Chrome 158. The automated tests, which use no real VPN, also run on macOS 15, on Apple silicon and on an Intel Mac. Other engines and browsers in the lists above are supported by design but untested.
