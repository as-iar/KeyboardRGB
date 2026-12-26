# Keyboard RGB

A Mac menu bar app that lights up a URX Core75 keyboard in time with your music and your typing.

- **Music effects:** spectrum, mirror, beat pulse and bass ripple, from whatever the Mac is playing.
- **Key press effects:** nine styles, including shockwave, starburst, fountain and heat trail.
- **Colours:** six palettes or your own colour, with brightness, glow and speed settings.
- **Live preview:** a window showing every style on an on-screen keyboard.

Audio is read directly from macOS, so no virtual audio driver is needed, and it is never saved or sent anywhere.

## Install

Needs macOS 14.4 or later and Xcode's command-line tools.

1. Download the macOS version of [ColorHoster](https://github.com/Azarattum/ColorHoster/releases) and put the `ColorHoster` file in this folder. Keyboard RGB uses it to talk to the keyboard, and starts and stops it for you.
2. Run `./install.sh`. This builds the app and installs it in Applications.
3. Open Keyboard RGB and allow the audio and key press permissions it asks for.

## Other keyboards

The key layout is written for the URX Core75. Another keyboard needs VIA per-key RGB support, its own VIA `.json` file in place of `URX_Core75_VIA.json`, and changes to `rowSpecs` and `macKeyCodes` in `KeyboardRGB.swift`.
