# RayPick

A native macOS menu-bar app for searching and pasting from Raycast Clipboard History. Press **⌥⌘V** for a compact list at the pointer or click the clipboard icon for the same list below the menu bar.

RayPick uses Raycast’s existing history. It does not run a clipboard recorder or maintain a second history database.

## Install

You’ll need macOS, Raycast with Clipboard History enabled, and the Xcode Command Line Tools. RayPick uses the English Raycast interface. It was developed against Raycast 2.16 on Apple silicon.

```sh
git clone https://github.com/anwarulislam/RayPick.git
cd RayPick
./build.sh
open "$HOME/Applications/RayPick.app"
```

Enable **RayPick** in **System Settings → Privacy & Security → Accessibility**. If the app is missing, click **+**, press **⌘⇧G**, and enter `~/Applications/RayPick.app`. The local build is ad-hoc signed. After replacing it, you may need to remove the old entry with **−** and add the new app again.

To start RayPick at login, run `./login.sh enable`. To stop launching it automatically, run `./login.sh disable`.

## Use

| Action | How |
| --- | --- |
| Open at the pointer | Press ⌥⌘V or your recorded shortcut |
| Open under the menu bar | Click the clipboard icon |
| Search history | Type in the search field |
| Navigate | Use ↑ and ↓, scroll, or hover |
| Preview | Leave an entry highlighted for one second. Long text scrolls and images expand beside the list. |
| Paste | Press Return or click an entry |
| Dismiss | Press Escape, click away, or press the shortcut again |
| Settings | Click the clipboard icon, then **Settings…** or press ⌘, in that panel |
| Quit | Choose **Quit** at the bottom of the menu-bar panel |

### Settings

Click the shortcut button, press a new combination, and choose **Save**. Use Command, Option or Control with a key, or use a function key. Escape cancels recording. RayPick temporarily releases its shortcut while Settings is open.

**Visible items** defaults to 10. Enter a positive whole number such as 20 or 30, or use the stepper. Each panel fits as many complete rows as the display allows. **Reset Defaults** restores 10 rows and ⌥⌘V when saved.

## How it works

The resident process owns the menu-bar button and global shortcut. It starts a short-lived instance of the same executable for the picker or settings window. Closing the window releases the UI and image buffers.

RayPick opens Raycast’s Clipboard History command, hides its window using Accessibility and reads its search results. At the default size, highlighting item eight requests more rows before you reach the bottom. Taller lists can request more rows immediately. RayPick joins overlapping result pages in memory for the current search and checks the destination application before asking Raycast to paste.

Text previews use Raycast’s detail pane when available and fall back to the row label. Thumbnails and large previews are decoded from local files referenced by Raycast in its clipboard folder. RayPick does not require Screen Recording, Hammerspoon or a network service.

**Limitations.** Raycast can flash briefly while opening. Other Raycast windows can be hidden temporarily. The integration depends on Raycast’s accessibility labels and window structure, which can change between releases. RayPick is an independent project.

## Test and remove

Run the synthetic picker checks in a logged-in macOS desktop session. They exercise row sizing, pagination, selection and preview timing using sample data.

```sh
"$HOME/Applications/RayPick.app/Contents/MacOS/RayPick" --test
```

To uninstall, disable automatic launch if enabled, quit RayPick, remove the app from `~/Applications` and remove its Accessibility permission. To remove the saved shortcut and list size too, run `defaults delete io.github.anwarulislam.RayPick`.
