# Contributing to Mac Cleanup

Bug reports, usability feedback, and focused pull requests are welcome. For a new cleanup category or an irreversible action, open an issue describing the expected safety rules before implementing it.

## Test the app

Start with a read-only scan. Open a review, uncheck an item, check the count and total, then cancel. Please report what you expected, what happened, app version, macOS version, and whether the Mac is Intel or Apple silicon. Redact personal paths, account names and project names; do not attach raw audits, signing material or credentials to public issues.

## Submit a change

1. Fork the repository and create a branch from `main`.
2. Read [ARCHITECTURE.md](ARCHITECTURE.md) to find the owner of the behavior. Keep changes small enough to review.
3. On a Mac with Xcode command-line tools and Python 3 installed, run these from the repository root:

   ```sh
   swift test -j 2
   python3 -B -m unittest discover -s Tests/ScannerTests
   ```

4. For changes to cleanup, include synthetic fixtures demonstrating cancellation, a changed or busy item, and an item that must remain untouched. Never run a destructive test against a real home directory or real Trash. For interface changes, exercise the keyboard and check the selected count and size.
5. Open a pull request against `main` with the problem, the change, and what you tested. Screenshots are helpful for UI changes; remove identifying details first.
