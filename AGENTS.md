# Notes for coding agents

SiteHop is a macOS menu-bar app in Swift that sends chosen websites through OpenVPN tunnels, each running in its own Gluetun container, and everything else over the normal connection. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [Development](docs/development.md) before changing code; [How SiteHop works](docs/how-it-works.md) explains routing, tunnels and stored data.

## Build and test

```sh
./build.sh          # build bin/SiteHop.app (DEBUG=1 for debug symbols, ARCH=x86_64 for Intel)
npm test            # end-to-end tests (Node.js 24+): no Docker, VPN or network needed
npm run test:unit   # unit tests with Swift Testing (tests/unit): the check, server switch and ranking decisions
```

Run all three before you finish a change. The tests drive the app's command-line tools with a private data folder (`SITEHOP_DATA_DIR`) and a fake `docker` (`SITEHOP_DOCKER`); keep new tests that way. Add or update a test in `tests/e2e/` when you change a command-line tool, the PAC or profile handling. Add or update a unit test in `tests/unit/` when you change what a check covers, when a failure starts a server switch, what the 10-minute watch does, or how servers are ranked and chosen. Those decisions live in `CheckDecisions.swift` and `ServerPool.swift`, not in the window; put new ones there too, with no AppKit, file or network access.

## Rules

- **Credentials stay outside the project.** Never add VPN profiles, credentials, private keys, signed media URLs or raw browser logs to the repository, the app bundle, issues or pull requests. The app keeps them in `~/Library/Application Support/SiteHop`, with folders `0700` and files `0600`. Use placeholders such as `video.example` and `203.0.113.x` in tests and docs.
- **Routing stays narrow.** Only listed domains and their subdomains may leave through a tunnel.
- **Listeners stay on loopback.** Every local listener binds to `127.0.0.1`.
- **Leave the system alone.** Don't change the Mac's proxy settings, the primary VPN or the browser's usual profile folder.
- **Don't touch a real Docker engine or VPN from tests.** Only the fake `docker` in the tests.
- **Keep the docs in step.** Update the docs a change affects. When it changes the released app (behaviour, the command-line tools or what ships in the bundle), add a line under **Unreleased** in [CHANGELOG.md](CHANGELOG.md); changes only to docs, tests or CI get none.
