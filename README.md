# Boring Notch Display

A Mac notch app for the small things you would otherwise open a window for. It reads you the morning's news and mail, answers Claude Code and Codex, shows how much of your 5-hour and weekly limits is left, types what you say, keeps the Mac awake and dims the other monitor.

Free and open source, for macOS 14 and later, on Apple silicon and Intel.

**[Download for Mac](https://github.com/AarnavBaddam/boring.notch/releases/latest/download/Boring-Notch-Display.dmg)** · **[Website](https://macnotch.web.app)**, where you can try the notch first · [All versions](https://github.com/AarnavBaddam/boring.notch/releases)

![The Brief tab in the open notch: a sunrise, a summary in three sentences, and the headlines under it](.github/pictures/brief.jpg)

## What it does

### A brief, morning and evening

At 7:30, or as soon as you are back at your Mac, a line comes down from the notch: *Morning brief, 9 headlines, 2 mails to answer.* Open it and there are at most nine stories. What many papers report comes first, and the top three are told in a sentence each. Then it ends. You pick the topics, the times, whether there is an evening edition, and any site of your own.

The mail page says what each unread message is about and marks the ones that wait for an answer. Newsletters are only counted. It reads Apple Mail or Gmail, changes nothing there, and is off until you turn it on.

![The mail page: each unread mail in one line, two of them marked "To answer"](.github/pictures/mail.jpg)

### Claude Code and Codex

When an agent stops to ask, the question drops out of the notch. You see the whole command, the change, the plan or the choices, and answer there. Its own window keeps working too, and the first answer counts. The Agents tab lists every session on the Mac with what it is doing right now, the ones on a local model included.

| | |
|---|---|
| ![A question from Codex, open in the notch, with Deny and Allow](.github/pictures/question.jpg) | ![The Agents tab with three agents at work](.github/pictures/agents.jpg) |

### Your limits

Two rings in the notch show how much of the 5-hour and the weekly limit is used, one pair for Claude and one for Codex, with the time they reset. The notch tells you at 80 and at 95 percent, and again when you can go on.

### Dictation

Hold the right Option key and talk. The words show up under the camera while you speak and land wherever your cursor is. Press the key twice to keep your hands free, Escape to forget it. The recogniser is part of macOS 26 and later and runs on your Mac. It leaves out the "um"s and learns your names and terms.

Do you already use superwhisper, Wispr Flow, Spokenly, OpenWhispr or another app? Connect it in Settings, and the notch starts and shows that one instead. An OpenAI-compatible speech server of your own works as well.

![Dictating: the words appear under the camera](.github/pictures/dictation.jpg)

### Stay awake

For 15 minutes, for hours, until you say so, while a certain app is open, or for as long as your agents are working. The screen may sleep in the meantime, the lid may be closed, and it stops by itself when the battery gets low.

### And the rest

- A calendar with the whole week and a countdown to the next thing. Google accounts too.
- The brightness of your other monitor, over its cable (DDC/CI).
- Your Spotify playlists, without an account to connect.
- Window previews when you point at the Dock, and ⌥ Tab through all windows.
- It doesn't show up in your screenshots.
- Everything Boring Notch already does: music, a shelf for files with AirDrop, battery, volume and brightness, a mirror.

## Install it

1. [Download the disk image](https://github.com/AarnavBaddam/boring.notch/releases/latest/download/Boring-Notch-Display.dmg), open it and drag the app into Applications.
2. Open the app. macOS says it can't check it, because this build has no certificate from Apple. Click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You do this once.

If you would rather not, [build it yourself](#build-it): then your Mac doesn't ask.

The first start shows you around. What you don't turn on doesn't ask for anything:

| For | It needs |
|---|---|
| The brief | Nothing. The summaries need Apple Intelligence (macOS 26 or later), otherwise you get the headlines as they are. |
| Mail | Apple Mail with your permission, or Gmail with an OAuth client ID you register yourself |
| Claude Code, Codex | One hook in their settings. The app adds it when you press Connect and keeps a copy of the old file. Codex also asks you to trust it once, with `/hooks`. |
| Dictation | Microphone and Accessibility, macOS 26 or later |
| Calendar | Your calendars |
| The other monitor | A monitor that takes brightness commands over its cable |
| Dock previews, ⌥ Tab | Accessibility, and Screen Recording if you want pictures |
| Staying awake | Nothing, with the lid closed neither. Give the Mac some air then. |

## What leaves your Mac

There is no account, no tracking and no server behind this app.

- Headlines come straight from the publishers' own feeds. The list is in [NewsFeeds.swift](boringNotch/managers/Brief/NewsFeeds.swift).
- Summaries are written by Apple's model on your Mac. Mail is read there and sent nowhere.
- Speech stays on your Mac, unless you connect another app or your own server.
- For the limits, the notch asks the Claude Code and Codex programs on your Mac. It never sees your sign-ins.
- Google Calendar and Gmail are asked directly, if you connect them. Spotify's site gives the names and covers of your playlists, and lrclib.net the lyrics, if you want them.
- Once a day it asks GitHub whether there is a new version. It never installs one by itself.

## Build it

You need Xcode 26 or later.

```bash
git clone https://github.com/AarnavBaddam/boring.notch.git
cd boring.notch
Configuration/release/release.sh 3.0.0
```

The app and a disk image end up in `build`. With `--mine` as the last argument it is built for your own Mac only, and new builds keep the permissions you gave the last one.

For work on the code, open `boringNotch.xcodeproj` and press Run.

## Where it comes from

This is a fork of **[Boring Notch](https://github.com/TheBoredTeam/boring.notch)** by TheBoredTeam, who made the notch open, the music, the shelf and much of what is under them. If you like this one, [give them a star](https://github.com/TheBoredTeam/boring.notch) or [a coffee](https://www.ko-fi.com/alexander5015). Problems with this build belong [here](https://github.com/AarnavBaddam/boring.notch/issues), not there.

It keeps their licence, the [GPL-3.0](LICENSE). It also builds on [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter), which reads what is playing, and [NotchDrop](https://github.com/Lakr233/NotchDrop), where the shelf began. Icons by [@maxtron95](https://github.com/maxtron95). The full list is in [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).

Claude, Codex, Spotify, superwhisper, Wispr Flow and the others belong to their makers, who have nothing to do with this app. The news, mails and agents in the pictures are made up.
