# Scripture Reader for iOS

A native SwiftUI client that has the same interface as the web reader. It uses the same Node server (`server.js`) for Bible text, search, cross-references, word details, interlinear and Session Notes.

## Build

```sh
cd ios
xcodegen generate          # creates ScriptureReader.xcodeproj from project.yml
open ScriptureReader.xcodeproj
```

You need iOS 18 or later. Start the server with `node server.js` (and `SESSION_NOTES_KEY` for notes). The default server is `http://127.0.0.1:3000`, which the Simulator can reach. On a device, set **Settings → Server** to the server's LAN or HTTPS address.

Run the tests with `xcodebuild test -scheme ScriptureReader -destination 'platform=iOS Simulator,name=iPhone 17 Pro'` (if Xcode picks the Mac, pass the simulator's `id=` from `xcrun simctl list devices`). `ReferenceParserTests` reads the repo's `reference-cases.json`, the same cases `npm test` checks against `app.js`, so a parsing change has to pass on both. To also run the annotation sync tests against a server, start `node server.js` with `SESSION_NOTES_KEY` and a scratch `SESSION_NOTES_DB_PATH`, and pass `TEST_RUNNER_ANNOTATIONS_SERVER=http://127.0.0.1:3000 TEST_RUNNER_ANNOTATIONS_KEY=<key>` to `xcodebuild test`.

## Mapping to the web app

| Web | iOS |
| --- | --- |
| `app.js` parsing, lookup, search, cross-refs, occurrences | `ReferenceParser.swift`, `ReaderModel.swift` |
| Passages, verse rows, original lines, interlinear, cross-ref panel | `PassageViews.swift` |
| Word details / Occurrences dialogs | `WordViews.swift` |
| History and Settings dialogs | `HistorySettingsViews.swift` |
| Passage picker (book/chapter/verse grids) | `PassagePicker.swift` |
| `session-notes.js` | `NotesModel.swift`, `NotesViews.swift` |
| `annotations.js` (highlights, bookmarks, verse notes and their sync) | `AnnotationsModel.swift`, `AnnotationViews.swift` |
| localStorage preferences | `Preferences.swift` (UserDefaults) |
| IndexedDB history and passage cache | `HistoryStore.swift` (Application Support JSON) |

Differences forced by the platform:
- The web picker's radial chapter and verse wheels are replaced by grids. Press and drag across the grids to pick ranges. **Multi** stands in for Shift-click.
- Session Notes open as a sheet on iPhone. On iPad they open as a resizable side pane.
- The notes access key is stored in the Keychain.
- The verse menu opens from the ☆ under each verse number as a sheet. Marks are kept in Application Support and sync through `/api/session-notes/annotations` once the Session Notes key is entered.

Testing launch arguments: `-lookup "John 3:16"`, `-search "light shines"`, `-viewMode en|orig|int`.

## Installing without Developer Mode (TestFlight)

Requires a paid Apple Developer Program membership.

1. Set `DEVELOPMENT_TEAM` in `project.yml` to your paid team ID and run `xcodegen generate`.
2. Create the app in App Store Connect with the bundle ID `org.scripturereader.app`.
3. Raise `CURRENT_PROJECT_VERSION` in `project.yml` for each upload.
4. In Xcode choose **Any iOS Device (arm64)**, then **Product → Archive → Distribute App → TestFlight & App Store**.
5. Add yourself as an internal tester in TestFlight and install it from the TestFlight app.

The app icon is `ScriptureReader/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png`; replace it with any 1024×1024 PNG without transparency.
`ITSAppUsesNonExemptEncryption` is set to NO because the app uses only Apple's built-in HTTPS.
