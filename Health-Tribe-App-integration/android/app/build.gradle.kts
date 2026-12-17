import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.android.libraries.mapsplatform.secrets-gradle-plugin")
}

secrets {
    ignoreList.addAll(
        listOf(
            "flutter.sdk",
            "flutter.buildMode",
            "flutter.versionName",
            "flutter.versionCode"
        )
    )
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.healthtribe.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        val isGpsTestMode = project.findProperty("dart-defines")
            ?.toString()
            ?.split(",")
            ?.mapNotNull { encoded ->
                runCatching { String(Base64.getDecoder().decode(encoded)) }.getOrNull()
            }
            ?.any { it == "GPS_TEST_MODE=true" } == true

        applicationId = if (isGpsTestMode) {
            "com.healthtribe.app.gpstest"
        } else {
            "com.healthtribe.app"
        }
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 26)  // Required for Health Connect and modern sensors
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
        manifestPlaceholders["API_BASE_URL"] = ""
        manifestPlaceholders["appLabel"] = if (isGpsTestMode) {
            "Health Tribe GPS Test"
        } else {
            "Health Tribe"
        }
    }

    val isReleaseBuild = gradle.startParameter.taskNames.any {
        it.contains("Release", ignoreCase = true) || it.equals("bundle", ignoreCase = true) || it.endsWith(":bundle", ignoreCase = true)
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
                storeFile = keystoreProperties["storeFile"]?.let { file(it.toString()) }
                storePassword = keystoreProperties["storePassword"] as String?
            }
        }
    }

    buildTypes {
        release {
            if (isReleaseBuild && !keystorePropertiesFile.exists()) {
                throw GradleException("Release build failed: android/key.properties was not found. Please create it with storePassword, keyPassword, keyAlias, and storeFile.")
            }
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                signingConfig = signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )

            // Validate release-critical configuration only when building a release target
            if (isReleaseBuild) {
                val localProperties = Properties()
                val localPropertiesFile = rootProject.file("local.properties")
                if (localPropertiesFile.exists()) {
                    localPropertiesFile.inputStream().use { localProperties.load(it) }
                }
                val apiBaseUrl = localProperties.getProperty("API_BASE_URL")
                    ?: System.getenv("API_BASE_URL")

                if (apiBaseUrl.isNullOrBlank()) {
                    throw GradleException("Release build failed: Required configuration (API_BASE_URL) is missing in local.properties or environment.")
                }
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("com.google.android.gms:play-services-auth-api-phone:18.1.0")
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
}

configurations.all {
    resolutionStrategy {
        exclude(group = "com.google.firebase", module = "firebase-iid")
    }
}
