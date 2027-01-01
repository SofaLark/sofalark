# Sofalark for Vega OS

The app for Fire TVs that run Vega OS instead of Android. `src/core` is the engine (the same rules as in `android/core`), `src/ui` the screens, `src/platform` what the TV gives: player, remote, shop, storage. The `.web` files there are for looking at the app in a browser: `npm run preview`, then open `preview/out`.

`npm test`, `npm run types`; packaging needs Amazon's Vega SDK and happens in `.github/workflows/vega.yml`, started by changing the file `VEGA`. The build number goes up by itself; the version in `manifest.toml` and `package.json` has to be raised for every upload to Amazon after the first.

Not there yet: .m3u8 streams, choosing subtitles and sound, dual screen, locked groups, sharing a purchase made here.
