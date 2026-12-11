# Manual checklist

Some behavior needs a person: system privacy prompts, real accounts, and file pickers.
Run these checks before a release. Start the local test pages first:

```bash
python3 scripts/test-pages.py
```

Then open http://localhost:8765 in Bosk.

"Verified" shows what was already checked during development (2026-09-23), and how.

## Page behavior (M5)

| Check | Expected | Verified |
|---|---|---|
| /dialogs: alert, confirm, prompt | Each opens as a sheet on the window, with the site name. Confirm returns true/false. | alert and confirm: yes (automated UI test) |
| /popups: target=_blank link | Opens a new tab below the page, selected | Yes |
| /popups: window.open, then close | The new tab closes itself; Bosk goes back to the page that opened it | Close: yes. Return to opener: fixed after the test, check again |
| /download | Saves bosk-test.txt to ~/Downloads (then "bosk-test 2.txt" …). The first download shows a macOS prompt for the Downloads folder. A tab that opened only for the download closes itself. | File saved and unique names: yes. **The macOS prompt blocks Bosk until it is answered** (WebKit asks for the folder on the main thread). |
| Downloads list: a new download | The list opens by itself in the download's window and closes after 5 s when the pointer is not on it. The button has a ring that fills (a short turning arc when the size is not known), then a green check mark for 2 s | Yes (Debug app, 2026-12-11, slow local server, Accessibility API). Not opened by itself when the download tab was the only tab of a private window: the command bar took focus |
| Downloads list: rows | Icon, name, "1 MB of 4 MB · 259 KB/s · 11s left" and a bar; Pause and Cancel. Finished: size and site; buttons under the pointer; click opens, drag copies the file. Right-click: all actions | Rows, buttons, menu: yes. Click to open, drag, the check mark: **not tested** (no real pointer) |
| Pause, Resume, Retry | Pause keeps the partial file; Resume continues from it (Range request); a failed download shows the cause and Retry continues from where it stopped | Yes, the files matched by MD5 |
| Quit with a running download | "Quit and pause downloads?". After a relaunch the download is paused in the list, and Resume continues it | Yes, MD5 matched |
| Private window downloads | Only private windows list them; they are not saved and have no "Where from"; after the last private window closes they leave the list | Yes |
| /auth | A sign-in sheet opens. User "bosk", password "bosk" shows "Signed in". Cancel shows "Sign-in needed". | Cancel: yes. Sign in: **not tested** (no password typed during development) |
| /upload | The file panel opens as a sheet; "Send" shows the byte count | Not tested |
| /form | Type text, do not send, go to another tab: the tab stays awake past the sleep time | Yes (`-BoskSleepAfterSeconds 15`) |
| /media | Bosk asks "Allow localhost to use your camera and microphone?"; macOS may also ask the first time; video shows | Not tested. (The permission method had a wrong signature and was never called; fixed after the M5 tests.) |
| /notifications | "Ask" shows "Allow “localhost” to show notifications?"; the answer is saved, and the site panel shows a Notifications switch. "Page notification" and "Worker notification" show Mac notifications, also after a relaunch. A click shows the tab, and the page shows "clicked" or "worker clicked". With the switch off, no notification shows. | Yes (Debug app, 2026-11-22): prompt, saved answers, switch, banners, both clicks, and after a relaunch. Each tab has its own process pool, so a provider on the first tab's pool only was a bug that showed after a relaunch |
| File > Save as App… | The save panel asks for the app name and the folder (default ~/Applications). The app opens at once in its own window, with its own Dock icon, Cmd+Tab entry and menu bar | Yes (Debug app, 2026-11-22, local test pages) |
| Saved web app: page | The page draws live; Bosk's extensions run in it; clicks, typing (also "déjà vu") and page dialogs (as sheets on the web app's window) work | Yes, except dead keys and other input methods typed by a person (the test typed "é" directly) |
| Saved web app: File > New Window | Another window with its own page of the site | Yes |
| Saved web app: notifications | The prompt is a sheet on the web app's window; notifications show with the web app's name | Prompt and `onshow`: yes. Banner with the web app's name, and its click: not tested |
| Saved web app, Bosk not running | The web app starts Bosk (hidden) and shows its page. When Bosk quits, its web apps quit | Yes |
| Saved web app: scroll, window resize, links, View > Back, site icon | Each works as in a Bosk tab; the app icon is the site's largest icon | Yes (Wikipedia, 2026-11-22). Trackpad scroll by a person: not tested |
| Saved web app: /controls (right-click menu, `<select>` list, select, cut, paste) | The page menu and the list open at the mouse and take clicks; the page stays visible behind them. Check with the web app in front and with a screen video, not screenshots (screenshots draw the page fresh) | Yes, with the real mouse (2026-11-22). Pointer: the hand over links, the I-beam over text, the arrow elsewhere; "Mouse moves seen by the page" counts up |
| Saved web app: /controls target=_blank link | The page opens in a Bosk window, and Bosk comes to the front | Opens in Bosk: yes. Bosk to the front: fixed after the test (macOS lets only the active app activate another app), not tested again |
| A page that does not exist | Bosk's error page with "Try Again". It is not saved in history. | Yes |
| http://example.com (no HTTPS) | Loads (App Transport Security allows web content) | Yes |
| Google sign-in (accounts.google.com) | Sign-in works; Google does not say "browser not supported" | Not tested |
| A pop-up OAuth flow (for example "Sign in with GitHub" on a site) | The pop-up opens as a tab, and after sign-in the site continues | Not tested |
| Video call (for example meet.google.com) | Camera and mic work; the tab does not sleep during the call | Not tested |
| Full-screen YouTube video | Full screen enters and exits | Not tested |
| Cmd+F on a long page | Find bar; Return and Shift+Return go to the next and previous match; Esc closes | Not tested by a person |
| File > Print… (no shortcut: Cmd+P is Search Commands) | Print panel with the page | Not tested |
| Cmd-click a link | Opens in a background tab below the current tab | Not tested |
| Command bar: type a few letters of a visited site | The first row is that site ("Switch to Tab" if it is open) | Yes ("git" → GitHub, Switch to Tab) |
| Command bar: type an address and press Return | The page opens | **Not tested with a real key press** (background test tools cannot press Return) |
| Cmd+Shift+A (Search Tabs) | The command bar opens with every open tab under "Open Tabs"; typing filters; Return switches to the tab, also in another window | List shows: yes. Return and a second window: not tested |
| Cmd+Y (Show All History) | The command bar opens with visited pages under day headers ("Today", …), newest first, with times; typing filters; Up and Down skip the headers | List, header, times, filter: yes. Arrow keys: not tested |
| History list: right-click a row > Remove from History | The row goes away | Not tested |
| History > Clear History… | Asks first; after that, Cmd+Y shows no rows | Not tested |
| Cmd+D on a web page | The page is in the Bookmarks menu; the menu item now says "Remove Bookmark". After a relaunch, the bookmark is still there | Menu and title: yes. Relaunch: not tested |
| Cmd+Option+B (Show Bookmarks) | The command bar lists the bookmarks under "Bookmarks"; Return opens one in a new tab; right-click > Remove Bookmark removes it | List shows: yes. Return and remove: not tested |
| Cmd+T, type part of a bookmark's title | The bookmark row shows above history rows | Not tested (unit test covers the order) |
| A list with more than 10 rows | The list scrolls; the selected row stays visible | Not tested |
| Esc in the command bar | The bar closes | Yes (real key press, Search Commands and Cmd+T bars) |
| Bosk > About Bosk | Settings opens on the About pane, with the new shortcuts in the list | Yes |
| Cmd+P (Search Commands) | The command bar lists every menu bar item under its menu name, with its shortcut; no Undo, Redo, Cut, Copy, Paste, Select All | Yes (real key press) |
| Search Commands: type "new window", Return | A new window opens | Yes (row click and Return) |
| Search Commands: type "new tab", Return | The new-tab bar opens | Yes |
| Search Commands: an item that is off (Window > Remove Window from Set) | The row is gray; it cannot be chosen | Gray: yes. Choosing it: not tested |
| Search Commands: type "bookmark" on a page with a bookmark | "Remove Bookmark" and the bookmark itself show under "Bookmarks" | Yes |
| Search Commands: "tab 2" with two or more tabs | Tab 2 is selected | Not tested |
| Remove Bookmark (menu, Cmd+D, Search Commands) | Asks first; Cancel keeps the bookmark; Remove Bookmark removes it | From Search Commands: yes. Menu and Cmd+D: not tested (same action) |
| Close Window (menu, Cmd+Shift+W, close button, Search Commands) with tabs | Asks first; Cancel keeps the window open | From Search Commands: yes. Others: not tested (same windowShouldClose) |
| Close Window with no tabs, or only pinned tabs | Closes with no question | Not tested |
| Quit with windows open | No question; the session keeps the tabs | Not tested |
| Clear History… from Search Commands | Asks first; Cancel keeps history | Yes |

