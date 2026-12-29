# Unreads

Minimal GitHub notifications in the macOS menu bar. See what's unread, open it, or mark it read. Native, tiny, and quiet when there's nothing new.

A standalone version of the notifications menu in [Raycast's GitHub extension](https://www.raycast.com/raycast/github). No Raycast needed.

## Install

```
brew install --cask probablyian/unreads/unreads
gh auth login
```

Skip `gh auth login` if `gh auth status` already shows your account. Needs an Apple silicon Mac with macOS 13 or later.

If macOS blocks the first launch, the build isn't notarized. Go to System Settings > Privacy & Security and choose **Open Anyway**.

Open Unreads from Applications. To start it automatically, turn on **Options > Launch at Login** in its menu. The menu bar icon only shows when you have unread notifications. If you don't see it, open Unreads again.

`brew upgrade` picks up new versions.

### Build from source

Needs Xcode (26 or later for the light and dark app icons) and the [GitHub CLI](https://cli.github.com).

```
./build.sh --install   # build, copy to Applications and launch
./build.sh --dmg       # build build/Unreads.dmg instead
```

## Use

- Click a notification to open it and mark it read
- Hold Option and click to mark it read without opening it
- **Mark All as Read** leaves anything that arrived since the last check unread
- Turn off **Options > Hide When Empty** to keep the icon in the menu bar all the time

Unreads checks GitHub about once a minute and when you open the menu. It pauses while the screen is asleep.

## Troubleshooting

| Problem | Fix |
|---|---|
| No menu bar icon | Nothing is unread. Open Unreads again to show the menu |
| "Not signed in" or "GitHub rejected the token" | Run `gh auth login`, then choose Refresh |
| "No access" | Run `gh auth refresh -s notifications`, then quit and reopen Unreads |
| Build errors that mention `.Trash` | The terminal is still in a deleted folder. `cd` into the current one |
| Old app icon still showing | Run `killall Finder` |

`./footprint.sh` samples the running app's memory, CPU and wakeups.

## Uninstall

Turn off **Options > Launch at Login**, then run `brew uninstall --zap --cask unreads`. If you built it from source, quit it and delete it from Applications.

## Release a new version

Change the number in `VERSION` and push to `main`. The **Release** workflow tests and builds the app, publishes the `.dmg`, and updates the cask.

To sign and notarize releases, add these repository secrets: `CERT_P12` (a Developer ID Application certificate, base64-encoded), `CERT_PASSWORD`, `SIGN_ID`, `APPLE_ID`, `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD`.

## Privacy

Unreads gets your token from the GitHub CLI when it starts, keeps it in memory and never saves it. It only sends it to api.github.com.

## License

[MIT](LICENSE). The notification rules and most menu icons come from [Raycast's GitHub extension](https://github.com/raycast/extensions/tree/main/extensions/github) (MIT, see `LICENSE-raycast-extensions`). The inbox icon is from GitHub's [Octicons](https://github.com/primer/octicons) (MIT, see `LICENSE-octicons`), with an unread dot added.

Unofficial, and not affiliated with GitHub or Raycast.
