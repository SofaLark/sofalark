plugins { id("com.android.library") }

// Sound formats the phone has no decoder for (DTS, TrueHD, AC-3 and E-AC-3 on phones without them). The Java and JNI code is
// Media3's own FFmpeg extension, unchanged (Apache-2.0, release 1.6.1, LICENSE-media3). FFmpeg is built by build-ffmpeg.sh with
// these audio decoders only and without --enable-gpl: its LGPL-2.1 build. Without it the module still compiles; the player then
// only plays what the phone can.
android {
    namespace = "androidx.media3.decoder.ffmpeg"
    compileSdk = 36
    ndkVersion = "26.1.10909125"
    defaultConfig {
        minSdk = 26
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a"); if (file("src/main/jni/ffmpeg/android-libs/x86_64").exists()) abiFilters += "x86_64" }
        consumerProguardFiles("keep.pro")
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    if (file("src/main/jni/ffmpeg/android-libs").exists()) externalNativeBuild { cmake { path = file("src/main/jni/CMakeLists.txt"); version = "3.22.1" } }
}
dependencies {
    api("androidx.media3:media3-decoder:1.6.1")
    implementation("androidx.media3:media3-exoplayer:1.6.1")
    implementation("androidx.annotation:annotation:1.9.1")
    compileOnly("org.checkerframework:checker-qual:3.48.4")
}