## Extensions (M6)

| Check | Expected | Verified |
|---|---|---|
| Chrome Web Store page of an extension | "Add to Bosk" in the top bar; the prompt lists the access; the extension button appears | Yes (uBlock Origin Lite and 5 others) |
| uBlock Origin Lite on /ads | "blocked" (about 20 s after install, while WebKit compiles the rules) | Yes |
| An extension's popup | Opens under its button | Yes (test extension, uBlock Origin Lite) |
| A tab that wakes from sleep | Content scripts run in it | Yes (test extension banner) |
| Vimium: press `f` on a page | Link hints | **Not tested** (background tools cannot send keys to a page); the background script fails, see extension-compat.md |
| Bitwarden: sign in in the popup, autofill a login form | Works | **Not tested**; the background script fails, see extension-compat.md |
| Settings > Extensions: switch one off, Remove one | The button goes away; after Remove, the extension is gone after relaunch | Not tested by a person |
| Settings > Extensions > Load an unpacked extension > Choose… with scripts/test-extension | Installs after the prompt | Tested through the Debug option `-BoskInstallExtension`, not through the panel |

## Settings and default browser (M7)

| Check | Expected | Verified |
|---|---|---|
| Settings > Make Default | macOS asks to confirm; after that a link clicked in Mail opens in Bosk | **Not tested** (it changes your Mac's default browser) |
| Settings > default page zoom 150 % | Open and new tabs show pages at 150 % | New tabs: yes (set with `defaults write`). The picker itself: not tested by a person |
| Cmd+= / Cmd+- / Cmd+0 | Zoom one tab; Cmd+0 goes back to the default | Not tested |
| Double-click an .html file in Finder, with Bosk as its app | Opens in a new Bosk tab | Not tested |

## Settings window (panes)

| Check | Expected | Verified |
|---|---|---|
| Open Settings (Cmd+,) and click each pane | General, Tabs, Extensions, Downloads, Privacy, About show their cards | Yes (screenshots, dark and light) |
| General > Appearance: Light, Dark, System | Settings, browser window and sidebar change at once | Light and System: yes |
| General > Appearance on a page that uses `prefers-color-scheme` | The page changes with the setting | Not tested |
| General > Correct spelling as you type: on, then type "teh " in a text field | The word is corrected; with the switch off it is not. If it works only after a relaunch, the row text must say so | **Not tested** (Bosk writes WebKit's `WebAutomaticSpellingCorrectionEnabled` key; not confirmed that WebKit reads it) |
| Tabs > Sleep tabs, launch with `-BoskSleepAfterSeconds 15` | A normal background tab sleeps; a pinned tab stays awake | Not tested (pinned rule: unit test only) |
| Tabs > Sleep tabs off | No tab sleeps, also under memory pressure | Not tested |
| Downloads > Change…, then download /download | The file goes to the new folder. If the folder is deleted later, files go to ~/Downloads | Not tested |
| Downloads > Ask where to save each file, then download | A save panel opens; Cancel stops the download and removes it from the list | Not tested |
| Privacy > History > Clear | Asks first; after that, command bar suggestions show no visited sites | Not tested |
| Privacy > Sign out of everything | Asks first; after that, a site you were signed in to asks you to sign in | Not tested |
| Privacy > Cache > Clear | No prompt; sign-ins stay | Not tested |
| /cookies, first launch with the cookie notice blocker on | "hidden" once the list is downloaded and compiled | Yes (2026-09-28; download and compile about 2 s; after relaunch the saved list is used, no download) |
| Shield > Hide Cookie Notices on localhost (turn off), then /cookies and /ads | The page reloads: /cookies "NOT hidden", /ads still "blocked" | Yes (2026-09-28) |
| Privacy > Hide cookie notices off, then reload /cookies | "NOT hidden"; the shield menu item "Hide Cookie Notices Everywhere" is off | Yes (2026-09-28; turned on again from the shield, the page reloads "hidden") |
| Extensions > paste a store link, and a bare ID | Add turns on; Add shows the permission prompt and installs | Not tested |
| Extensions > Open the Store | chromewebstore.google.com opens in a tab of a browser window | Not tested |
| Extensions > … > Reload on an unpacked extension, after a change in its folder | The change takes effect; permissions stay | Not tested |
| Extensions > … > Remove | The extension is gone, also after relaunch | Not tested |
| About > Send Feedback | A GitHub new-issue page opens with the Bosk and macOS versions in the text | Not tested |
| About > Check now | Off in builds without a Sparkle feed ("Not set up in this build") | Yes (Debug build) |
| Bosk > Check for Updates… | Off (gray) in builds without a Sparkle feed. About Bosk, Settings…, File > New Window and Close Tab stay on | Yes (Debug build; the item cannot be pressed, the others can) |

## Private windows

A test server that sets a cookie on `/set` and shows the cookies it gets on `/show` is enough for the cookie checks.

| Check | Expected | Verified |
|---|---|---|
| ⇧⌘N, File > New Private Window, and Search Commands "private" | A window with "Private" in the top bar opens; the command bar is open | Yes (shortcut and Search Commands) |
| Settings > About shortcut list | Has "New Private Window ⇧⌘N" | Not tested (the list is made from the menu) |
| Open `/set` in a private window, then `/show` in a normal window | Private: the cookie; normal: no cookie | Yes |
| Close all private windows, open a new one, open `/show` | No cookie | Yes |
| A page in a private window, with an extension that has content scripts | The extension does not run; no extension buttons in the top bar | Yes (test extension banner) |
| Pages from a private window in history, the command bar, or `history.sqlite` | Not there; the private command bar shows no history | Yes (`history.sqlite`) |
| Quit with a private window open, then open Bosk | The private window does not come back; `session.json` has none of its tabs | Yes |
| Favicons and Reader articles of private tabs | No new files in `Caches/Bosk/Favicons` or `Reader` | Favicons: yes. Reader: not tested |
| Pin Tab, Bookmark This Page, Show All History in a private window | Off or not in the menu | Not tested |
| Drag a tab between a private and a normal window | The drop is refused | Not tested |
| Allow ads on a site in a private window, then close all private windows | The normal window still blocks ads on that site; a new private window blocks them again | Not tested |
