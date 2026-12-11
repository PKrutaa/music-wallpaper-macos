# Coverlock · Music Wallpaper for macOS

Press **Control + Command + Q** to lock your Mac with the current album cover on screen. Apple Music animated artwork and supported Spotify Canvas loops can fill the display. For static artwork, Coverlock places the cover above the player against a blurred background. macOS handles the login screen, password field, and Touch ID.

The **compact player** shows the track title with the artist and album beneath it. You can play, pause, skip tracks, or drag the scrubber to seek. The timeline and playback buttons fade with the login controls. The title, artist, and album stay visible. Turn on **Show lyrics** to see the cover and playback controls on the left and time-synced lyrics on the right. Click a line to jump to that point in the song. Each display gets its own layout.

## Requirements

- A Mac running **macOS 26 or later** and developer tools that include the **macOS 26 SDK or later**. Coverlock uses SwiftUI, AppKit, and AVFoundation.
- The **Music** or **Spotify** desktop app. Both apps support cover art, play/pause, previous/next, seeking, and synced lyrics when available. Spotify uses a track’s Canvas when the configured sources have it, and otherwise shows its static album cover. Music also supports animated artwork, favorites, and AirPlay output selection. Catalog artwork and lyrics require an internet connection and depend on availability for each track.

Coverlock was tested on an Apple silicon Mac running macOS 27.0.1 with Swift 6.3.2, SDK 26.5, a built-in Retina display, and an LG ultrawide monitor. The lock screen integration uses private macOS interfaces and may need updates after a macOS upgrade.

## Install from source

1. If you need Apple’s command line tools, run `xcode-select --install`. Check the installed SDK version with `xcrun --sdk macosx --show-sdk-version`.
2. Clone the repository and run the installer.

   ```sh
   git clone https://github.com/PKrutaa/music-wallpaper-macos.git
   cd music-wallpaper-macos
   ./install.sh
   ```

   The installer builds the app, copies it to `/Applications/Coverlock.app`, registers the **AlbumSaver** extension, and launches Coverlock. Look for the ♪ icon in the menu bar. The installer replaces any existing copy at that path.

