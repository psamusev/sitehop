# Contributing to SiteHop

Thanks for helping. This page covers how to set up, what every change must respect, and how to send it. [Development](docs/development.md) has the details: project layout, build options, tests and editor setup.

## Set up

You need the Xcode Command Line Tools (`xcode-select --install`) to build, and Node.js 24 or later to run the tests. Running the app also needs what [Requirements](docs/requirements.md) lists, mainly a Docker engine. There are no other dependencies.

```sh
./build.sh                       # build bin/SiteHop.app
open bin/SiteHop.app             # run your build
npm test                         # end-to-end tests; no Docker or VPN needed
npm run test:unit                # unit tests with Swift Testing
DEBUG=1 ./build.sh               # build with debug symbols
```

The sources are in [src/SiteHop/](src/SiteHop/), one file per concern, and the end-to-end tests in [tests/e2e/](tests/e2e/) and the unit tests in [tests/unit/](tests/unit/).

## Rules for every change

- **Keep credentials out of the project.** Never add VPN profiles, credentials, private keys, signed media URLs or raw browser logs to the repository, the app bundle, an issue or a pull request. SiteHop stores them in `~/Library/Application Support/SiteHop`. Use placeholders such as `video.example` and the documentation addresses `203.0.113.x` in tests and docs.
- **Keep the routing narrow.** Only listed domains and their subdomains may leave through a tunnel. Keep every local listener on loopback, and don't change the primary VPN, the browser's usual profile folder or the Mac's proxy settings.

## Report a bug or suggest a change

Open an [issue](https://github.com/psamusev/sitehop/issues). For a bug, say what you did, what you expected and what happened, with your macOS version, Docker engine and browser. Check the text you paste: remove usernames, passwords, server addresses you want to keep private and the contents of your profiles.

Report security problems privately through **Security → Report a vulnerability** on the repository, not in a public issue.

## Send a pull request

1. For anything bigger than a small fix, open or comment on an issue first, so we can agree on the approach.
2. Branch from `main` and keep the change focused on one thing.
3. Run `./build.sh`, `npm test` and `npm run test:unit`; the same steps run on every pull request in GitHub Actions (see [Continuous integration](docs/development.md#continuous-integration)). Add or update a test in [tests/e2e/](tests/e2e/) when you change a command-line tool, the PAC or profile handling, and one in [tests/unit/](tests/unit/) when you change the check, server switch or server ranking decisions. For changes to the window, say in the pull request what you tried by hand.
4. Update the docs the change affects. If it changes the released app (behaviour, the command-line tools or what ships in the bundle), add a line under **Unreleased** in [CHANGELOG.md](CHANGELOG.md); changes only to docs, tests or CI don't need one.
5. Open the pull request against `main`, linking the issue it closes (`Fixes #12`).

By contributing, you agree that your contribution is licensed under the project's [MIT License](LICENSE).
