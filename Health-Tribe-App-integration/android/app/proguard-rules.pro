# Proguard/R8 rules to suppress warnings about missing classes
-dontwarn com.google.firebase.iid.FirebaseInstanceId

# Prevent Supabase/PostgREST serialization from breaking
-keepattributes Signature, InnerClasses, EnclosingMethod, Annotation
-keep class io.ktor.** { *; }
-dontwarn io.ktor.**

# Protect network response serialization models (Gson, Jackson, or Kotlinx Serialization)
-keepclassmembers class * {
    @com.google.gson.annotations.SerializedName <fields>;
    @kotlinx.serialization.SerialName <fields>;
}

# Protect MSG91 or external HTTP model classes (adjust the package if using a specific SDK)
-keep class com.msg91.** { *; }
-dontwarn com.msg91.**

# Flutter Engine & Embedding ProGuard Rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.embedding.**

# Firebase & Play Services Keep Rules
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# Google Health Connect Keep Rules
-keep class androidx.health.connect.client.** { *; }
-dontwarn androidx.health.connect.client.**

# Keep dynamically referenced notification icons from resource shrinking
-keepclassmembers class **.R$drawable {
    public static int ic_stat_healthtribe;
    public static int ic_stat_onesignal_default;
}

# Google ML Kit Text Recognition, Language ID & Barcode Scanning Keep Rules
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-keep class com.google.android.gms.internal.mlkit_** { *; }
