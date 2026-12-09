import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing lives outside the repo: key.properties (storeFile, keyAlias) at
// WOOHEY_MINDMAP_KEY_PROPERTIES or ~/.config/woohey-mindmap/key.properties, and the password in
// WOOHEY_MINDMAP_KEY_PASSWORD (tool/build_release.sh reads it from the macOS Keychain).
// Without key.properties, release builds fall back to the debug key so anyone can build from source.
val keyProps = Properties().apply {
    val path = System.getenv("WOOHEY_MINDMAP_KEY_PROPERTIES")
        ?: "${System.getProperty("user.home")}/.config/woohey-mindmap/key.properties"
    val f = file(path)
    if (f.isFile) f.inputStream().use { load(it) }
}

android {
    namespace = "dev.woohey.woohey_mindmap"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.woohey.woohey_mindmap"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        val password = System.getenv("WOOHEY_MINDMAP_KEY_PASSWORD")
        // Both are needed; otherwise debug signing (tool/build_release.sh checks the APK certificate).
        if (!keyProps.isEmpty && password != null) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                keyAlias = keyProps.getProperty("keyAlias")
                storePassword = password
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
