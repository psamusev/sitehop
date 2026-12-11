# Command-line tools

The app's executable doubles as a command-line tool for scripting, testing and diagnosing tunnels. The commands say *profile* for a VPN and *domain* for a site.

The examples run a build from the project directory; for an installed copy, use `/Applications/SiteHop.app/Contents/MacOS/SiteHop`. The commands share the window's code and data, and wait for each other and for the window through the tunnel locks:

```sh
exe='bin/SiteHop.app/Contents/MacOS/SiteHop'
"$exe" --list-profiles                     # profiles with port and domain count; * marks the window's profile
printf '%s\n' video.example example.com | "$exe" --set-domains 'Name'   # empty input turns the profile off
"$exe" --print-profiles-pac                # the PAC the browser gets, for all profiles
"$exe" --convert-profile ~/Downloads/vpn.zip [profile-in-zip]   # print the converted config, write nothing
"$exe" --import-profile ~/Downloads/vpn.zip 'Name' [profile-in-zip] < credentials   # username and password lines
"$exe" --print-runtime-config [name] [address]   # the config Gluetun will read, for the chosen or given server
"$exe" --delete-profile 'Name'            # stop its tunnel and delete the profile's folder; the tunnel is removed only if the engine runs
"$exe" --rename-profile 'Name' 'New'     # rename a profile, keeping its domains, port, credentials and servers; quit SiteHop first
"$exe" --site-host 'https://www.example.com/x'   # the site that "Add a site" makes of a typed domain or pasted link; no Docker
"$exe" --servers [name]                    # server list: * in use, [x] ticked, last result
"$exe" --test-servers [name]               # test every server with the profile's domains, tick those that pass
"$exe" --tick-servers 'Name' 1.2.3.4 ...   # tick exactly these servers
"$exe" --check-backend [name]              # start the profile's tunnel and wait until it is healthy
"$exe" --check-domains [name]              # the profile's domains through its tunnel and directly
"$exe" --exit [name]                       # the running tunnel's exit address and place
"$exe" --stop-backend [name]
"$exe" --clean-up-tunnels                  # remove sitehop-… tunnels no profile with domains owns; needs the engine running
"$exe" --print-leftover-tunnels < projects # which of the given project names that cleanup would remove; no Docker
"$exe" --describe-pull-failure < output    # the message for the output of a failed image download; no Docker
"$exe" --quit-plan < cases                      # what quitting does for lines of "<user|logout|restart|shutdown> <browser|none>" (ask, stop-tunnels, stop-tunnels-quickly), also accepting a raw four-character reason code such as `rlgo` in place of the word; no Docker
"$exe" --overall-state < healths           # the menu bar icon's state (none, ok, working, failing) for lines of off, stopped, working, ok, failing; no Docker
"$exe" --compare-versions v1.1.0 1.0.0     # "newer" or "not newer": a release tag against the running version; no network
"$exe" --check-release 1.0.0 < release.json  # what a GitHub latest-release answer means for that version: "newer <version> <url>" and "note <line>"s, "not newer" or "ignored" (draft or pre-release); no network
"$exe" --print-pac < domains               # the PAC for one list on port 8888
"$exe" --serve-test-pac                    # serve the profiles' PAC without a browser and print its URL; stop with Ctrl+C
```

`--check-backend`, `--test-servers` and `--stop-backend` first check that the `docker` command and its Compose plugin (with `up --wait-timeout`) are there. If not, they print the same message as the window's banner and exit with status 1. They don't check that the engine is running.

`--set-domains` prints which domains were added or removed and reminds you to run `--check-domains` and to relaunch a browser started from SiteHop; `--list-profiles` lists domains that have no result on the server in use. `--check-domains` stores its results per domain.

Without a name, a command uses the profile selected in the window; a name that isn't an imported profile is reported. `--check-domains` exits with status 1 if any domain fails through the tunnel.
