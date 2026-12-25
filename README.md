# Flit

A free, open source window switcher for Mac. Press ⌘ Tab, see your windows, and pick the one you want.

- See a preview of each window before you switch
- Search your windows by name
- Close, minimise, hide or quit without leaving the switcher
- Choose thumbnails, icons or a list
- Small, with no dependencies. It goes online only to check for updates, when you ask it to

## Install

You need macOS 14 or later and a Mac with Apple silicon.

1. [Download Flit](https://github.com/IamMohitM/flit/releases/latest/download/Flit.dmg), open it, drag Flit to your Applications folder and open it from there.

   Or install it with [Homebrew](https://brew.sh), then open it from Applications:

   ```bash
   brew install --cask iammohitm/tap/flit
   ```

2. Allow **Accessibility** when asked (macOS 27 calls it Device Control and Data Access). Flit needs it to see and switch windows.
3. Allow **Screen Recording** if you want window previews. This one is optional.

### Updates

Choose **Check for Updates…** in the menu bar, or go to Settings > General. Flit downloads the new version, checks it is signed by the developer, and relaunches. You can also turn on a daily check there. It is off by default.

### Build it yourself

With [Xcode](https://developer.apple.com/xcode/) installed, this makes `build/Flit.app` for your Mac's own chip:

```bash
git clone https://github.com/IamMohitM/flit.git
cd flit
./scripts/build.sh
```

## Shortcuts

| Press | To |
| --- | --- |
| ⌘ Tab | Switch between apps |
| ⌥ Tab | Switch between windows of the current app |
| ⌘ ` or ⌥ ` | Go backwards while the switcher is open |
| Arrow keys, 1–9 | Move to a window |
| / | Search |
| W, M, H, Q, F | Close, minimise, hide, quit, full screen |
| Return | Switch |
| Esc | Cancel |

You can change all of these in Settings.

## Good to know

- Flit uses some private macOS features, so it can't be on the Mac App Store, and a macOS update could break parts of it.
- Quitting Flit gives you the normal ⌘ Tab back straight away.

## Problems and changes

If something doesn't work, [open an issue](https://github.com/IamMohitM/flit/issues) and include your macOS version. To change the code, open a pull request. Run `swift test` first.

## Licence

[MIT](LICENSE)
