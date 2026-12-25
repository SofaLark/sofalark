# Sofalark

A player for iPhone for channels and videos people already have: M3U playlists and services with a login.
It comes with no channels, no servers and no accounts. Free with one source; **Pro** is bought once.

- `Core/`: playlists, services, TV guide, history, search (Swift) and the `.mkv` repackaging (C). `swift test` runs anywhere.
- `App/`: the SwiftUI app. `project.yml` makes the Xcode project (`xcodegen generate`).
- Film sound in .mkv that Apple's player doesn't take (DTS and the core of DTS-HD, Opus, MP3, MP2, PCM) becomes Dolby Digital on the way: `dts.c`, `ac3enc.c`, `soundconv.c`. Written from the public standards ETSI TS 102 114 and ATSC A/52. `Tests/dts/run.sh` compares with FFmpeg. TrueHD isn't converted.
- `Tests/`, `UITests/`: tried in the iPhone simulator with made-up films. `Tests/mkv/run.sh` compares repackaged films picture by picture.
- `server/`: the optional sign-in (Cloudflare). See `server/README.md`.
- `brand/`: the logo, icon and head as drawings (SVG).
- The website is in its own repository, SofaLark/website.
- `STORE.md`: what goes into App Store Connect.
- Change the `MACTEST` file to try the app on a Mac, the `TESTFLIGHT` file to send a build.

The code here was written for Sofalark, except `Core/Sources/Opus` (libopus, BSD), `minimp3.h` (public domain) and the number tables in `dtstables.h` and `ac3tables.h` (MIT; the text is in the app under About > Licences). zlib and everything else come with iOS.
