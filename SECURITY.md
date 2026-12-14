# Security policy

## Reporting a vulnerability

Please do **not** report security problems in public issues, discussions or pull requests.

Report them privately with GitHub's private vulnerability reporting for this repository: open the **Security** tab
and choose **Report a vulnerability**. If that button is not shown, open an issue that only asks for a private contact,
without any details of the problem.

Helpful in a report:

- the app version and environment from Settings → About → **Copy diagnostics** (it contains no email address, ids or
  content), and your iOS version and device model;
- the steps to reproduce, what an attacker gains, and a proof of concept if you have one;
- no real personal data: use your own test account and synthetic tasks.

There is no bug bounty programme.

## Scope

In scope: the code in this repository, which is the iPhone app and its copy of the shared package `HeyGendaKit`
(canonical in [todelora/macos](https://github.com/todelora/macos); a report against either repository is fine):
credential and token storage, local databases and files, background sync, the Cloud Sync and API client, signed
discovery and endpoint selection, deep links and invitation links, attachments, the build scripts and the CI
workflows.

The hosted Todelora service (API, website, accounts) is not part of this repository and its source is not public;
findings about it can be reported through the same private channel. Test only with your own accounts and data, do not
degrade the service for others, and do not access data that is not yours.

## Supported versions

This is a development and test version: there are no released versions yet. Reports are handled against the current
`main` branch.

## Client security review

The latest audit of the Apple clients (credentials, local data, TLS, sessions, logs, permissions, dependencies and
distribution) is in [docs/SECURITY.md](docs/SECURITY.md).
