plugins { id("com.android.application"); kotlin("android"); kotlin("plugin.compose") }

android {
    namespace = "com.sofalark.app"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.sofalark.app"
        minSdk = 26
        targetSdk = 36
        versionCode = System.getenv("VERSION_CODE")?.toInt() ?: 1
        versionName = "1.0.0"
        // The sign-in server (repository: server/). Tests use one on this computer.
        buildConfigField("String", "SIGN_IN", "\"${System.getenv("SIGN_IN") ?: "https://sofalark-accounts.owenhouligan.workers.dev"}\"")
        buildConfigField("String", "PEOPLE", "\"${System.getenv("PEOPLE_AT") ?: "https://sofalark.com/people/"}\"")
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a"); if (System.getenv("EMULATOR") == "1") abiFilters += "x86_64" }
    }
    signingConfigs {
        // The real app's key is only in the repository's secrets, never in here.
        System.getenv("UPLOAD_KEYSTORE")?.takeIf { it.isNotEmpty() }?.let { f ->
            create("upload") { storeFile = file(f); storePassword = System.getenv("UPLOAD_PASSWORD"); keyAlias = System.getenv("UPLOAD_ALIAS"); keyPassword = System.getenv("UPLOAD_PASSWORD") }
        }
        // For the app called "Sofalark Test" and nothing else: anybody may know this key.
        create("trial") { storeFile = file("../test/trial.keystore"); storePassword = "sofalark-test"; keyAlias = "trial"; keyPassword = "sofalark-test" }
    }
    buildTypes {
        release {
            isMinifyEnabled = true; isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard.pro")
            signingConfig = signingConfigs.findByName("upload")
            buildConfigField("boolean", "TRIAL", "false")
        }
        // Installs next to the real app, for trying things out before they go to Google Play.
        create("trial") {
            initWith(getByName("release"))
            applicationIdSuffix = ".test"; versionNameSuffix = "-test"
            signingConfig = signingConfigs.getByName("trial")
            buildConfigField("boolean", "TRIAL", "true")
            matchingFallbacks += "release"
        }
        // The same app for Amazon's Appstore, for Fire TV: with Amazon's shop instead of Google's, and at home on a TV.
        create("amazon") { initWith(getByName("release")); matchingFallbacks += "release" }
        debug { applicationIdSuffix = ".test"; buildConfigField("boolean", "TRIAL", "true") }
    }
    // Google's shop is in every app but Amazon's (src/amazon).
    for (t in listOf("release", "trial", "debug")) sourceSets.getByName(t).java.srcDir("src/play/kotlin")
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    packaging { resources.excludes += listOf("META-INF/*.version", "META-INF/{AL2.0,LGPL2.1}", "DebugProbesKt.bin", "kotlin-tooling-metadata.json") }
    lint { checkReleaseBuilds = false }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    implementation(project(":core"))
    implementation(project(":ffmpeg"))
    implementation(platform("androidx.compose:compose-bom:2025.09.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.media3:media3-exoplayer:1.6.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.6.1")
    implementation("androidx.media3:media3-exoplayer-dash:1.6.1")
    implementation("androidx.media3:media3-ui:1.6.1")
    implementation("androidx.media3:media3-session:1.6.1")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("org.nanohttpd:nanohttpd:2.3.1")
    for (t in listOf("release", "trial", "debug")) add("${t}Implementation", "com.android.billingclient:billing:8.0.0")
    add("amazonImplementation", "com.amazon.device:amazon-appstore-sdk:3.0.9")
}
