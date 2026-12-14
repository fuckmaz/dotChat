# dotChat

Build, test and package dotChat locally on the owner's Mac. Do not start GitHub Actions builds or use remote runners. Use `./scripts/check-release.sh` on this Mac to prepare and test a release. GitHub hosts the source and the finished release assets.

Keep the private release signing key on this Mac. Never commit or upload it. App updates must work through public GitHub Releases without credentials.

In a checkout with a `.codegraph/` directory, use `codegraph explore` before searching or reading unfamiliar code. Skip CodeGraph in other checkouts.
