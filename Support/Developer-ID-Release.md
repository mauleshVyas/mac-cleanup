# Distribute Mac Cleanup to another Mac

Use `scripts/build-app.sh --share` for a local, ad-hoc signed universal ZIP.
That archive is **not notarized**. For direct distribution, run the following
on a release Mac you control:

Run `./scripts/notarize-share.sh --check` first. This read-only check reports
all local blockers together (disk space, tools, Gatekeeper and signing identity).
It does not build, change Keychain, validate a notary profile, upload, or prove
that the app opens on another Mac. A nonzero exit means at least one prerequisite failed.

1. Use a valid **Developer ID Application** certificate with its matching
   private key in Keychain. An Apple Development identity is not a substitute.
   Find the certificate fingerprint with `security find-identity -v -p codesigning`.
2. Configure and validate a named Keychain profile with
   `xcrun notarytool store-credentials`. Enter any credentials locally;
   do not put passwords or private keys in chat, source files or shell history.
3. Allow at least 2 GiB free on both the build and temporary volumes, leave
   Gatekeeper enabled, and run from this checkout:

   ```sh
   ./scripts/notarize-share.sh 'DEVELOPER_ID_SHA1' 'NOTARY_KEYCHAIN_PROFILE'
   ```

   Replace the placeholders before running. This command builds a fresh
   universal ZIP, signs the app with the hardened runtime and a secure
   timestamp, and submits it to Apple. Only an **Accepted** submission proceeds.
4. Distribute only the final `*-notarized.zip` in the printed `dist/notarized.*`
   directory. The script staples the ticket, extracts the final archive and
   checks both architectures, the signature, ticket, and Gatekeeper. If any
   check fails, no notarized release is published. Use the printed submission
   ID to retrieve the notary log when investigating a rejection.
5. Test that exact downloaded archive on another Mac, with its normal security
   settings. A successful local launch is not a substitute for this test.

See Apple's [notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
and [command-line workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
