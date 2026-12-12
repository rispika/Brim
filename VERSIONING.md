# Brim versioning

The root [VERSION](VERSION) file is the source of truth. Store one stable
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html) release number
(`MAJOR.MINOR.PATCH`) with no leading `v`, leading zeroes, prerelease label or
build metadata. Tags, default Go builds and DMG filenames use the `v` prefix.

Choose the smallest level required by the changes since the previous release.
Increment that component once, reset lower components to zero and never skip
intermediate releases at that level.

| Level | Increment | When to use it |
| --- | --- | --- |
| PATCH | +0.0.1 | A focused bug fix, small UX adjustment, security, uninstall or compatibility fix, or copy and documentation correction |
| MINOR | +0.1.0 | Backward-compatible features or a wave of capabilities. Reset PATCH to zero. |
| MAJOR | +1.0.0 | An incompatible architectural or protocol change. Reset MINOR and PATCH to zero. |

Waves 1–3 together add compatible features, so the release after 1.0.0 is 1.1.0.

## Release checklist

1. Edit `VERSION`. Mirror the number in `app/Sources/BrimCore/BrimRelease.swift`
   for standalone SwiftPM builds. Move released changes under a dated heading
   immediately below `## [Unreleased]` in `CHANGELOG.md` and update its comparison links.
2. Run `go test -race ./...` and `swift test --package-path app`.
   `pkg/version/version_test.go` checks the stable version, Go fallback and first
   release heading. `app/Tests/BrimTests/TrustTests.swift` checks the Swift fallback.
3. Check `make version` and build with `make app`. Verify both plist fields below
   match the release. An explicit `VERSION=vX.Y.Z` overrides local packaging.
4. For publication, tag the matching commit as `vX.Y.Z`. After publication,
   verify the final GitHub DMG against SHA256SUMS and update both `version` and
   `sha256` in `Casks/brim.rb` together. Keep the last published pair until then.
   Signing and stapling can change the checksum.

## Automatic consumers

- `makefiles/consts.mk` reads `VERSION`. `makefiles/targets.mk` passes it to
  `build/build.sh`, which sets `pkg/version.Version` at link time.
  For direct Go builds, `version.go` embeds the file and `pkg/version/version.go`
  supplies the CLI and daemon fallback.
- `Makefile` replaces both `BRIM_VERSION` placeholders in
  `hack/boilerplates/Brim.app/Contents/Info.plist`. Each release uses its numeric
  version for both the marketing version (`CFBundleShortVersionString`) and
  the increasing build version (`CFBundleVersion`).
  `app/Sources/Brim/Settings/TrustViews.swift` prefers the bundle version for
  daemon checks and ignores the optional tag prefix.
- `.github/workflows/release-app.yml` reads `VERSION` for packaging and rejects
  mismatched release tags.
