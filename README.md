<div align="center">
  <img src="docs/logo.svg" width="112" alt="">
  <h1>Looksee</h1>
  <p><b>Find any image on your Mac by describing it.</b></p>
  <p>
    <a href="https://github.com/mashfadel/looksee/releases/latest/download/Looksee.dmg"><b>Download for Mac</b></a>
    &nbsp;&nbsp;
    <a href="https://mashfadel.github.io/looksee/">See it in action</a>
    &nbsp;&nbsp;
    <a href="#make-it-your-own-with-an-agent">Make it your own</a>
  </p>
  <img src="docs/screenshots/video-call.png" width="760" alt="Looksee with the search video call and two pictures of video calls found">
</div>

You take a lot of screenshots and can never find them again, because the file names say nothing. Looksee sits in your menu bar. Press <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>Space</kbd>, type what was in the picture, and it comes up.

- **Searches by what is in the image.** "Video call" finds pictures of calls, not only pages with those words on them.
- **Reads the text in images too**, and marks where your words appear.
- **Private.** Everything happens on your Mac. The app has no network code at all.
- **Free.** No account, no API key, no subscription.

## Install

You need a Mac with Apple silicon and macOS 27 or later. There are three ways to get Looksee.

### 1. Download it

1. [Download Looksee.dmg](https://github.com/mashfadel/looksee/releases/latest/download/Looksee.dmg), open it, and drag Looksee to Applications.
2. Open Looksee from Applications.
3. Choose whether to search all your images or just screenshots. macOS asks about each folder once.

Apple has scanned the download for malware, so it opens like any other app. macOS asks once if you are sure, as it does for anything from the internet.

### 2. Build it from the source

You need [Xcode 27](https://apps.apple.com/app/xcode/id497799835), opened once so that it can finish installing. You don't need a paid developer account.

```sh
git clone https://github.com/mashfadel/looksee.git
cd looksee
./install.sh
```

The script builds the app, puts it in Applications and opens it. It replaces a downloaded copy and keeps your search library.

### 3. Let an agent do it

Paste this into Claude Code, Codex, Cursor, or any coding agent that can run commands on your Mac:

```text
Install Looksee on this Mac from https://github.com/mashfadel/looksee.
Clone it, read AGENTS.md, check that this Mac has macOS 27 and Xcode 27, then run ./install.sh.
If something is missing, tell me what to install and wait for me.
```

## Make it your own with an agent

The code is small, about 3,300 lines of Swift with no outside packages, and [AGENTS.md](AGENTS.md) tells an agent where everything is, how to test a change and what to leave alone. You don't need to know Swift.

1. [Fork this repository](https://github.com/mashfadel/looksee/fork) if you want to keep your version on GitHub. Otherwise skip this.
2. Paste this into your agent, with your own wish in the third line:

```text
Clone https://github.com/mashfadel/looksee (or my fork) and read AGENTS.md first.
I want my own version of it, with this change:
[open with Control-Space instead of Option-Shift-Space]
Make the change, run the tests, then run ./install.sh so I can try it.
Keep everything on my Mac: no network calls and no paid services.
```

3. Try it, tell the agent what to adjust, and let it run `./install.sh` again.

Some things to ask for:

| Ask for | What changes |
|---|---|
| "Open with Control-Space" | The keyboard shortcut |
| "Use green instead of yellow" | The highlight color |
| "Call it Peek and give it a new icon" | The name, icon and app ID, so it can sit next to the original |
| "Skip any folder called Archive" | What gets searched |
| "Return should copy the image instead of enlarging it" | What the keys do |
| "Add a Share button next to Copy" | The buttons under the results |
| "Write the descriptions in Spanish" | The extra detail added to each image |
| "Prefer newer images when several match" | The order of the results |

If you make something other people would like, open a pull request.

## Use it

Click the icon in the menu bar or press <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>Space</kbd> from any app. Right-click the icon for settings.

<img src="docs/screenshots/wifi-password.png" width="620" alt="Looksee with the search wifi password, showing a chat and a sign with the matching words marked">

| Key | What it does |
|---|---|
| <kbd>↓</kbd> | Browse your newest images, or move into the results |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Move between results |
| <kbd>Return</kbd> | Enlarge the image. Press again to open it |
| <kbd>⌘</kbd> <kbd>C</kbd> | Copy the image |
| <kbd>⌘</kbd> <kbd>⌥</kbd> <kbd>C</kbd> | Copy the text in the image |
| <kbd>⌘</kbd> <kbd>R</kbd> | Show it in Finder |
| <kbd>⌘</kbd> <kbd>O</kbd> | Open it |
| <kbd>Esc</kbd> | Go back a step, then close |

You can also drag a result into any other app.

Searches can include a time: `receipt last month`, `whiteboard in march`, `screenshots yesterday`.

## What happens when you first open it

Looksee goes through your images once. You can search straight away, and the line under the search field says how far it has got, for example "12 matches so far. Searched 8,203 of 19,826 images".

After that it adds detail in the background: it reads small text and writes a short description of each image. This takes hours for a big library and only sharpens the results. It pauses on battery.

New images are picked up as they are saved.

## How it works

Looksee uses AI, and all of it runs on your Mac:

| What | How |
|---|---|
| Matching a description to a picture | [TinyCLIP](https://github.com/wkcn/TinyCLIP), a small open model built into the app |
| Reading text in images | Apple's Vision framework |
| Descriptions, and searches typed in other scripts such as Arabic | Apple Intelligence, if it is turned on |

Without Apple Intelligence you can still search. You only miss the descriptions and the translation.

## Privacy

- Your images are read where they are. They are never uploaded, moved or changed.
- What Looksee learns about them, with a small thumbnail of each, is stored in `~/Library/Application Support/Looksee`. Text found in your images is part of that.
- Images that exist only in iCloud are skipped, because reading them would download them. So is the Photos library.

## Questions

**It didn't find an image I know I have.** Check that its folder is turned on in Settings. Then describe what you would see in it, such as "blue chart with a line going up", or a few words that were in it.

**Which files does it search?** Any image format macOS can open, such as PNG, JPEG, HEIC, WebP and GIF. Icons, SVGs and files under 6 KB are left out.

**Do I have to download an AI model?** No. The picture model is inside the app and in this repository, so both ways of installing include it. Looksee never downloads anything.

**How big is it?** About 85 MB, almost all of it the picture model.

**How do I remove it?** Quit it from the menu bar icon, then delete Looksee from Applications and the folder `~/Library/Application Support/Looksee`.

## For developers

```sh
cd Core && swift test                 # tests for indexing and search
open Looksee.xcodeproj                # the app
```

[AGENTS.md](AGENTS.md) has the map of the code, the settings for trying things without touching your real library, and how the search is tuned. `Looksee.xcodeproj` is made from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Licence

[MIT](LICENSE). TinyCLIP is also MIT, see [its notice](App/Resources/Models/LICENSE.txt).
