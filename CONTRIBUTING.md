# Contributing to Shurongo

You can help by reproducing an issue, improving the guide or trying a workflow on a spare Mac. See the [roadmap](ROADMAP.md) and [open issues](https://github.com/ponickkhan/Shurongo/issues).

## Before opening a pull request

1. For a larger change, describe the workflow in an issue so we can agree on the behavior.
2. Follow the [source build instructions](README.md#build-from-source). Use disposable hosts, keys, folders and buckets. Keep credentials and personal configuration out of the checkout.
3. Add a regression test where possible. Run `bash test.sh` and `python3 -B scripts/audit.py`. Add intended new public files to `scripts/release-files.txt`. The release process checks that list against the Git index.
4. Describe the original behavior, the change, and how you verified it. State which checks were skipped. For UI changes, include light and dark screenshots with synthetic data. Test keyboard navigation.
5. Check the diff for real addresses, account identifiers, terminal output, local paths and secrets. Leave generated packages and private fixtures out of the pull request.

Report security issues [privately](SECURITY.md#reporting-issues). Never include a private key, access token, terminal dump or transfer journal in a public issue.
