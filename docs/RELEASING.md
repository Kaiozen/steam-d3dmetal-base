# Releasing

GitHub Actions builds the Apple-Silicon SwiftUI app and every helper binary from source. It also checks the frozen R6 hash before packaging anything.

## Test build

A push to `main` or a manual `workflow_dispatch` produces a test build in the Actions artifacts. If Apple signing credentials are not configured, the app is ad-hoc signed. That is useful for development and controlled testing, but Gatekeeper may warn when someone downloads it from the internet.

## Public release

A `v*` tag is treated as a public release. Tagged releases are deliberately blocked unless all Developer ID and notarization credentials are configured. This avoids publishing a build that ordinary users have to work around in Gatekeeper.

Configure these repository secrets:

- `MACOS_CERTIFICATE` — base64-encoded Developer ID Application `.p12`
- `MACOS_CERTIFICATE_PASSWORD`
- `MACOS_SIGNING_IDENTITY` — for example `Developer ID Application: Name (TEAMID)`
- `NOTARY_APPLE_ID`
- `NOTARY_PASSWORD` — an app-specific password
- `APPLE_TEAM_ID`

When those values are present, the workflow signs the app with the hardened runtime, submits it to Apple's notary service, staples the ticket, packages the downloads, and creates the GitHub release.

No signing identity or Apple password is stored in this repository.
