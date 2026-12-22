# Sofalark

A player for iPhone for channels and videos people already have: M3U playlists and services with a login (Xtream Codes compatible).
It comes with no channels, no servers and no accounts. Free with one source; **Pro** is bought once.

- `Core/`: playlists, services, TV guide, history, search (Swift) and the `.mkv` repackaging (C). `swift test` runs anywhere.
- `App/`: the SwiftUI app. `project.yml` makes the Xcode project (`xcodegen generate`).
- `Tests/`, `UITests/`: tried in the iPhone simulator with made-up films. `Tests/mkv/run.sh` compares repackaged films picture by picture.
- `brand/`: the logo, icon and head as drawings (SVG).
- `site/`: the web page Apple asks for (privacy, support). Fill in the parts in [SQUARE BRACKETS].
- `STORE.md`: what goes into App Store Connect.
- Change the `MACTEST` file to try the app on a Mac, the `TESTFLIGHT` file to send a build.

All code here was written for Sofalark. No third-party libraries: zlib and everything else come with iOS.
