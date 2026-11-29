# Personal Plezy fork

`codex/plezy-personal` is the maintained source branch for this Plezy build. It follows `edde746/plezy` and carries the changes below. The app uses upstream's package and display version. The fork's signed test builds have their own increasing Android version codes.

## Live TV additions

| Feature | Behavior | Origin |
| --- | --- | --- |
| Plex timeshift timeline | Shows program boundaries and metadata for the time being watched, with buffer-aware seeking and a Go to Live control. | [Program timeline](https://github.com/nullroute77/plezy/commit/7bc3f4d941a0ebe146d21157f877f996cf31c04b) |
| Guide program information | Adds a dedicated TV panel with the focused program's title, description, and a NEW badge for provider-confirmed premieres. The panel receives space before the guide rows are sized. | [Program info](https://github.com/nullroute77/plezy/commit/6b645ae7c4d29ed57b75bfe4b800df7868a83526) and the subsequent TV layout fix |
| Plex Home favorites | Reads and writes favorites using the active Plex Home account and drops queued writes if the account changes. | [Plex Home favorites](https://github.com/nullroute77/plezy/commit/4ca0451c423c573664ad2d9617395b62212df0d1) |
| Favorites at the top of the guide | Groups favorites in saved order above the other channels, excludes duplicate rows, and provides a D-pad-accessible reorder control. | [Guide Favorites group](https://github.com/nullroute77/plezy/commit/2c026d9b4b25aaecae2759136a47b72f986c7c32) |
| TV guide navigation | Fits five equal-height channel rows when the viewport permits. The heading beside the timeline shows the selected group. Up and Down keep two channels above and two below the selection where possible. | Personal guide refinements |
| Recently aired programs | Keeps ended airings visible and selectable in the loaded guide window. Their details remain available for reference. | Personal guide refinements |
| Return to live after playback | Reloads the current guide window when playback closes, scrolls to the live line, and keeps the selected channel. | The subsequent TV guide playback fix |

## Home

Collection headings use slightly heavier text and omit decorative leading icons.

## Bringing in upstream changes

The starting upstream commit is [`b3d4e66da12e340c8653c777f85aef5bb777ad97`](https://github.com/edde746/plezy/commit/b3d4e66da12e340c8653c777f85aef5bb777ad97). Keep `origin` pointed at `nullroute77/plezy` and `upstream` at `edde746/plezy`.

1. Fetch `origin` and `upstream/main`, then create a candidate branch and worktree from `origin/codex/plezy-personal`.
2. Merge `upstream/main` into the candidate. Keep the merge history intact so the same upstream commits need to be reconciled only once. Keep new fork changes in focused commits and update the feature list when behavior changes or upstream supersedes a fork feature.
3. Review `git diff upstream/main HEAD`. Pay particular attention to Live TV guide and player changes, Plex Home auth, native dependencies, and Android packaging. Reconcile translation JSON and regenerate affected outputs when those files overlap.
4. Use the Flutter SDK pinned by the repository. Run `flutter pub get --enforce-lockfile --no-example`, `(cd packages/wakelock_plus && flutter pub get --enforce-lockfile --no-example)`, `scripts/ci_checks.sh`, and `scripts/run_tests.sh --no-pub`. Check program metadata, guide focus and playback return, timeline seeking, and favorites regrouping after a profile switch.
5. Fast-forward `codex/plezy-personal` to the verified candidate and push it to `origin`. Record the source SHA for the test build.

## Building test packages

The fork build workflow lives on per-source branches named `codex/plezy-personal-build-<12-character-source-SHA>`. Each build commit adds the workflow to an exact commit from the personal branch. To build a new source revision, use a fresh worktree and copy the workflow from the latest successful personal build branch.

```bash
git fetch origin
source=$(git rev-parse origin/codex/plezy-personal)
short=$(git rev-parse --short=12 "$source")
branch="codex/plezy-personal-build-$short"
git worktree add -b "$branch" "../plezy-build-$short" "$source"
cd "../plezy-build-$short"
# Replace this with the remote branch shown on the latest successful personal build run.
previous_build=origin/codex/plezy-personal-build-PREVIOUS_SHA
git show "$previous_build:.github/workflows/merged-feature-test.yml" > .github/workflows/merged-feature-test.yml
git add .github/workflows/merged-feature-test.yml
git commit -m "Build Plezy personal test packages"
git push -u origin "$branch"
```

The workflow builds separate `arm64-v8a` and `armeabi-v7a` APKs plus the complete unsigned Windows x64 portable ZIP. The APKs use the fork's existing persistent Actions signing identity and package `com.edde746.plezy`. Keep the workflow filename and Android version-code sequence so newer builds can update older fork builds in place. Verify the certificate, package, ABI, version code and TV launcher against the preceding APKs. Each artifact records the source and build SHAs. Use the build's Actions page to track the run and download its artifacts.
