# Add project specific ProGuard rules here.
# You can control the set of applied configuration files using the
# proguardFiles setting in build.gradle.
#
# For more details, see
#   http://developer.android.com/guide/developing/tools/proguard.html

# Keep old facesdk if still referenced
-keep class com.kbyai.facesdk.** {*;}

# ─── flutter_face_liveness ────────────────────────────────────────────────────
-keep class com.infotech.face_liveness.** { *; }
-keep class com.infotech.flutter_face_liveness.** { *; }
-keepclassmembers class com.infotech.** { *; }

# ─── TensorFlow Lite ─────────────────────────────────────────────────────────
-keep class org.tensorflow.** { *; }
-keep class org.tensorflow.lite.** { *; }
-keepclassmembers class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.**

# ─── Google ML Kit Face Detection ────────────────────────────────────────────
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-dontwarn com.google.mlkit.**

# ─── CameraX ─────────────────────────────────────────────────────────────────
-keep class androidx.camera.** { *; }
-dontwarn androidx.camera.**

# ─── Flutter / Dart reflection ───────────────────────────────────────────────
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# ─── Keep TFLite model assets from being compressed/stripped ─────────────────
-keepclassmembers class * {
    @org.tensorflow.lite.support.metadata.MetadataExtractor *;
}