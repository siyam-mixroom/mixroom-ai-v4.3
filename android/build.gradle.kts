import com.android.build.gradle.AppExtension
import com.android.build.gradle.LibraryExtension

allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

// These pinned legacy plugins declare their package only in their manifests.
val legacyPluginNamespaces = mapOf(
    "better_player" to "com.jhomlala.better_player",
    "image_gallery_saver" to "com.example.imagegallerysaver",
)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    legacyPluginNamespaces[name]?.let { manifestPackage ->
        pluginManager.withPlugin("com.android.library") {
            val library = extensions.getByType(LibraryExtension::class.java)
            if (library.namespace == null) {
                library.namespace = manifestPackage
            }
            if (name == "image_gallery_saver") {
                // Its pinned Kotlin plugin uses the build JVM's target.
                library.compileOptions.sourceCompatibility = JavaVersion.VERSION_17
                library.compileOptions.targetCompatibility = JavaVersion.VERSION_17
            }
        }
    }
}
subprojects {
    afterEvaluate {
        extensions.findByType(AppExtension::class.java)?.let { androidExt ->
            androidExt.compileSdkVersion(36)
        }
        extensions.findByType(LibraryExtension::class.java)?.let { androidExt ->
            androidExt.compileSdk = 36
            androidExt.defaultConfig.minSdk = 29
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

buildscript {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }
    dependencies {
        classpath("com.android.tools.build:gradle:8.9.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:1.9.20")
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
