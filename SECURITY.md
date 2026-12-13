# Security policy

## Report privately

Use [Report a vulnerability](https://github.com/cb-117/barista/security/advisories/new) in GitHub Security. Please avoid public issues and pull requests for reports that could expose a user, their data or their computer.

Include the affected release or commit, OS version, install method, required access, expected boundary and observed behavior. Give the smallest reproduction you can using a throwaway account, temporary directory and invented data. If a fix is available, describe it in the private report.

Never include live prompts, provider logs, account emails, credentials, cookies, private paths, SSH keys, QR codes, pairing secrets or device tokens. If a secret was exposed, revoke it with its issuer. Removing a file or downgrading Barista does not invalidate a leaked credential.

## What to report

- A local client can read another user's data, control someone else's session or bypass a disabled MCP permission.
- An export, widget or notification shows information that should be hidden.
- A hook installer modifies unrelated configuration or writes outside its intended location.
- A paired device continues to control sessions after revocation, or a relay can read protected session content.
- An installer or updater accepts an invalid signature or installs different bytes from the verified download.

Test only on systems you own or have permission to assess. Keep live relays, production accounts and other users out of reproductions.

## Versions and fixes

Include reports affecting the [latest stable release](https://github.com/cb-117/barista/releases/latest) or the default branch. For older builds, include the exact version and whether the issue still occurs on the current release if safe to check. There is no published backport schedule.

Use the private advisory to coordinate reproduction, mitigation and disclosure with the maintainers. Follow [security advisories](https://github.com/cb-117/barista/security/advisories) and [release notes](CHANGELOG.md) for published fixes.
