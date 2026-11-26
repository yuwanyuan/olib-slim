# R8 keep rules for the Flutter app.
#
# Flutter's engine and plugins ship their own consumer rules; these entries
# cover the embedding layer and anything resolved reflectively by plugins.

-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# flutter_inappwebview loads some classes reflectively.
-keep class com.pichillilorenzo.flutter_inappwebview_android.** { *; }

# Keep annotations used by JSON/serialization code paths.
-keepattributes *Annotation*
-keepattributes Signature
-keepattributes InnerClasses

# Do not warn about optional platform classes.
-dontwarn io.flutter.embedding.**
