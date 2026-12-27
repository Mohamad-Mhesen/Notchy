<img src="Resources/icon_1024.png" width="128" alt="Notchy icon">

# Notchy

A small macOS app that puts the MacBook notch to use. Hover over the notch to open it; move the mouse away and it closes.

![Demo: the notch opens on hover, a timer is started, the file shelf is shown, and the notch closes](docs/demo.gif)

[Sharper video (MP4)](docs/demo.mp4)

![Notchy open, showing the current song, sound output and timer](docs/expanded.png)

While music plays, the closed notch shows the artwork and an equalizer:

![Closed notch while music plays](docs/collapsed.png)

The file shelf:

![File shelf with four files](docs/shelf.png)

<sub>The demo and images are rendered from the app's own interface with demo data and a simulated cursor.</sub>

## Features

- **Music**: shows what is playing in YouTube / YouTube Music (Chrome, Brave, Edge, Safari), Apple Music and Spotify, with play/pause, previous and next.
- **Sound output**: shows the current output device, switches between devices, and controls volume and mute.
- **Timer**: click inside the ring to type a time (`25`, `1:30`, `1:00:00`). The last time used is saved.
- **File shelf**: drop files on the notch to keep a copy for 6 hours. Dragging a file out removes it from the shelf.
- **Battery** status.
- English, Arabic and Hebrew, following the system language.

## Requirements

- macOS 14 or later, on a MacBook with a notch
- Xcode, only to build from source

## Download

1. Download **Notchy.zip** from the [latest release](https://github.com/Mohamad-Mhesen/Notchy/releases/latest), unzip it and drag **Notchy** to Applications.
2. Open it. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

To start it at login, add Notchy in **System Settings > General > Login Items**.

## Install from source

```bash
git clone https://github.com/Mohamad-Mhesen/Notchy.git
cd Notchy
./install.sh
```

This builds the app, copies it to `/Applications`, and adds a LaunchAgent that starts it at login and restarts it if it crashes. Run it again after changing the code to update the installed app.

To build without installing, run `./build.sh`; the app is written to `build/Notchy.app`.

## Permissions

- macOS asks to allow Notchy to control your browser or music app the first time it is needed.
- For YouTube, enable **Allow JavaScript from Apple Events** in the browser (Chrome: View > Developer; Safari: Settings > Developer).

## Quit and uninstall

Right-click the open notch and choose Quit. If you used `install.sh`, it starts again at the next login.

If you downloaded the app, quit it and move it to the Trash. If you used `install.sh`, remove it completely with:

```bash
launchctl bootout gui/$(id -u)/com.local.notchy
rm ~/Library/LaunchAgents/com.local.notchy.plist
rm -rf /Applications/Notchy.app ~/Library/Application\ Support/Notchy
```
