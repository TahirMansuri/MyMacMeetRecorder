<div align="center">

<img src="docs/icon.png" width="112" alt="My Mac Meet Recorder icon">

# My Mac Meet Recorder

### Record a meeting on your Mac — the picture, the others, and you.

A light recorder that captures the meeting's sound and your microphone together, in small MP4 files.

<br>

[![Download for macOS](https://img.shields.io/badge/Download_for_macOS-MyMacMeetRecorder.dmg-26969e?style=for-the-badge&logo=apple&logoColor=white)](../../releases/latest/download/MyMacMeetRecorder.dmg)

![macOS 15 or later](https://img.shields.io/badge/macOS-15%2B-3a60b8?style=flat-square&logo=apple&logoColor=white)
![Apple silicon and Intel](https://img.shields.io/badge/Apple_silicon_%2B_Intel-universal-3a60b8?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-macOS-F05138?style=flat-square&logo=swift&logoColor=white)
[![MIT license](https://img.shields.io/badge/License-MIT-26a69a?style=flat-square)](LICENSE)

[✨ Features](#-features) • [🚀 Install](#-install) • [🎙️ Use](#%EF%B8%8F-use) • [🔐 Permissions](#-permissions) • [🛠️ Build](#%EF%B8%8F-build-it-yourself) • [👤 Developer](#-developed-by)

</div>

---

## 💡 Why My Mac Meet Recorder?

A meeting has two sides of the conversation, and most screen recorders catch only one: either what comes out of your speakers or what goes into your microphone, not both. My Mac Meet Recorder records the meeting's sound **and** your voice, mixes them, and keeps the file small enough to send.

| | Ordinary screen recorder | My Mac Meet Recorder |
| :--- | :--- | :--- |
| **The other people** | Only if you play them out loud | Recorded straight from the app |
| **Your voice** | Usually not | Recorded from your microphone |
| **The two together** | Separate, or missing one | Mixed so every player plays both |
| **File size** | Large | ~180 to ~950 MB an hour, your choice |

## ✨ Features

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>⏺️ One button</h3>
      Start and stop from a small window or the menu bar.
    </td>
    <td width="33%" valign="top">
      <h3>🗣️ Both sides</h3>
      The meeting's sound and your microphone, mixed so every player plays both.
    </td>
    <td width="33%" valign="top">
      <h3>🪶 Small files</h3>
      1080p at three sizes, as MP4 with HEVC, or H.264 for older Windows PCs.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🖥️ Screen or window</h3>
      Record the whole screen, or just one window.
    </td>
    <td valign="top">
      <h3>💾 Crash-safe</h3>
      The file is written as you go, so a crash loses only the last seconds.
    </td>
    <td valign="top">
      <h3>🔒 Private</h3>
      No network connections and no account.
    </td>
  </tr>
</table>

## 🚀 Install

1. **[Download `MyMacMeetRecorder.dmg`](../../releases/latest/download/MyMacMeetRecorder.dmg)** and open it.
2. Drag **My Mac Meet Recorder** onto **Applications**, then open it from there.
3. Allow the two [permissions](#-permissions) when asked, then open the app again.

> [!IMPORTANT]
> My Mac Meet Recorder is not notarized by Apple, so macOS blocks it the first time. Go to **System Settings > Privacy & Security** and click **Open Anyway**.

## 🎙️ Use

| Do this | To |
| :--- | :--- |
| Click **Record** | Start. Pick the whole screen or one window |
| Click **Stop** | Finish and save the MP4 |
| Choose a **size** | Trade quality for a smaller file |

> [!TIP]
> Use headphones. With loudspeakers your microphone also hears the others, and they echo in the recording. When you record a single window, only that app's sound is captured — record the whole screen to get every sound. Your own voice is recorded even while you are muted in the meeting.

## 🔐 Permissions

Both are in **System Settings > Privacy & Security**, and macOS asks for them the first time.

| Permission | Used for | Required |
| :--- | :--- | :---: |
| **Screen & System Audio Recording** | The picture and the meeting's sound | ✅ |
| **Microphone** | Your voice | ✅ |

## ⚖️ Before you record

Tell everyone that you are recording, and check your company's rules and the law where you are.

## 🛠️ Build it yourself

You need macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/TahirMansuri/MyMacMeetRecorder.git
cd MyMacMeetRecorder
bash build.sh
```

The script creates `MyMacMeetRecorder.dmg` and opens it. Drag the app onto **Applications**.

The code is in [`Sources`](Sources): the recorder in `Recorder.swift`, the video sizes in `VideoEncoder.swift`, and the sound mixing in `Mixer.swift`.

<details>
<summary><b>📦 Publish a new version</b></summary>

<br>

1. Change the version in `build.sh` and the notes in `docs/release-notes.md`, then push to `main`.
2. [Create a release](../../releases/new) with a new tag, such as `v0.2.1`, and leave its description empty.

GitHub builds the `.dmg` and attaches it to the release.

</details>

## 👤 Developed by

<table>
  <tr>
    <td width="130" align="center" valign="middle">
      <a href="https://github.com/TahirMansuri"><img src="https://github.com/TahirMansuri.png?size=200" width="100" alt="Tahir Mansuri"></a>
    </td>
    <td valign="middle">
      <h3>Tahir Mansuri</h3>
      <b>Lead System Engineer &amp; HOD, IMRD College</b><br>
      8+ years of experience in IT, systems engineering and software development
      <br><br>
      <a href="https://github.com/TahirMansuri"><img src="https://img.shields.io/badge/GitHub-TahirMansuri-181717?style=flat-square&logo=github" alt="GitHub: TahirMansuri"></a>
      <a href="https://github.com/TahirMansuri/MyMeetRecorderAndroid"><img src="https://img.shields.io/badge/Also_by_Tahir-Meet_Recorder_for_Android-8e5bd6?style=flat-square" alt="Also by Tahir: Meet Recorder for Android"></a>
    </td>
  </tr>
</table>

## 🤝 Contributing

Found a bug or have an idea? [Open an issue](../../issues) or send a pull request.

If My Mac Meet Recorder helps you, a ⭐ helps other people find it.

## 📄 License

Released under the [MIT License](LICENSE). © 2026 Tahir Mansuri
