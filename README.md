# ProteinTracker

A multiplatform SwiftUI app for iOS and macOS that tracks daily dietary protein against a customizable daily goal.

## Features
- **Daily Goal Burn-Down**: Tracks consumed, remaining, and surplus protein per calendar day with automatic midnight reset.
- **Date Navigation & Editing**: Step back through previous days to add, edit, or delete entries.
- **7-Day History Chart**: Displays a 7-day Swift Charts bar chart anchored to the selected day against your goal line.
- **iCloud Sync**: Syncs daily protein logs via SwiftData + CloudKit and your daily goal via `NSUbiquitousKeyValueStore`.
- **Optional Apple Health Sync**: Reads external `dietaryProtein` samples without double-counting and saves logged entries on iOS.
- **Optional Gemini Protein Estimation**: Estimates protein grams from a food description via Firebase AI Logic (`FirebaseAILogic` + `FirebaseAppCheck`).

## Setup

1. **Configure local Apple signing & iCloud identifiers**
   Copy the example `.xcconfig` template and fill in your Apple Developer Team ID, bundle identifier, and CloudKit container ID:
   ```sh
   cp Secrets.example.xcconfig Secrets.xcconfig
   ```
   Update the values inside `Secrets.xcconfig`:
   - `DEVELOPMENT_TEAM` — your Apple Developer Team ID
   - `PRODUCT_BUNDLE_IDENTIFIER` — your app bundle ID (tests append `Tests` and `UITests`)
   - `ICLOUD_CONTAINER_IDENTIFIER` — your iCloud container ID (e.g., `iCloud.com.yourname.ProteinTracker`)

2. **Configure Firebase (optional, for Gemini `Est.` estimation)**
   Copy the example plist into the app folder and replace the placeholders with values from your Firebase Console (`GoogleService-Info.plist`):
   ```sh
   cp GoogleService-Info.example.plist ProteinTracker/GoogleService-Info.plist
   ```
   If you skip this step, the project still compiles and launches normally; only the inline Gemini `Est.` feature will remain unconfigured.

3. **Open and build in Xcode**
   Open `ProteinTracker.xcodeproj` in Xcode, verify your signing team and iCloud/HealthKit capabilities under **Signing & Capabilities**, and run on iOS or macOS.

## License
MIT License — see [LICENSE](LICENSE).
