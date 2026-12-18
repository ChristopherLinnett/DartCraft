plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.christopherlinnett.effectsdart.effects_dart_example"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.christopherlinnett.effectsdart.effects_dart_example"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29
        // Only the ABIs the parent's native library is built for (its POM's craftbridge.abiFilters).
        ndk {
            abiFilters.clear()
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Runs the tests under src/androidTest, which need a device and EffectCraft's own native library.
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
    // The reader of compiled classes: the test of the plugin's native side reads what the plugin calls with it.
    testImplementation("org.ow2.asm:asm:9.9")
    // The version Flutter's own integration_test brings, so the two never disagree.
    androidTestImplementation("androidx.test:runner:1.3.0")
    // EffectCraft's own engine, which the instrumented tests start and write a document in: the plugin keeps it out of
    // what an app compiles against. Its version is the strict one the plugins' parent.gradle.kts sets.
    androidTestImplementation("io.github.christopherlinnett.craftbridge:effects")
}

flutter {
    source = "../.."
}
