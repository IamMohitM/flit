# Flit

A small, native window switcher for macOS 14 and later. Swift, no dependencies, no network connections.

    ./scripts/build.sh      # builds build/Flit.app
    swift test              # runs the tests

Move `build/Flit.app` to Applications, open it, and allow Accessibility (called Device Control and Data Access on macOS 27). Screen Recording is optional and only used to draw previews.

## Keys

| Key | Action |
| --- | --- |
| ⌘ Tab | Applications |
| ⌥ Tab | Windows of the current app |
| ⌘ ` or ⌥ ` | Go backwards while the switcher is open. ⇧ works too |
| Arrows, 1–9 | Move, jump |
| / | Search by title or app |
| W M H Q F | Close, minimize, hide, quit, full screen |
| Return, Esc | Switch, cancel |

Everything can be changed in Settings, or in `~/Library/Application Support/Flit/settings.json`, which is reloaded when you save it.

## How it is built

- `Sources/Flit` is the background agent. It keeps a live window list from accessibility notifications, so opening the switcher does not scan. Previews are captured on demand, shrunk at once, and freed after 20 idle seconds.
- `Sources/FlitSettings` is the settings window. It is a separate process, so its memory is freed when it closes.
- `Sources/FlitKit` is shared: settings, layout, the hotkey state machine and the switcher view.

macOS has no public API for Spaces, capturing minimized windows or raising a single window, so `SkyLight.swift` uses private ones, looked up at run time. That rules out the Mac App Store, and a macOS update could disable those features.
Shortcuts are read with an event tap and nothing is changed system-wide, so quitting Flit restores ⌘ Tab immediately.
