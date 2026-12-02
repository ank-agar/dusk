# Dusk

An f.lux alternative for macOS that warms your screen at night on a schedule you set to the minute. It lives in the menu bar.

![Dusk preferences window](docs/preferences.png)

I used f.lux for years. What bugged me was that it only asks for a wake time and then decides by itself when the warming starts and how fast it goes. I wanted to tell it "start getting yellow at 9, be fully orange by 11, stay that way until morning," and Dusk lets you write exactly that.

## What it does

- You build a schedule out of stops. Each stop says when to start fading, when to finish, and what color to end up at.
- A start time can be a clock time or tied to sunrise or sunset, with an offset like "an hour after sunset." Sun times come from your city and update every day.
- A change can be instant, take a few minutes, or stretch all the way to the next stop as a slow gradient.
- Any stop can also dim the screen.
- The menu has a slider for the current color. You can disable Dusk for an hour, until morning, or while a particular app is in front, which is useful for photo editing.
- Preview 24 Hours plays the whole day on your screen in about 12 seconds.
- Color temperatures are calibrated against f.lux, so 1,800K in Dusk looks like 1,800K in f.lux.

<img src="docs/menu.png" alt="Dusk menu bar header" width="320">

## Install

Dusk needs macOS 14 (Sonoma) or later and runs on both Apple silicon and Intel Macs.

1. Download `Dusk.zip` from the [latest release](https://github.com/ank-agar/dusk/releases/latest) and unzip it.
2. Move `Dusk.app` into your Applications folder.
3. Open it. The app isn't notarized by Apple, so macOS blocks the first launch. Go to System Settings > Privacy & Security, scroll down, and click Open Anyway. You can also run `xattr -dr com.apple.quarantine /Applications/Dusk.app` in Terminal.

There's no Dock icon. Click the sun or moon in the menu bar and choose Preferences to set up your schedule.

If f.lux is running, Dusk quits it on launch, since two apps writing the screen's color tables flicker against each other. You can turn that off in the gear menu.

## Setting up a schedule

A row in Preferences looks like this:

| Start fading at | Finish fading at | Fade to |
|---|---|---|
| 9:00 PM | 9:30 PM | 2,700K |

At 9:00 PM the screen starts shifting, and by 9:30 PM it's at 2,700K. It stays there until the next stop.

- Set both times the same to switch instantly.
- Set the finish time at or past the next stop and the fade runs slowly until that stop begins.
- Click the clock icon next to a start time to tie it to sunrise or sunset instead.
- The ⋯ button on a row has dimming and delete.
- Drag across the chart to see any time of day on your actual screen. Click a dot to select its stop.

Example setups:

- Warm only between 10 PM and 7 AM: a stop at 10 PM fading to 2,700K and a stop at 7 AM fading to Normal.
- A mild color in the evening and a much warmer one later: a stop at 8 PM fading to 3,400K, another at 11 PM fading to 1,800K, and a Normal stop in the morning.
- Something like f.lux: choose Presets > Follow the sun, then set your location with the button at the bottom of the window.

For the location, type a city or ZIP code and press Find. Dusk looks it up once with Apple's geocoder and computes sunrise and sunset on your Mac after that.

## Scripting

Dusk listens for distributed notifications, so a shell script or Hammerspoon can drive it:

```sh
bin/dusk-cli toggle      # pause or resume
bin/dusk-cli pause 60    # pause for 60 minutes
bin/dusk-cli resume
bin/dusk-cli preview24
bin/dusk-cli open        # open Preferences
```

From Hammerspoon:

```lua
hs.distributednotifications.post("io.github.ank-agar.dusk.command", "toggle")
```

## Building from source

You need the Xcode Command Line Tools (`xcode-select --install`). Full Xcode isn't required.

```sh
git clone https://github.com/ank-agar/dusk.git
cd dusk
./build.sh                  # builds a universal Dusk.app and installs it to ~/Applications
open ~/Applications/Dusk.app
```

`./build.sh --no-install` builds into `build/` and stops there. The schedule and sunrise math have tests:

```sh
swiftc Sources/ColorMath.swift Sources/Schedule.swift Sources/Sun.swift Tests/main.swift -o build/tests && build/tests
```

## How it works

Dusk writes each display's gamma table with `CGSetDisplayTransferByTable`, the same way f.lux does, scaling the red, green and blue curves to match a color temperature. macOS sometimes resets those tables, so Dusk re-applies them every two seconds and after sleep or a display change. Fades are interpolated in mireds (1,000,000 / K), which looks more even to the eye than stepping through Kelvin. Sunrise and sunset come from the NOAA sunrise equation.

If Dusk quits or crashes, macOS puts the normal colors back right away.

Settings are a JSON file at `~/Library/Application Support/Dusk/settings.json`. "Start Dusk at login" adds a LaunchAgent at `~/Library/LaunchAgents/io.github.ank-agar.dusk.plist`.

## Known limits

- Other apps that change gamma tables, such as f.lux, Iris or some BetterDisplay color features, will fight with Dusk. Run one at a time.
- Night Shift works through a different system and can stack on top of Dusk, so turn it off.
- Screenshots and screen recordings don't show the tint, because it's applied at the display.

## License

MIT. See [LICENSE](LICENSE).
