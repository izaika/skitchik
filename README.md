# Skitchik

A tiny macOS app for annotating screenshots: arrows, ellipses, rectangles, text and blur.

1. Take a screenshot to the clipboard (⌘⇧4 if you have set it to copy to the clipboard, or ⌃⌘⇧4).
2. Open Skitchik from Spotlight: the picture from the clipboard is already in the window. If it is not, press ⌘V.
3. Draw, then press ⌘C. The annotated picture is in the clipboard and the app quits.

## Installation

Requires macOS 14+ and the Command Line Tools (`xcode-select --install`).

```sh
./build.sh
```

This builds the app and installs it as `/Applications/Skitchik.app`. To run the checks: `./build.sh test`.

## Keys

| Key | Action |
|---|---|
| 1 | Arrow (selected on launch) |
| 2 | Ellipse, with ⇧ a circle |
| 3 | Rectangle, with ⇧ a square |
| 4 | Rounded rectangle |
| 5 | Text: Enter finishes, ⇧Enter starts a new line, double click edits |
| 6 | Blur |
| Tab | Next color |
| ⌘+ / ⌘− | Line width and text size |
| Delete | Delete the selected mark |
| ⌘Z / ⇧⌘Z (buttons ↶ ↷) | Undo / redo |
| ⌘V | Paste a picture from the clipboard |
| ⌘C | Copy the result and quit |

Drag a shape by its line to move it. A blur can be grabbed while tool 6 is selected.
Color and size apply to the selected mark and are remembered.

A selected mark has handles:

- arrow: both ends, to change its direction and length;
- ellipse, rectangles and blur: corners and middles of the sides; hold ⇧ on a corner to keep a square or a circle;
- text: the lower right corner changes the size.

To start a new shape right at a handle of the selected one, press Esc first.

## Clipboard access

⌘V always works. To insert the picture by itself, macOS may ask for permission once.
You can change the answer in System Settings → Privacy & Security → Paste from Other Apps → Skitchik.

The app is signed locally (ad hoc), so macOS may ask again after a rebuild.
