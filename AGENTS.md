# Looksee: guide for coding agents

Looksee is a macOS 27 menu bar app that finds images by description. Swift 6, SwiftUI and AppKit, no outside packages.
People often clone it to make their own version, so the person you are helping may not write Swift. Explain in plain words what
you changed and how to try it.

## Commands

| Do | Run |
|---|---|
| Check this Mac | `sw_vers -productVersion` (27+), `uname -m` (arm64), `xcodebuild -version` (27+) |
| Test indexing and search | `cd Core && swift test` |
| Build, install and open | `./install.sh` (log in `build/install.log`) |
| Build for debugging | `xcodebuild -project Looksee.xcodeproj -scheme Looksee -configuration Debug -derivedDataPath build build` |
| Update the project after adding, removing or renaming a file, or editing `project.yml` | `xcodegen` (`brew install xcodegen`, ask first) |

`install.sh` closes a running Looksee and replaces the one in `/Applications`. Tell the person before you run it.

Without a certificate the app is signed for this Mac only, and macOS asks for the folders again after each build. That is
expected.

## Rules

- **Everything stays on the Mac.** No network calls, analytics, API keys or paid services, unless the person asks for one and
  knows that their images would leave the Mac.
- **Never change, move or delete a person's images.** Looksee only reads them.
- Never print, copy or commit anything from a person's own library. Try things out on a folder of sample images, as below.
- Keep the main thread free. Indexing and search run in actors; views only read `AppModel`.
- When a search starts, something must show at once, and the status line must always say how much has been searched.
- Results must not move under the pointer, and an open image must not close, because new images were indexed.

## Where things are

```
App/Sources/            the app
  Main.swift            menu bar icon and its menu
  HotKey.swift          the system-wide shortcut
  ComposerPanel.swift   the floating window: opening, closing, keys
  ComposerView.swift    search field, results, buttons under the results, welcome screen
  StatusView.swift      the line that says how much has been searched
  SearchingView.swift   the light hopping over images while there is nothing to show
  WallView.swift        the results; WallLayout.swift arranges them in rows
  AppModel.swift        state of the app, runs searches, listens to the indexer
  Settings.swift        settings window
  Places.swift          which folders are searched at first
  Style.swift           highlight color and logo
  TestDriver.swift      remote control for debug builds
App/Resources/          icon (AppIcon.icon) and the picture model
Core/Sources/LookseeCore/
  FolderScanner.swift   finds image files
  Indexer.swift         goes through them: a quick look, careful text reading, then descriptions
  ImageReader.swift     thumbnails, text and tags from Vision
  Looker.swift          the picture model: turns a picture or a phrase into 512 numbers
  Describer.swift       descriptions by Apple's on-device model
  Translator.swift      searches in other scripts, into English
  Query.swift           splits a search into words and dates
  SearchIndex.swift     matching and ranking
  Store.swift           SQLite library
Core/Sources/looksee-cli/   try indexing and search without the app
Tools/model/            how the picture model was converted. Not needed to build.
docs/                   the website
```

## Common changes

| Wish | Where |
|---|---|
| Keyboard shortcut | `HotKey.swift`: `label`, and the key and modifiers in `RegisterEventHotKey`. Also the "Search Images" item in `Main.swift`. Check that macOS doesn't use the shortcut already. |
| Highlight color | `Color.marker` in `Style.swift`, and `App/Resources/AppIcon.icon/Assets/found.svg` for the icon |
| Size of the window | `width`, `tallest` and `fieldHeight` in `ComposerView.swift` |
| Buttons under the results | `FooterView` in `ComposerView.swift`, the actions in `Actions.swift`, the right-click menu in `WallView.swift` |
| Keys | the event handling at the end of `ComposerPanel.swift` |
| Suggestions in the empty field | `Suggestion` in `ComposerView.swift` |
| Folders searched at first | `defaults` in `Places.swift` |
| Folders and files to skip | `skipped`, `smallestFile` and `isWanted` in `FolderScanner.swift` |
| Descriptions: language, length, focus | instructions and guides in `Describer.swift`. Images described before keep their old text. |
| Order of the results | `search` in `SearchIndex.swift`. Run the tests, they cover the ranking rules. |

**Its own name, next to the original.** In `project.yml` change `CFBundleDisplayName`, the usage texts,
`PRODUCT_BUNDLE_IDENTIFIER`, and add `PRODUCT_NAME`. In `AppModel.swift` change the library folder, `appending(path: "Looksee")`,
so the two don't share one. Change the name where people read it (`grep -rn Looksee App/Sources`), the shortcut (two apps can't
share it), and the app name in `install.sh`. Then run `xcodegen`.

## Try a change without touching the real library

Debug builds read these settings, so you can use a folder of sample images:

```sh
open -n --env LOOKSEE_DATA=/tmp/looksee-test --env LOOKSEE_FOLDERS="$HOME/Some Samples" --env LOOKSEE_STAY=1 \
  build/Build/Products/Debug/Looksee.app
```

`LOOKSEE_STAY=1` keeps the window open when you click elsewhere. `LOOKSEE_WELCOME=1` shows the welcome screen.

Search quality, without the app. Compile the models once, then index a folder and search it:

```sh
mkdir -p build/models
xcrun coremlcompiler compile App/Resources/Models/LookImage.mlpackage build/models
xcrun coremlcompiler compile App/Resources/Models/LookText.mlpackage build/models
cp App/Resources/Models/*.bin App/Resources/Models/LookWords.txt build/models
export LOOKSEE_MODELS="$PWD/build/models"
cd Core
swift run -c release looksee-cli index /tmp/looksee-cli "$HOME/Some Samples"
swift run -c release looksee-cli search /tmp/looksee-cli "video call" "red sneakers"
```

Searching works after the first few seconds of indexing. The rest is added detail, which takes a while, so run `index` in the
background or stop it when you have enough.

`looksee-cli eval <data folder> <file>` checks many searches at once. Each line of the file is a search, a tab, and part of
the file name that should come first.

## How ranking works

A search is matched in two ways, and `SearchIndex.search` merges them:

1. **Words**, against text in the image, its description and tags. Rare words count more, and so does text in an image with little
   other text.
2. **Picture**, by comparing the phrase with what the image looks like. A picture counts when the phrase fits it far better than
   everyday phrases do (`LookConcepts.bin`). Names and codes don't look like anything, so for those only words count
   (`LookNames.bin`).

When the library clearly has pictures of the thing, images that only contain the words move down, but an exact match never
disappears.
