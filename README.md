# Skitchik

A tiny macOS app for annotating screenshots: arrows, ellipses, rectangles, text and blur.

## Why

After updating to macOS 27, the built-in screenshot tool stopped working the way I like. I would
press ⌘⇧4, and instead of the picture landing in the clipboard I got an extra window where I had
to click Share and then Copy.

Most of my screenshots don't need any editing. I just want them in the clipboard, right away.
So the everyday case stays with the system: ⌘⇧4 copies straight to the clipboard
([one script](#make-4-copy-to-the-clipboard) sets that up).

Now and then a screenshot does need an arrow or a note. I used to use Skitch for that, but
could not find it anymore, so this is my small replacement: open it from Spotlight, draw, ⌘C.

## Make ⌘⇧4 copy to the clipboard

You can use this without the app.

```sh
git clone https://github.com/izaika/skitchik.git
cd skitchik
./setup-screenshots.sh
```

The script changes how the built-in screenshot tool behaves:

- screenshots (⌘⇧3, ⌘⇧4, ⌘⇧5) go to the clipboard instead of being saved as files;
- the floating thumbnail in the corner is turned off, also for screen recordings.

`./setup-screenshots.sh --undo` restores the settings you had before.
It was made for macOS 27. It also sets the key that earlier versions use, but I have not tried it there.

The same can be done by hand: ⌘⇧5 → Options → save to Clipboard, and untick Show Floating Thumbnail.

## Using the app

1. Take a screenshot to the clipboard (⌘⇧4 after the script above, or ⌃⌘⇧4).
2. Open Skitchik from Spotlight: the picture from the clipboard is already in the window. If it is not, press ⌘V.
3. Draw, then press ⌘C. The annotated picture is in the clipboard and the app quits.

## Installation

Requires macOS 14+ and the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/izaika/skitchik.git
cd skitchik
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
