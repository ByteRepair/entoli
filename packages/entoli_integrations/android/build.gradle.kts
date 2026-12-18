group = "io.byterepair.entoli.integrations"
version = "1.0"

plugins {
    id("com.android.library")
}

// AGP 9 compiles Kotlin itself unless the app opts out, which this app's
// gradle.properties does (android.builtInKotlin=false).
val agpMajor = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt()
val builtInKotlin =
    agpMajor >= 9 && (providers.gradleProperty("android.builtInKotlin").orNull?.toBoolean() ?: true)
if (!builtInKotlin) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

project.extensions.configure(org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension::class.java) {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

android {
    namespace = "io.byterepair.entoli.integrations"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 26
    }
}

dependencies {
    implementation("androidx.health.connect:connect-client:1.1.0")
}
