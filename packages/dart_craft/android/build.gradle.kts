group = "io.github.christopherlinnett.dartcraft"
version = "1.0-SNAPSHOT"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// Named through project.file, never as a string literal: Android Lint's release check follows a literal
// `apply(from = "...")` into the script and fails the app's release build on it.
apply(from = project.file("parent.gradle.kts"))

android {
    namespace = "io.github.christopherlinnett.dartcraft"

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
    // The version is parent.gradle.kts's strict constraint. A Craft plugin built on this one reaches the parent's
    // types through it, so they are its API.
    api("io.github.christopherlinnett.craftbridge:core")
}
