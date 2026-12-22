<div align="center">

<img src="docs/icon.png" width="112" alt="My Mac Meet Recorder icon">

# My Mac Meet Recorder

A light screen recorder for meetings on a Mac. It records the picture, the others, and you.

</div>

## Features

- **One button:** start and stop from a small window or the menu bar
- **Both sides of the conversation:** the meeting's sound and your microphone, mixed so that every player plays both
- **1080p in small files:** three sizes to choose from, as MP4 with HEVC, or H.264 for older Windows PCs
- **The whole screen or one window**
- **Safe:** the file is written as you go, so a crash loses only the last seconds
- **Private:** no network connections and no account

## Install

You need macOS 15 or later.

1. Download `MyMacMeetRecorder.dmg` from the [latest release](../../releases/latest), open it, and drag the app onto **Applications**.
2. The app is not notarized by Apple, so macOS blocks it the first time. Allow it in **System Settings > Privacy & Security > Open Anyway**.
3. Allow **Screen & System Audio Recording** and **Microphone** when asked, then open the app again.

## Good to know

- **Ask first.** Tell everyone that you are recording, and check your company's rules and the law where you are.
- **Use headphones.** With loudspeakers, your microphone also hears the others, and they echo in the recording.
- When you record one window, only the sound of that window's app is recorded. Record the whole screen to get all sound.
- Your own voice is recorded even while you are muted in the meeting.

## Build it yourself

```bash
git clone https://github.com/TahirMansuri/MyMacMeetRecorder.git
cd MyMacMeetRecorder
bash build.sh
```

This needs Apple's Command Line Tools (`xcode-select --install`).

## Developer

Made by [Tahir Mansuri](https://github.com/TahirMansuri).

## License

[MIT](LICENSE)
