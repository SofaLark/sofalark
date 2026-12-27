# Sofalark for Android

- `core`: the engine in plain Kotlin (playlists, logins, guide, history, search, platforms, free titles). Same rules and test cases as `Core/` on iPhone.
- `app`: screens (Compose), player (Media3), casting (DLNA), Pro (Google Play). `BuildConfig.TRIAL` marks "Sofalark Test", which installs next to the real app and has a switch for Pro.
- `ffmpeg`: sound and picture decoders for what the phone can't do. `convert`: turns DTS and TrueHD into Dolby Digital for TVs. Both are LGPL builds; the licences page in the app promises the build files to anyone who asks.
- `test`: a made-up media service, a make-believe TV for the emulator, and the key of the test app. That key is public: never sign the real app with it.

Build: `ffmpeg/build-ffmpeg.sh <NDK>`, `ANDROID_NDK_HOME=<NDK> convert/build.sh`, `./gradlew :core:test :app:assembleTrial`. With `EMULATOR=1` for all three it also runs on an Intel emulator.

To do before Google Play: a private upload key in the repository's secrets, the product `pro`, privacy text for Android, subtitles while casting, sign-in for Pro across iPhone and Android.
