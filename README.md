<img src="Assets/RayPick.png" width="96" alt="RayPick clipboard and pointer icon">

# RayPick

**[Download RayPick for macOS](https://github.com/anwarulislam/RayPick/releases/latest/download/RayPick.dmg)** · [Releases and checksums](https://github.com/anwarulislam/RayPick/releases)

A native macOS menu-bar app for searching and pasting from Raycast Clipboard History. Press **⌥⌘V** for a compact list at the pointer or click the clipboard icon for the same list below the menu bar.

RayPick uses Raycast’s existing history. It does not run a clipboard recorder or maintain a second history database.

## Install

RayPick requires macOS 13 or later and Raycast with Clipboard History enabled. It uses the English Raycast interface.

1. Open **RayPick.dmg**, drag **RayPick.app** into **Applications**, and eject the disk image.
2. Open RayPick from Applications. The universal download contains Apple silicon and Intel builds. It is ad-hoc signed and has not been notarized by Apple, so macOS may block the downloaded app.
3. Enable **RayPick** in **System Settings → Privacy & Security → Accessibility**. If it is missing, click **+** and choose the installed app. After an update you may need to remove the previous entry with **−** and add it again.

### Build from source

With the Xcode Command Line Tools installed, run these commands to build for your Mac in `~/Applications` and grant Accessibility access as above.

```sh
git clone https://github.com/anwarulislam/RayPick.git
cd RayPick
./build.sh
open "$HOME/Applications/RayPick.app"
```

## Use

| Action | How |
| --- | --- |
| Open at the pointer | Press ⌥⌘V or your recorded shortcut |
| Open under the menu bar | Click the clipboard icon |
| Browse pins | Press ↑ from the newest recent item or click the pin count beside search. Click the count again to collapse the section. |
| Search history | Type in the search field |
| Navigate | Use ↑ and ↓, scroll, or hover |
| Preview | Leave an entry highlighted for one second. Long text scrolls and images expand beside the list. |
| Paste | Press Return or click an entry |
| Dismiss | Press Escape, click away, or press the shortcut again |
| Settings | Click **Settings…** or the shortcut in the menu-bar footer, or press ⌘, in either picker |
| Quit | Choose **Quit** in the menu-bar panel or press ⌘Q in either picker |

Both pickers start on the newest recent item. Pinned entries stay collapsed above the recent list until you expand them. Then you can scroll, preview and paste them like any other entry. If a search returns only pins, RayPick shows them automatically.

### Settings

Click the shortcut button, press a new combination, and choose **Save**. Use Command, Option or Control with a key, or use a function key. Escape cancels recording. RayPick temporarily releases its shortcut while Settings is open.

**Visible items** defaults to 10. Enter a positive whole number such as 20 or 30, or use the stepper. Each panel fits as many complete rows as the display allows.

**Background opacity** changes the frosted background of the list and previews from 0% to 100%. The slider shows a temporary preview, and text and images stay fully opaque. macOS Reduce Transparency overrides this setting.

**Show in menu bar** controls the clipboard icon. With the icon hidden, press ⌘, in the picker or reopen the running app from Finder to get back to Settings. The icon stays available if the shortcut needs attention.

**Open at login** starts the installed copy for your account using a per-user LaunchAgent. The command-line equivalents for a source install are `./login.sh enable` and `./login.sh disable`.

**Reset Defaults** restores ⌥⌘V, 10 rows, 76% opacity, a visible menu-bar icon and automatic launch off. Choose **Save** to apply changes.

## How it works

The resident process draws a lightweight panel at the pointer or under the menu bar as soon as you open RayPick. A short-lived instance of the same app takes over at the same position and carries over your early search text or selection. RayPick waits until the picker is on screen before asking Raycast for history. Pressing Escape before that request cancels it entirely.

After the first load, both pickers immediately show up to ten recent previews from the previous unfiltered list. The resident process keeps short labels, image references and the pin count in memory until you quit. It never saves the cache to disk. A deleted entry can briefly appear until the live list arrives. If you choose a preview during refresh, RayPick waits for a unique matching live entry before pasting.

RayPick opens Raycast’s Clipboard History command, hides its window using Accessibility and reads its search results. At the default size, highlighting item eight requests more rows before you reach the bottom. Taller lists can request more rows immediately. RayPick joins overlapping result pages in memory for the current search and checks the destination application before asking Raycast to paste.

Text previews use Raycast’s detail pane when available and fall back to the row label. Thumbnails and large previews are decoded from local files referenced by Raycast in its clipboard folder. RayPick does not require Screen Recording, Hammerspoon or a network service.

**Limitations.** Raycast can flash briefly while refreshing the list. Other Raycast windows can be hidden temporarily. The integration depends on Raycast’s accessibility labels and window structure, which can change between releases. RayPick is an independent project.

## Releases

The [release workflow](.github/workflows/release.yml) runs on a macOS runner. A manual run tests and packages the app without publishing a release. To publish, update both version fields in `Info.plist`, commit the changes and push a tag matching the short version, such as `v1.4.0`. The workflow verifies the tag and publishes `RayPick.dmg` and `RayPick.dmg.sha256`.

Run `./scripts/package.sh` to create the same disk image under `.build/release`. To verify a downloaded image, put both release files in one directory and run `shasum -a 256 -c RayPick.dmg.sha256` there.

## Test and remove

Run the synthetic picker checks in a logged-in macOS desktop session. They exercise row sizing, pagination, selection and preview timing using sample data.

```sh
"$HOME/Applications/RayPick.app/Contents/MacOS/RayPick" --test
```

To uninstall, disable automatic launch if enabled, quit RayPick, remove the installed app and remove its Accessibility permission. To remove saved preferences too, run `defaults delete io.github.anwarulislam.RayPick`.
