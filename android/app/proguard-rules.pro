# R8 keep rules for release builds. Referenced from android/app/build.gradle.kts:
#   buildTypes { release { proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro") } }
# One comment per rule: which crash it prevents. Verify in
# build/app/outputs/mapping/release/mapping.txt. See stack-flutter-android pitfalls.md.

# --- Uncomment what the app uses ---

# protobuf-lite finds message fields by name ("Field platform_ for X not found"):
#-keep class * extends com.google.protobuf.GeneratedMessageLite { *; }
#-keep class com.google.protobuf.** { *; }
#-dontwarn com.google.protobuf.**

# MediaPipe native code calls back into Java classes by name over JNI:
#-keep class com.google.mediapipe.** { *; }
#-dontwarn com.google.mediapipe.**

# Flogger loads its backend by class name (ExceptionInInitializerError):
#-keep class com.google.common.flogger.** { *; }
#-dontwarn com.google.common.flogger.**

# google_mlkit_text_recognition references every script's options class; only
# Latin (bundled) and Japanese (build.gradle.kts) are shipped. Without these,
# R8 fails the release build with "Missing class ...ChineseTextRecognizerOptions".
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit creates its component registrars by reflection (no-arg constructor).
# R8 full mode removed them: OCR failed in release only with
# "NoSuchMethodException: com.google.mlkit.vision.text.internal.TextRegistrar.<init> []"
# (2026-12-06, emulator release build). Keep every registrar's constructor.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
-keep class com.google.mlkit.**.*Registrar { <init>(); }
