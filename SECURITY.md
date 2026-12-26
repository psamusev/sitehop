# Security

## Report a vulnerability

Report security problems privately through **Security → Report a vulnerability** on the [repository](https://github.com/psamusev/sitehop/security), not in a public issue. Say what you found, how to reproduce it and which version of SiteHop you used. Leave out your VPN profiles, usernames and passwords.

Fixes go into the latest release; older releases don't get updates.

## How SiteHop handles your data

- **Credentials and profiles** stay on your Mac, in `~/Library/Application Support/SiteHop`. Folders there are readable only by your macOS user (`0700`, files `0600`), the same protection as `~/.ssh` keys, and the profiles and credentials are excluded from Time Machine and other backups. They aren't stored in the Keychain.
- **Listeners** are on loopback only: each VPN's proxy listens on `127.0.0.1`, so other devices on your network can't use it.
- **Routing** is narrow: only the sites on your lists go through a VPN. SiteHop doesn't change your Mac's proxy settings, your primary VPN or your browser's usual profile folder.
- **Imports** treat an OpenVPN profile as untrusted. Only settings that SiteHop knows are kept, and a profile that runs programs (`up`, `down`, `plugin` and similar) is refused. A profile can bring only certificates and keys from its own folder or zip, so it can’t pick up other files on your Mac. The same check runs again before every start.

[How SiteHop works](docs/how-it-works.md#data-on-your-mac) lists every file SiteHop keeps, and [Privacy](docs/usage.md#privacy) lists what it connects to.
