import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.workmate4u.workmate4u"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    signingConfigs {
        // Shared debug keystore committed to the repo so ALL developers use the
        // same SHA-1 fingerprint (CF:51:FA:CD:73:6D:EF:79:17:81:9A:32:A2:5F:E5:AE:C0:DD:7A:78)
        // for debug builds. Register this SHA-1 in Firebase Console for BOTH
        // com.workmate4u.workmate4u and com.workmate4u.partner before using Google Sign-In.
        getByName("debug") {
            keyAlias = "androiddebugkey"
            keyPassword = "android"
            storeFile = file("keystore/debug-keystore.jks")
            storePassword = "android"
        }
        create("release") {
            keyAlias = "upload"
            keyPassword = "Cbzxp#3422@"
            storeFile = file("keystore/release-keystore.jks")
            storePassword = "Cbzxp#3422@"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.workmate4u.workmate4u"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    flavorDimensions += "app"
    productFlavors {
        create("poster") {
            dimension = "app"
            applicationId = "com.workmate4u.workmate4u"
            resValue("string", "app_name", "Workmate4u")
        }
        create("partner") {
            dimension = "app"
            applicationId = "com.workmate4u.partner"
            resValue("string", "app_name", "Workmate4u Partner")
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Firebase BoM — keeps all Firebase library versions compatible
    implementation(platform("com.google.firebase:firebase-bom:34.13.0"))
    implementation("com.google.firebase:firebase-analytics")
    implementation("com.google.firebase:firebase-auth")
}
