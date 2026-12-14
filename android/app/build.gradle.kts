import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val releaseStoreFile = keystoreProperties.getProperty("storeFile")?.trim()
val releaseStorePassword = keystoreProperties.getProperty("storePassword")
val releaseKeyAlias = keystoreProperties.getProperty("keyAlias")?.trim()
val releaseKeyPassword = keystoreProperties.getProperty("keyPassword")
val hasReleaseKeystore =
    !releaseStoreFile.isNullOrBlank() &&
        !releaseStorePassword.isNullOrBlank() &&
        !releaseKeyAlias.isNullOrBlank() &&
        !releaseKeyPassword.isNullOrBlank()

android {
    namespace = "io.github.paoloojs.inknotes"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.paoloojs.inknotes"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Default direct release builds to arm64-v8a while keeping Flutter's
        // --target-platform and --split-per-abi flags fully compatible.
        val isReleaseTaskRequested =
            gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
        val hasExplicitTargetPlatform = project.findProperty("target-platform") != null
        val isSplitPerAbi =
            project.findProperty("split-per-abi")?.toString()?.equals("true", ignoreCase = true) == true
        if (isReleaseTaskRequested && !hasExplicitTargetPlatform && !isSplitPerAbi) {
            ndk {
                abiFilters += listOf("arm64-v8a")
            }
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val rawStoreFile = File(releaseStoreFile!!)
                storeFile =
                    if (rawStoreFile.isAbsolute) {
                        rawStoreFile
                    } else {
                        rootProject.file(releaseStoreFile)
                    }
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Use the configured release keystore when android/key.properties is present;
            // fall back to debug signing so local/CI builds without secrets still succeed.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            // Keep R8 minification & resource shrinking disabled for safe pdfrx/Drift native reflection.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    testOptions {
        unitTests {
            isReturnDefaultValues = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.mockito:mockito-core:5.14.2")
}

flutter {
    source = "../.."
}
