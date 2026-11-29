# King Kong Mixer

A small menu bar sound mixer for macOS 15+ (built and tested on macOS 26).

- Mute, unmute, or change the volume of each app separately
- Choose the output device (speakers or headphones) and its volume, and mute it
- Choose the input device (microphone) and its input level, and mute it
- Per-app settings are remembered and re-applied when the app plays again

## Build and install

```bash
./build.sh            # builds and installs to /Applications/King Kong Mixer.app
./build.sh --no-install
```

Only the Xcode Command Line Tools are needed. The first time you change an app's volume,
macOS asks for **System Audio Recording** permission. Per-app volume needs it. If you denied
it, turn it on under System Settings › Privacy & Security › Screen & System Audio Recording.

## How per-app volume works

Each adjusted app gets a Core Audio *process tap* (`CATapDescription`, macOS 14.2+) with
`.mutedWhenTapped`, which silences the app's normal output. A private aggregate device made
of the current output device plus that tap plays the audio back with our gain applied.
Apps left at 100% and unmuted have no tap at all. Quitting King Kong Mixer returns every app
to normal volume.

## Credits

King Kong Mixer builds on two open-source projects:

- **[FineTune](https://github.com/ronitsingh10/FineTune)** by Ronit Singh (GPL v3). Per-app volume
  works the same way it does in FineTune. Adapted from it: the list of hidden system processes,
  grouping helper processes under their app, keeping headset microphones off while tapping,
  Bluetooth drift-compensation handling, and the volume ramp.
- **[AudioCap](https://github.com/insidegui/AudioCap)** by Guilherme Rambo (BSD 2-Clause). Adapted
  from it: the process tap and aggregate device setup, and the System Audio Recording permission check.

Each adapted part is marked with a comment in the source. See
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for the original license notices.

## License

Because it includes code adapted from FineTune, King Kong Mixer is released under the
[GNU General Public License v3.0](LICENSE). You may use, change and share it; if you share a
modified version, you must share its source code under the same license.

## Files

- `Sources/AppVolumeTap.swift`: the tap, the aggregate device and the real-time gain callback
- `Sources/AudioApps.swift`: finds apps using audio and groups helper processes under their app
- `Sources/Devices.swift`: lists and switches input/output devices, plus their volume and mute
- `Sources/MixerModel.swift`: app state, saved settings, and keeping taps in sync
- `Sources/MixerView.swift`: the SwiftUI interface
- `Sources/SelfTest.swift`: hidden diagnostics (`open "King Kong Mixer.app" --args --selftest out.txt`)
