# AGENTS.md

Flutter desktop app (`bragimint`) for Windows/Linux; state management uses `Provider` (`ChangeNotifier`). All rules in this file are mandatory.

## Non-Negotiables

- Never delete, skip, or weaken tests to make them pass.
- Never add a dependency without a documented reason in the PR.
- Never do broad drive-by refactors of formatting or file structure unless explicitly requested.
- Do not modify, rewrite, or delete `AGENTS.md` unless explicitly instructed by a human.

## Working Principles

- Before starting work, read project context and latest open PRs, and check branch sync against the remote.
- Verify framework behavior against official docs or SDK source rather than guessing; follow community best practices and project conventions.

## Mandatory Commands (Code Changes)

Run before commit, PR, and final handoff. Docs-only changes (`*.md`, `docs/`) are exempt unless also changing code or config.

```bash
flutter pub get      # Required when pubspec.yaml or pubspec.lock changes
dart format .
flutter analyze      # Must report 0 issues
flutter test         # All tests must pass
```

## Testing

- Test files live in `test/`.
- Also run `flutter test test/file_service_test.dart` when touching file rename logic or `file_service`.
- Also run `flutter test test/metadata_service_test.dart` when touching metadata parsing or artist semantics.

## Architecture Guidelines

- Keep `lib/screens/` and `lib/widgets/` free of business logic, computation, I/O, and domain-state changes; delegate those to `providers/` or `services/`.
- Ephemeral widget view state (`TextEditingController`, loading/saving flags, current selection) may stay in local `State`.
- UI: `lib/screens/<feature>_page.dart` and `lib/widgets/<feature>/`.
- State and business logic: `lib/providers/<feature>_provider.dart`.
- I/O and persistence: `lib/services/<feature>_service.dart` or `lib/services/<feature>/`.

## Code Style Guidelines

- Strictly follow `package:flutter_lints/flutter.yaml`.
- Put all constants in `lib/constants.dart`.
- Prefer `const` constructors; use `// ignore:` / `// ignore_for_file:` only when narrowly necessary.

## Security Considerations

- Sanitize filenames with `AppConstants.invalidFilenameChars` and keep basename only (reject directory traversal such as `..\`).
- Reject `.`, `..`, and whitespace-only filenames.

## PR Instructions

- Title format: Conventional Commits `<type>[(<scope>)]: <description>` (e.g. `feat(lyrics): Add incremental search`).
- Release PRs: bump `pubspec.yaml` `version` (with build number) and `AppConstants.appVersion` in `lib/constants.dart` so both match the release tag's base version (e.g. tag `v0.4.1` -> `pubspec.yaml` `0.4.1+build`, `appVersion` `'0.4.1'`).

## Release Process

- On `main`, bump `pubspec.yaml` `version` (`X.Y.Z+<build+1>`), `AppConstants.appVersion`, and `MyAppVersion` in `packaging/windows/bragimint.iss`; commit only those three files as `[release] Bump version to X.Y.Z`.
- Annotate the bump commit `vX.Y.Z` (`git tag -a vX.Y.Z -m "Release vX.Y.Z"`) and push `main` and the tag; `v*` triggers `.github/workflows/release.yml`.
- Leave `nightly` to `.github/workflows/release-rolling.yml`.

## Internationalization (i18n)

- ARB files are in `lib/l10n/` (`app_en.arb` is the template); supported locales: `en`, `zh`; config: `l10n.yaml`.
- Run `flutter gen-l10n` after editing ARB files; access strings via `AppLocalizations.of(context)!.keyName`.

## Configuration Persistence

- Persist all user-facing settings via `AppConfigs`; never persist runtime-only state (`_isBusy`, `_progress`, `_items`, `_binaryPaths`).
- When adding a setting to a provider, update all five:
  1. `lib/models/app_configs.dart`: field, constructor, `defaults()`, `fromJson`, `toJson`, `==`, `hashCode`.
  2. Safe parser (e.g. `_parseFoo`) with fallback to the default constant.
  3. `main.dart` `applySettings` block (call the provider's setter).
  4. `currentConfigsSnapshot()`.
  5. Tests in `test/app_configs_test.dart`.
