# dotChat

Build, test and package dotChat locally on the owner's Mac. Do not start GitHub Actions builds or use remote runners. Use `./scripts/check-release.sh` on this Mac to prepare and test a release. GitHub hosts the source and the finished release assets.

Keep the release signing key on this Mac and update credentials in Keychain. Never commit or upload those secrets.

In a checkout with a `.codegraph/` directory, use `codegraph explore` before searching or reading unfamiliar code. Skip CodeGraph in other checkouts.
