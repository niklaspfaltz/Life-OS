# STANDARD — iOS app

iPhone app (iPad runs it too), widget extension and the two Swift packages.
Requirements: macOS with Xcode 16 or later (iOS 18 SDK), an Apple Developer
account for iCloud, HealthKit, Sign in with Apple and App Groups, and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

## 1. Configure

```sh
cd ios
cp Config/Local.xcconfig.example Config/Local.xcconfig   # git-ignored
```

In `Config/Local.xcconfig` set:

| Setting | Meaning |
|---|---|
| `DEVELOPMENT_TEAM` | Your team ID (Xcode → Settings → Accounts) |
| `STANDARD_BUNDLE_PREFIX` | A reverse-DNS prefix you own, e.g. `com.yourname` |
| `STANDARD_GOOGLE_CLIENT_ID`, `STANDARD_MICROSOFT_CLIENT_ID` | Optional. OAuth client IDs (iOS / public client, no secret) for “Sign in with Google” and Outlook.com / Microsoft 365 mail. Google: an iOS OAuth client with the Gmail scope. Microsoft: an app registration with the mobile redirect `msauth.<bundle id>://auth` and the `IMAP.AccessAsUser.All` permission. Empty = that sign-in is hidden (Gmail still works with an app password) |
| `STANDARD_BACKEND_URL` | Optional. The STANDARD backend for Claude features. xcconfig treats `//` as a comment, so write `https:/$()/standard.example.com`. Empty = the app asks for a server address before Claude features; everything else works. CI's sideload build takes it from the repository variable `STANDARD_BACKEND_URL` |

Everything else follows the prefix:

| Derived | Value |
|---|---|
| App bundle ID | `<prefix>.standard` |
| Widget extension | `<prefix>.standard.widgets` |
| App Group | `group.<prefix>.standard` |
| iCloud container | `iCloud.<prefix>.standard` |

## 2. Generate and build

```sh
brew install xcodegen
xcodegen generate
open STANDARD.xcodeproj
```

Choose the **STANDARD** scheme and a device or simulator. With automatic
signing Xcode registers the bundle IDs, the App Group and the iCloud
container. If it does not, create them in the developer portal and enable for
the app ID: App Groups, iCloud (CloudKit), HealthKit, Sign in with Apple,
Push Notifications (CloudKit sync and Claude requests use silent pushes) and
App Attest. The widget extension needs only the App Group. Debug builds use
Apple's App Attest development environment, Release builds production; a
server with `APP_ATTEST` on accepts development builds only with
`APP_ATTEST_ALLOW_DEVELOPMENT=1` (see `backend/README.md`).

The project file is generated: change `project.yml`, not the `.xcodeproj`.

## 2a. Install without a Mac (Sideloadly)

CI builds an unsigned iPhone app on every push (`STANDARD-ipa` artifact of the
*CI* workflow run, kept 30 days). Sideloadly signs it with your Apple ID:

1. GitHub → *Actions* → the latest green *CI* run → *Artifacts* →
   `STANDARD-ipa`. Unzip it to get `STANDARD-unsigned.ipa`.
2. Connect the iPhone (iOS 18 or later) by cable, open Sideloadly, choose the
   `.ipa`, enter your Apple ID, *Start*.
3. iPhone: Settings → General → VPN & Device Management → trust your Apple ID.
   On iOS 16 and later also turn on Settings → Privacy & Security →
   Developer Mode (the iPhone restarts).

With a free Apple ID the app runs for 7 days and must then be installed again
(your data stays). That signature does not include the iCloud, App Group,
push, Sign in with Apple or App Attest capabilities, so in this build:
data stays on the iPhone (no iCloud sync), widgets cannot read the app's data,
and changes Claude asks for are applied when STANDARD next opens (no push).
Claude works with your own server (for example on Vercel, see
`backend/README.md`): Settings → Account → Server, then *Set up this server*;
it signs in with an account key, so no Apple sign-in is needed.
Planner, tasks, journal, habits, focus, goals, collector, knowledge, insights,
your own modules, Apple Calendar, Reminders and notifications work. The `.ipa`
carries the HealthKit entitlement in an ad-hoc signature so that Sideloadly
signs it in; Health on iPad needs iPadOS 17 or later.

## 3. Things to know

* **iCloud sync** needs an iCloud account on the device. Without one, or with
  Settings → iCloud sync off, data stays on the device (`StorageMode.local`). Turning
  sync on or off takes effect after a restart. Before the first App Store
  release, deploy the CloudKit schema to production in the CloudKit console.
* **App icon**: `App/Resources/Assets.xcassets/AppIcon.appiconset` has no
  image yet; add a 1024×1024 icon before distributing.
* **Claude**: run the backend (`backend/README.md`) and enter its address in
  Settings → Account → Server (it replaces the address built in via
  `StandardBackendURL`). The app offers what the server supports: setting up
  a personal server and signing in with its account key, Sign in with Apple
  (needs `APPLE_BUNDLE_ID` on the backend and an App Store or TestFlight
  build), and in debug builds "Developer sign-in" against a backend started
  with `DEV_AUTH=1`.
* **Widgets** read a snapshot the app writes after each change. Buttons in
  widgets apply their change in the app the next time it becomes active
  (focus start/stop applies at once).

## 4. Layout

```
project.yml            XcodeGen spec (targets, Info.plist keys, entitlements)
Config/                Base.xcconfig, Local.xcconfig.example
App/Sources            Entry point (AppLaunch composes AppModel), notification delegate
App/Intents            Siri / Shortcuts actions
App/Resources          Asset catalog, PrivacyInfo.xcprivacy
UITests                Simulator smoke test (launch argument --uitesting: in-memory data)
Tests                  Unit tests that need SwiftData (store migration, custom modules)
Shared/Intents         Widget and Live Activity intents (app + extension)
Widgets/Sources        Widgets, focus Live Activity, timeline provider
Packages/StandardCore  Domain logic, Linux-testable
Packages/StandardKit   Design, Shared, Data, Integrations, Features
```

## 5. Checks without a Mac

`../scripts/test-core.sh` runs the StandardCore tests and
`../scripts/check-ios.sh` type-checks the non-UI StandardKit code and
syntax-checks every Swift file, both in Docker (`swift:latest`). The CI
workflow (`.github/workflows/ci.yml`) also builds the app unsigned on macOS and
runs the UI smoke test in the Simulator (screenshots as a build artifact).
