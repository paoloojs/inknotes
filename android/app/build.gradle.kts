import java.io.File
import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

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

// Supports both `-PallowDebugSigning=true` and `ORG_GRADLE_PROJECT_allowDebugSigning=true`.
val allowDebugSigning =
    project.findProperty("allowDebugSigning")?.toString()?.equals("true", ignoreCase = true) == true
val isReleaseTaskRequested =
    gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }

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
            when {
                hasReleaseKeystore -> {
                    signingConfig = signingConfigs.getByName("release")
                }
                allowDebugSigning -> {
                    logger.warn(
                        "WARNING: android/key.properties is missing or incomplete; " +
                            "signing release build with the debug keystore because allowDebugSigning=true was set.",
                    )
                    signingConfig = signingConfigs.getByName("debug")
                }
                else -> {
                    // Never silently fall back to debug signing for release builds;
                    // enforced below when a release packaging task is actually scheduled.
                    signingConfig = null
                }
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    testOptions {
        unitTests {
            isReturnDefaultValues = true
        }
    }
}

val appProjectPath = project.path
gradle.taskGraph.whenReady {
    val isReleasePackagingTask =
        allTasks.any { task ->
            task.path.startsWith("$appProjectPath:") &&
                task.name.contains("Release", ignoreCase = true) &&
                (
                    task.name.startsWith("assemble", ignoreCase = true) ||
                        task.name.startsWith("bundle", ignoreCase = true) ||
                        task.name.startsWith("package", ignoreCase = true) ||
                        task.name.startsWith("sign", ignoreCase = true) ||
                        task.name.startsWith("validateSigning", ignoreCase = true)
                )
        }
    if ((isReleaseTaskRequested || isReleasePackagingTask) && !hasReleaseKeystore && !allowDebugSigning) {
        throw GradleException(
            "Release signing is not configured: android/key.properties is missing or incomplete. " +
                "Configure android/key.properties with a valid release keystore, or explicitly opt in " +
                "to debug signing for local/F-Droid builds by passing -PallowDebugSigning=true " +
                "(or setting ORG_GRADLE_PROJECT_allowDebugSigning=true for Flutter CLI).",
        )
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
