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

The [command-line tools](command-line.md) start, check and stop single tunnels outside the window.
