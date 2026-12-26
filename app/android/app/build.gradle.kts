import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.fusion.desk"
    // 36 required by mobile_scanner (AAR metadata); the forked Flutter 3.22
    // default of 34 predates it.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.fusion.desk"
        // Hardware MediaCodec + Keystore-backed storage assumptions start at
        // API 26; lower floors were not verified by any device evidence.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        // Read the same Flutter-generated properties on both the Kotlin
        // Flutter plugin and older Groovy-based SDKs.
        val versions = Properties().apply {
            rootProject.file("local.properties").inputStream().use { load(it) }
        }
        versionCode = versions.getProperty("flutter.versionCode", "1").toInt()
        versionName = versions.getProperty("flutter.versionName", "1.0")
    }

    buildTypes {
        debug {
            // Instrumentation uninstalls its target debug package. Keep that
            // lifecycle separate from the installed release controller.
            applicationIdSuffix = ".testhost"
        }
        release {
            // R8 minification breaks mobile_scanner on real devices: the
            // plugin's MethodChannel handler throws NullPointerException
            // (getClass() on a null reference) once CameraX/ML Kit internals
            // are stripped or renamed, and the camera never starts. Debug
            // builds are unaffected. Keep minification off — APK size does
            // not matter more than silently broken native plugins.
            isMinifyEnabled = false
            isShrinkResources = false
            // Signing inputs are supplied externally (key.properties written
            // by the build wrapper from environment variables). Without them
            // releases fall back to debug signing and are development
            // evidence only.
            val keyProperties = rootProject.file("key.properties")
            if (keyProperties.exists()) {
                val props = Properties().apply {
                    keyProperties.inputStream().use { load(it) }
                }
                signingConfig = signingConfigs.create("external") {
                    storeFile = file(props.getProperty("storeFile"))
                    storePassword = props.getProperty("storePassword")
                    keyAlias = props.getProperty("keyAlias")
                    keyPassword = props.getProperty("keyPassword")
                }
            } else {
                signingConfig = signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.security:security-crypto:1.1.0")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    // Flutter's debug classpath pins androidx.test:runner to 1.3.0 via
    // consistent resolution; a newer androidTest runner cannot resolve.
    androidTestImplementation("androidx.test:runner:1.3.0")
    // integration_test pulls espresso-core/idling-resource 3.2.0, whose
    // manifests share the androidx.test.espresso namespace; AGP 9 rejects
    // duplicates. 3.7.0 gives idling-resource its own namespace.
    configurations.all {
        resolutionStrategy {
            force("androidx.test.espresso:espresso-core:3.7.0")
            force("androidx.test.espresso:espresso-idling-resource:3.7.0")
        }
    }
}

flutter {
    source = "../.."
}
