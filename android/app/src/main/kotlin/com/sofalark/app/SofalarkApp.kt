package com.sofalark.app

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache

class SofalarkApp : Application(), ImageLoaderFactory {
    override fun onCreate() { super.onCreate(); it = this }
    /** Posters and channel logos: small in memory, kept on disk. */
    override fun newImageLoader() = ImageLoader.Builder(this)
        .memoryCache { MemoryCache.Builder(this).maxSizePercent(0.2).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("pictures")).maxSizeBytes(200L shl 20).build() }
        .respectCacheHeaders(false).allowRgb565(true).crossfade(true).build()
    companion object { lateinit var it: SofalarkApp; private set }
}
