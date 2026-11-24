group = "io.github.christopherlinnett.effectsdart"
version = "1.0-SNAPSHOT"

plugins {
    id("com.android.library")
}

// The core plugin this one is built on, which Flutter adds to an app's build with it. It holds the one definition of
// where the parent's Kotlin libraries come from and at which version, read from this plugin's own generated
// craftbridge.properties. Named through the project's file, never as a string literal: Android Lint's release check
// follows a literal `apply(from = "...")` into the script and fails the app's release build on it.
val core = findProject(":dart_craft") ?: throw GradleException("dart_craft is not in this build: add it to pubspec.yaml")
apply(from = core.file("parent.gradle.kts"))

android {
    namespace = "io.github.christopherlinnett.effectsdart"

    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 29
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // The registry the engine's starter is registered in, and the interface a started engine answers.
    api(project(":dart_craft"))
    // The version is parent.gradle.kts's strict constraint. No type of the parent's EffectCraft library is in this
    // plugin's own API, so an app does not get it to compile against.
    implementation("io.github.christopherlinnett.craftbridge:effects")
}
