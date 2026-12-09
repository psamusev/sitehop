# Troubleshooting

Responses through a VPN exit can take 10 seconds or more and occasionally time out. The domain check allows 20 seconds per request and retries a failed tunnel request once. A ✗ that clears on a second **Check Domains** run is slowness at the exit, not a configuration problem. A ✗ that persists while the direct route works means that site doesn't load through this exit.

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

- **No internet connection, or the registry can't be reached.** Connect, check that the VPN or proxy you use allows Docker Hub, and try again. To see the details, run `docker pull qmcgaw/gluetun` in a terminal.
- **The registry refused it.** Docker Hub limits anonymous downloads per address. Wait a while, sign in with `docker login`, or try from another network.

Once the image is on your Mac, later starts don't download it again.

## Containers left running

SiteHop removes its tunnels when you stop them or quit. After a crash or force quit, the containers named `sitehop-…` can stay; SiteHop removes them the next time it starts with the engine running. To remove them by hand, run `docker compose ls --all --filter name=sitehop-` and then `docker compose -p <project> down`, or run `"$exe" --clean-up-tunnels` as the [command-line tools](command-line.md) describe.

The [command-line tools](command-line.md) start, check and stop single tunnels outside the window.
