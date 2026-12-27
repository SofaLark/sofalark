package com.sofalark.picture;

import android.view.Surface;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.decoder.DecoderException;
import androidx.media3.decoder.DecoderInputBuffer;
import androidx.media3.decoder.SimpleDecoder;
import androidx.media3.decoder.VideoDecoderOutputBuffer;
import androidx.media3.decoder.ffmpeg.FfmpegLibrary;
import java.nio.ByteBuffer;

/** Decodes pictures with FFmpeg, on the phone's processor. */
@UnstableApi
final class PictureDecoder extends SimpleDecoder<DecoderInputBuffer, VideoDecoderOutputBuffer, DecoderException> {
  private final long[] out = new long[4];
  /** Guarded by this: a picture can come back after the decoder is gone. */
  private long context;
  private int bad;

  /** The FFmpeg name of the decoder for this format, or null. */
  @Nullable static String codec(Format f) {
    if (f.sampleMimeType == null) return null;
    switch (f.sampleMimeType) {
      case MimeTypes.VIDEO_H265: return "hevc";
      case MimeTypes.VIDEO_H264: return "h264";
      case MimeTypes.VIDEO_MPEG2: return "mpeg2video";
      case MimeTypes.VIDEO_MP4V: return "mpeg4";
      // Most Dolby Vision films hold a normal HEVC picture. Profile 5 doesn't: its colours would be wrong.
      case MimeTypes.VIDEO_DOLBY_VISION: return f.codecs != null && (f.codecs.startsWith("dvhe.0") || f.codecs.startsWith("dvh1.0")) && f.codecs.charAt(6) != '5' ? "hevc" : null;
      default: return null;
    }
  }

  PictureDecoder(Format f, int threads) throws DecoderException {
    super(new DecoderInputBuffer[8], new VideoDecoderOutputBuffer[6]);
    int n = 0;
    for (byte[] b : f.initializationData) n += b.length;
    byte[] extra = n == 0 ? null : new byte[n];
    n = 0;
    for (byte[] b : f.initializationData) { System.arraycopy(b, 0, extra, n, b.length); n += b.length; }
    context = open(codec(f), extra, threads);
    if (context == 0) throw new DecoderException("no decoder");
    setInitialInputBufferSize(f.maxInputSize != Format.NO_VALUE ? f.maxInputSize : 1 << 20);
  }

  @Override public String getName() { return "ffmpeg-picture-" + FfmpegLibrary.getVersion(); }
  @Override protected DecoderInputBuffer createInputBuffer() { return new DecoderInputBuffer(DecoderInputBuffer.BUFFER_REPLACEMENT_MODE_DIRECT); }
  @Override protected VideoDecoderOutputBuffer createOutputBuffer() { return new VideoDecoderOutputBuffer(this::releaseOutputBuffer); }
  @Override protected DecoderException createUnexpectedDecodeException(Throwable e) { return new DecoderException("unexpected", e); }

  @Override @Nullable protected DecoderException decode(DecoderInputBuffer in, VideoDecoderOutputBuffer o, boolean reset) {
    if (reset) { flush(context); bad = 0; }
    ByteBuffer d = in.data;
    int r = d == null ? 0 : decode(context, d, d.limit(), in.timeUs, false, out);
    // One broken picture is no reason to stop a film.
    if (r < 0 && ++bad > 100) return new DecoderException("too many broken pictures");
    if (r != 1) { o.shouldBeSkipped = true; return null; }
    bad = 0;
    o.init(out[3], C.VIDEO_OUTPUT_MODE_SURFACE_YUV, null);
    o.initForPrivateFrame((int) out[1], (int) out[2]);
    o.decoderPrivate = (int) out[0];
    o.format = in.format;
    o.shouldBeSkipped = !isAtLeastOutputStartTimeUs(out[3]);
    return null;
  }

  @Override protected void releaseOutputBuffer(VideoDecoderOutputBuffer o) {
    synchronized (this) { if (o.decoderPrivate != 0 && context != 0) drop(context, o.decoderPrivate); }
    o.decoderPrivate = 0;
    super.releaseOutputBuffer(o);
  }

  void show(VideoDecoderOutputBuffer o, Surface s) throws DecoderException {
    synchronized (this) { if (context == 0 || !s.isValid()) return; show(context, o.decoderPrivate, s); } // a surface that is going away is no fault of the film
  }

  @Override public void release() {
    super.release(); // the decoding thread has ended after this
    synchronized (this) { if (context != 0) close(context); context = 0; }
  }

  private static native long open(String codec, @Nullable byte[] extra, int threads);
  private static native int decode(long context, ByteBuffer data, int size, long time, boolean skip, long[] out);
  private static native void flush(long context);
  private static native void drop(long context, int id);
  private static native boolean show(long context, int id, Surface surface);
  private static native void close(long context);
}
