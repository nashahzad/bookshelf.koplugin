# Reading Room

A personal fork of [Bookshelf](https://github.com/AndyHazz/bookshelf.koplugin), based on 7.0.2.
The plugin ID remains `bookshelf`. Install one copy at a time. ProjectTitle can continue to own the file manager.

## Installation

Back up the existing plugin and Bookshelf settings first. With KOReader closed,
install the runtime files in `plugins/bookshelf.koplugin`. To build a runtime zip from a clean checkout, run

```sh
git archive --format=zip --prefix=bookshelf.koplugin/ -o ../reading-room.zip reading-room
```

Copy `micromodules/readest_inbox.lua` to `settings/bookshelf/micromodules/`.
Import the theme by zipping the contents of [theme-pack](theme-pack) with
`preview.png` and `theme/` at the archive root. Choose Reading Room on the
default library tab. The custom Home uses that tab's ID (`all`) and theme.
Other tab layouts and preferences are device settings and do not ship here.
The folder shortcuts and natural ordering use `rr_folders` for the dedicated
Folders tab. Review expects an `Inbox` under the library root and looks for
matches in immediate sibling folders. Check your reading position after replacing an edition.

## Maintaining the branch

Keep `origin` for the fork and `upstream` for the original repository.
Start with a clean working tree. Fetching only updates references.

```sh
git switch reading-room
git fetch upstream
git log --oneline HEAD..upstream/master
git diff --stat HEAD...upstream/master
```

When ready, test an upstream revision on a disposable branch. Use a fresh branch name for each update.

```sh
git switch -c integration/bookshelf-update
git merge --no-ff upstream/master
```

Resolve conflicts and run the checks in [CI](../.github/workflows/ci.yml).
Verify Home, folder ordering, ProjectTitle cache selection, Inbox review,
replacement and undo on test files. Check that the stock updater still cannot
overwrite the fork. After validation, fast-forward `reading-room` to the tested
branch and push only that branch. Back up the device before deploying.
The in-app updater is disabled in this build.

## Integration points

- `lib/bookshelf_room_hooks.lua` owns Home selection, menu actions, optional cards, folder defaults and update protection.
- `lib/bookshelf_room_titles.lua` handles volume comparison, spine labels and tag parsing.
- `lib/bookshelf_reading_room.lua` renders Home. The widget still owns layout dimensions, navigation and footer gestures.
- `lib/bookshelf_folder_manager.lua` uses the standard folder picker and move flow with destination checks.
- `micromodules/readest_inbox.lua` owns review. `lib/bookshelf_inbox_update.lua` and `lib/bookshelf_edition_backups.lua` own transactions and retention.
- `lib/bookshelf_bim_db.lua` selects the active metadata provider. The repository separates cached snapshots by provider.

Keep personal settings, books, logs, device snapshots and credentials outside Git. Use synthetic fixtures in tests.
