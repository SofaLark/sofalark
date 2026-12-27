# Sofalark for Android

- `core`: the engine in plain Kotlin (playlists, logins, guide, history, search, platforms, free titles). Same rules and test cases as `Core/` on iPhone.
- `app`: screens (Compose), player (Media3), casting (DLNA), Pro (Google Play). `BuildConfig.TRIAL` marks "Sofalark Test", which installs next to the real app and has a switch for Pro.
- `ffmpeg`: sound and picture decoders for what the phone can't do. `convert`: turns DTS and TrueHD into Dolby Digital for TVs. Both are LGPL builds; the licences page in the app promises the build files to anyone who asks.
- `test`: a made-up media service, a make-believe TV for the emulator, and the key of the test app. That key is public: never sign the real app with it.

Build: `ffmpeg/build-ffmpeg.sh <NDK>`, `ANDROID_NDK_HOME=<NDK> convert/build.sh`, `./gradlew :core:test :app:assembleTrial`. With `EMULATOR=1` for all three it also runs on an Intel emulator.

To do before Google Play: a private upload key in the repository's secrets, the product `pro`, privacy text for Android, subtitles while casting, sign-in for Pro across iPhone and Android.

## Google Play
- Real app: change the file `PLAY` at the top of the repository (branch `android`). `.github/workflows/play.yml` builds and signs `Sofalark.aab`; it is under the run's Artifacts. GitHub runs it only while the repository is public. The key is `upload.p12`, locked with the secret `UPLOAD_PASSWORD`.
- `store/`: text (`listing.txt`), icon, banner, six phone pictures and how they were made. Channels, films and posters in them are invented and drawn for this.
- On 2026-12-27: package `com.sofalark.app`, 1.0.0 (973522) uploaded to internal testing. Reviewers sign in as review@sofalark.com with the secret `REVIEW_CODE`.
- Data safety: email address, user IDs, purchase history, device IDs; collected, not shared, optional. Not everything is encrypted in transit: many of the viewers' own services are plain http.
- Still to do: product `pro` (needs the payments profile, which shows the owner's address), checking Google purchases on the server so that they can be shared, 12 testers for 14 days in a closed test.
