# Sound and picture decoders (FFmpeg)

- Java + JNI: Media3 1.6.1's `decoder_ffmpeg` extension, unchanged (Apache-2.0, `LICENSE-media3`), without its video part.
- FFmpeg release 6.0, built by `build-ffmpeg.sh` with only the `dca`, `truehd`, `mlp`, `ac3` and `eac3` sound decoders,
  the `hevc`, `h264`, `mpeg2video` and `mpeg4` picture decoders, and
  **without `--enable-gpl` or `--enable-nonfree`**: the LGPL-2.1 build. The script refuses anything else. The app's
  About page names it and says where the source is.
- Used only for what the phone can't decode itself, or when its own decoder gives up.
- Pictures: `com.sofalark.picture` and `picture_jni.cc` are our own. FFmpeg decodes on the processor, 10-bit colour is brought to 8 bits, and the picture goes
  on the player's surface. Made because phones like the Galaxy A16 have no decoder for 10-bit HEVC, neither in the chip nor in Android. HDR keeps its colour
  marking but loses two bits. 4K is likely too much for a cheap phone. Dolby Vision profile 5 stays out: its colours would be wrong.
- HEVC, H.264, DTS and the Dolby formats are patented in some countries. The FFmpeg licence doesn't cover that; nothing has been licensed (owner's decision, as on iPhone).
