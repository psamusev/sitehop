# Troubleshooting

Responses through a VPN exit can take 10 seconds or more and occasionally time out. The site check waits 10 seconds for a site and, through the tunnel, tries a site that didn't answer once more for 20 seconds. Server tests (switching servers and **Test All Servers**) go through one server after another, so they wait 5 seconds and then 10: a site that never answers costs about 15 seconds per server. A ✗ that clears after **Check Again** (in Details) or **Check Sites** (in the menu bar menu) is slowness at the exit, not a configuration problem. A ✗ that persists while the direct route works means that site doesn't load through this exit.

To compare by hand (use the profile's port from `--list-profiles`):

```sh
url='https://video.example/'   # a site on the profile's list
curl --noproxy '' --proxy http://127.0.0.1:8888 -LsS -o /dev/null -w '%{http_code}\n' "$url"
curl --noproxy '*' -LsS -o /dev/null -w '%{http_code}\n' "$url"
docker ps --filter label=com.docker.compose.service=gluetun   # one container per running profile
docker logs <container name> | tail -30
```

A site that blocks your region typically answers HTTP 200 through the tunnel and 403 directly. Results can change. Some providers' locations are virtual, so IP databases can disagree about the country: ipinfo.io may place a server in one country while the target site treats it as being in another. The exit place in the window is ipinfo.io's view, so test availability on the target site itself.

## The tunnel software doesn't download

The first start on a Mac downloads the Gluetun image (tens of megabytes), and the window shows "Downloading the tunnel software (first start only)…". If it fails, the message says which kind of failure it was:

- **No internet connection, or the registry can't be reached.** Connect, check that the VPN or proxy you use allows Docker Hub, and try again. To see the details, run `docker pull` with the exact image from `gluetun/compose.yaml`, `qmcgaw/gluetun@sha256:6f4361a65e23af59efa7830684f121cecd09e40346dc1de38a05ebf36b7be10e`, in a terminal.
- **The registry refused it.** Docker Hub limits anonymous downloads per address. Wait a while, sign in with `docker login`, or try from another network.

- **It took longer than 10 minutes.** SiteHop gives up then. Check your connection and try again; a partly downloaded image continues where it stopped.

Once the image is on your Mac, later starts don't download it again.

## Containers left running

SiteHop removes its tunnels when you stop them or quit. After a crash or force quit, the containers named `sitehop-…` can stay; the next time SiteHop starts with the engine running, it removes those that no profile with domains owns, such as after a crash or a deleted profile. A profile's own tunnel is reused, not removed. To remove them by hand, run `docker compose ls --all --filter name=sitehop-` and then `docker compose -p <project> down`, or run `"$exe" --clean-up-tunnels` as the [command-line tools](command-line.md) describe.

The [command-line tools](command-line.md) start, check and stop single tunnels outside the window.
