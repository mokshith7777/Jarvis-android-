plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// The release workflow injects this file from GOOGLE_SERVICES_JSON_BASE64.
// Keep local/PR builds usable without committing Firebase project config.
if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.mokshith.jarvis.ai"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.mokshith.jarvis.ai"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("JARVIS_RELEASE_KEYSTORE_PATH")
            val storePassword = System.getenv("JARVIS_RELEASE_STORE_PASSWORD")
            val keyAlias = System.getenv("JARVIS_RELEASE_KEY_ALIAS")
            val keyPassword = System.getenv("JARVIS_RELEASE_KEY_PASSWORD")
            if (!keystorePath.isNullOrBlank() &&
                !storePassword.isNullOrBlank() &&
                !keyAlias.isNullOrBlank() &&
                !keyPassword.isNullOrBlank()
            ) {
                storeFile = file(keystorePath)
                this.storePassword = storePassword
                this.keyAlias = keyAlias
                this.keyPassword = keyPassword
            }
        }
    }

    buildTypes {
        debug {
            // Keep update compatibility with JARVIS PRO 3.5.0. When the persistent
            // JARVIS release keystore is available, CI debug-validation APKs use
            // that same signer instead of the runner's ephemeral debug key.
            val persistentSigning = signingConfigs.getByName("release")
            if (persistentSigning.storeFile != null) {
                signingConfig = persistentSigning
            }
        }
        release {
            // Never sign release builds with Android's debug key. If the private
            // signing secrets are absent, produce an unsigned artifact for CI only.
            val releaseSigning = signingConfigs.getByName("release")
            if (releaseSigning.storeFile != null) {
                signingConfig = releaseSigning
            } else {
                signingConfig = null
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter { source = "../.." }

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
