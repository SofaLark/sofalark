# Sound decoders (FFmpeg)

- Java + JNI: Media3 1.6.1's `decoder_ffmpeg` extension, unchanged (Apache-2.0, `LICENSE-media3`), without its video part.
- FFmpeg release 6.0, built by `build-ffmpeg.sh` with only the `dca`, `truehd`, `mlp`, `ac3` and `eac3` decoders and
  **without `--enable-gpl` or `--enable-nonfree`**: the LGPL-2.1 build. The script refuses anything else. The app's
  About page names it and says where the source is.
- Used only for a sound the phone can't decode itself.
