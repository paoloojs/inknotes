# InkNotes Android R8 / ProGuard Rules
# Conservative keep rules for Flutter embedding, InkNotes MethodChannel bridges,
# native JNI/FFI plugins (Drift/SQLite, pdfrx/PDFium, dart-lang jni), and platform plugins.

# ---------------------------------------------------------------------------
# General JNI, Reflection, Kotlin Metadata & Annotations
# ---------------------------------------------------------------------------
-keepattributes Signature,InnerClasses,EnclosingMethod,RuntimeVisibleAnnotations,RuntimeVisibleParameterAnnotations,RuntimeVisibleTypeAnnotations,*Annotation*

-keepclasseswithmembernames class * {
    native <methods>;
}

-keep class kotlin.Metadata { *; }

-keep @androidx.annotation.Keep class * { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}

# ---------------------------------------------------------------------------
# Flutter Embedding & Generated Plugin Registrant
# ---------------------------------------------------------------------------
-keep class io.flutter.** { *; }
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# ---------------------------------------------------------------------------
# InkNotes Kotlin Classes & MethodChannel Bridges
# ---------------------------------------------------------------------------
-keep class io.github.paoloojs.inknotes.** { *; }

# ---------------------------------------------------------------------------
# Dart JNI / FFI Bridges (jni, jni_flutter)
# ---------------------------------------------------------------------------
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

# ---------------------------------------------------------------------------
# Drift / SQLite Native Bindings (sqlite3_flutter_libs / sqlcipher_flutter_libs)
# ---------------------------------------------------------------------------
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }
-keep class eu.simonbinder.sqlcipher_flutter_libs.** { *; }
-keep class org.sqlite.** { *; }
-keep class com.tekartik.sqflite.** { *; }

# ---------------------------------------------------------------------------
# pdfrx / PDFium Native Bindings
# ---------------------------------------------------------------------------
-keep class jp.espresso3389.pdfrx.** { *; }
-keep class com.shockwave.pdfium.** { *; }

# ---------------------------------------------------------------------------
# Flutter Platform Plugins (file_picker, wakelock_plus, url_launcher,
# package_info_plus, path_provider)
# ---------------------------------------------------------------------------
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class dev.fluttercommunity.plus.wakelock.** { *; }
-keep class dev.fluttercommunity.plus.packageinfo.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }

# ---------------------------------------------------------------------------
# Optional Compile-Only Annotation Libraries
# ---------------------------------------------------------------------------
-dontwarn javax.annotation.**
-dontwarn org.jetbrains.annotations.**
-dontwarn com.google.errorprone.annotations.**