3. Open **System Settings → Wallpaper → Screen Saver**, choose **Custom**, and select **Coverlock Album** or **AlbumSaver**. If your displays or Spaces have separate settings, select the screen saver for each one you want to use. Keep your desktop wallpaper selected separately. The names of these settings vary by macOS version. [Apple’s screen saver guide](https://support.apple.com/en-us/guide/mac-help/mchl4b68853d/mac)
4. Play a track in Music or Spotify. When macOS prompts you, allow Coverlock to control the player. You can review this permission in **System Settings → Privacy & Security → Automation**.
5. In the ♪ menu, enable **Show on lock screen** and select **Background → Album art overlay**. Press **Control + Command + Q** to try it. Enable **Open at login** if you want Coverlock to start when you sign in.

## Menu options

| Menu item | What it does |
| --- | --- |
| **Show lyrics** | Switches between the compact player and synced lyrics. Coverlock starts looking up lyrics when you enable this option. |
| **Background → Keep my wallpaper** | Uses the standard macOS lock shortcut and keeps Coverlock’s playback controls available. To change the screen saver used when your Mac is idle, select another one in System Settings. |
| **Preview for 10 seconds** | Shows the current track and controls on your desktop so you can check the layout. |
| **Start screen saver** | Starts the screen saver selected in System Settings. |
| **Show on lock screen** | Shows or hides Coverlock’s playback controls while your Mac is locked. |

## Spotify Canvas

Coverlock matches the playing track by its Spotify ID, including when you skip between songs on the same album. It reads a pinned public index once and matches tracks locally. The index has 121 entries with Spotify-hosted MP4 URLs. Coverage is limited, and individual videos may become unavailable. With Reduce Motion enabled, Coverlock uses the static cover. [Public Canvas index](https://github.com/kywagaha/spotify-canvases/blob/0ffb36dadc713beeccb228cafdd2dd1232fa6493/canvases.json)

If you already operate a trusted local metadata service, you can configure its lookup URL once. For example, for a service listening on port 8888, run the following and relaunch Coverlock.

```sh
defaults write com.krabduke.coverlock spotifyCanvasResolver -string 'http://127.0.0.1:8888/api/canvas'
```

Coverlock appends the 22-character track ID and reads a JSON object with a `canvas_url` field. A missing entry or unavailable service falls back to the public index. The service must listen on a loopback address. Metadata requests disable cookies and saved credentials, reject redirects, and limit response size. Coverlock does not bundle a resolver or request a Spotify session cookie. Coverlock accepts HTTPS MP4 URLs on `canvaz.scdn.co`. Remove the setting with `defaults delete com.krabduke.coverlock spotifyCanvasResolver`.

## Troubleshooting

- **The preview works, but the lock screen shows a different image.** Coverlock draws the preview itself. The lock screen background comes from the selected screen saver extension. Check the selection for the affected display, then lock your Mac again with a track playing.
- **The screen saver is missing from System Settings.** Open Coverlock from Applications, run the following commands, and reopen System Settings. The second command should list the registered extension. Select it as your screen saver.

  ```sh
  pluginkit -a /Applications/Coverlock.app/Contents/PlugIns/AlbumSaver.appex
  pluginkit -m -i com.krabduke.coverlock.AlbumSaver
  ```

- **Lyrics appear, but the artwork is missing.** Lyrics and artwork come from separate sources. For tracks in Music, Coverlock checks for local artwork, then looks up the matching album edition in Apple’s catalog. A soft background appears while the cover loads.
- **The menu doesn’t show the current track.** When both players are open, start playback in the app you want to control. Make sure it has a track loaded. Check that Coverlock has Automation permission for that player.

## Privacy and data

Coverlock reads track metadata and sends playback commands using Apple Events. Artwork searches send the track title and artist to Apple. When lyrics are enabled, Coverlock sends the title, artist, album, and track duration to LRCLIB. Spotify supplies its own cover image URL. Canvas lookup fetches the same index from GitHub for all listeners. A configured local resolver receives the Spotify track ID. The video streams from Spotify’s CDN. [Apple’s catalog search API](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/) · [LRCLIB](https://lrclib.net)

Coverlock streams the current Canvas through AVFoundation. Changing or stopping the track releases its player item. The app keeps no video archive. macOS manages transient playback buffers. Coverlock stores the current static cover and playback state in `~/Library/Application Support/Coverlock/NativeArt/`. The sandboxed AlbumSaver extension reads that directory and uses the network to stream animated artwork. The media controls accept clicks while your Mac is locked. Password entry stays in the native macOS login field.

## Development

```sh
./build.sh
codesign --verify --deep --strict build/Coverlock.app
```

The build produces a locally signed app and screen saver extension in `build/Coverlock.app`. The Swift package has no external dependencies. Use `./build.sh` to build both components. Running `swift build` alone builds the main executable.

| Path | Purpose |
| --- | --- |
| `Sources/Coverlock/` | Menu bar app, player integrations, controls, lyrics, and display coordination. |
| `AlbumSaver/` | Renders the cover, blurred background, and animated artwork in the screen saver. |
| `Sources/Coverlock/CompactLayout.swift` | Shares layout calculations between the player and screen saver to reserve space for the cover. |

## Uninstall

Choose another screen saver in System Settings, turn off **Open at login**, select **Quit Coverlock** from the ♪ menu, and move Coverlock from Applications to the Trash. To remove the stored artwork as well, delete `~/Library/Application Support/Coverlock/`.

## Credits and license

This project is based on **Coverlock v0.2.1** by **krabduke** and includes the original commit history and MIT license. The lock screen windows use the technique documented by SkyLightWindow. [Original Coverlock project](https://github.com/krabduke/coverlock/tree/dd112c8b965c35a4d599f095b223b1d13ab52da0) · [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) · [MIT license](LICENSE)
