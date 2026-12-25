plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val syncSharedAssets by tasks.registering(Copy::class) {
    from("../../shared") {
        include("dictionary.tsv", "phrases.json", "stopwords.json", "app_scenes.json", "prompts.json")
    }
    into(layout.buildDirectory.dir("generated/sharedAssets/shared"))
}

android {
    namespace = "com.subtle.app"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.subtle.app"
        minSdk = 26
        targetSdk = 34
        versionCode = 4
        versionName = "0.4.0"
    }

    sourceSets {
        getByName("main") {
            assets.srcDir(layout.buildDirectory.dir("generated/sharedAssets"))
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // Sign with debug config by default so CI-built APKs install directly on any Android phone
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
}

tasks.named("preBuild") {
    dependsOn(syncSharedAssets)
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("com.google.android.material:material:1.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1")
}
