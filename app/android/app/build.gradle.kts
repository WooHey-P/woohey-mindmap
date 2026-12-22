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
    namespace = "com.woohey.mindmap"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.woohey.mindmap"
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
        // 클라우드 로그인 콜백 스킴(서버 server/src/auth.ts targets와 같게)
        manifestPlaceholders["authScheme"] = "wooheymindmap"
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
        // 디버그 빌드는 따로 설치 — 배포 앱(같은 ID, 다른 서명)을 지우지 않고 나란히
        debug {
            applicationIdSuffix = ".dev"
            manifestPlaceholders["authScheme"] = "wooheymindmap-dev"
        }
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

// 알림(PUSH) 개발 빌드만: 레포 밖에서 복사한 google-services.json이 있을 때(gitignore). 없으면 기존 빌드 그대로
if (file("google-services.json").exists()) apply(plugin = "com.google.gms.google-services")
