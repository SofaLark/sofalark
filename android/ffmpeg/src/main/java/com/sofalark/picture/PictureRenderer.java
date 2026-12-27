package com.sofalark.picture;

import android.os.Handler;
import android.view.Surface;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.decoder.CryptoConfig;
import androidx.media3.decoder.DecoderException;
import androidx.media3.decoder.VideoDecoderOutputBuffer;
import androidx.media3.decoder.ffmpeg.FfmpegLibrary;
import androidx.media3.exoplayer.RendererCapabilities;
import androidx.media3.exoplayer.video.DecoderVideoRenderer;
import androidx.media3.exoplayer.video.VideoRendererEventListener;

/** Shows films that the phone's own decoders can't: 10-bit colour on cheaper phones, MPEG-2, or when a chip gives up. */
@UnstableApi
public final class PictureRenderer extends DecoderVideoRenderer {
  @Nullable private PictureDecoder decoder;

  public PictureRenderer(long joining, @Nullable Handler handler, @Nullable VideoRendererEventListener listener) { super(joining, handler, listener, 50); }

  @Override public String getName() { return "PictureRenderer"; }
  @Override public @Capabilities int supportsFormat(Format f) {
    if (PictureDecoder.codec(f) == null || !FfmpegLibrary.isAvailable()) return RendererCapabilities.create(C.FORMAT_UNSUPPORTED_TYPE);
    if (f.cryptoType != C.CRYPTO_TYPE_NONE) return RendererCapabilities.create(C.FORMAT_UNSUPPORTED_DRM);
    // 4K is too much for most phones' processors: there the chip gets the first try even if it isn't sure of itself.
    int can = f.width > 2048 || f.height > 2048 ? C.FORMAT_EXCEEDS_CAPABILITIES : C.FORMAT_HANDLED;
    return RendererCapabilities.create(can, ADAPTIVE_NOT_SEAMLESS, TUNNELING_NOT_SUPPORTED);
  }
  @Override protected PictureDecoder createDecoder(Format f, @Nullable CryptoConfig c) throws DecoderException {
    // Every thread keeps a picture of its own: more than six would cost memory and gain nothing.
    return decoder = new PictureDecoder(f, Math.max(2, Math.min(6, Runtime.getRuntime().availableProcessors())));
  }
  @Override protected void renderOutputBufferToSurface(VideoDecoderOutputBuffer o, Surface s) throws DecoderException {
    if (decoder != null) decoder.show(o, s);
    o.release();
  }
  @Override protected void setDecoderOutputMode(int mode) {}
}
