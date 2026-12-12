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

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    if (name == "better_player") {
        pluginManager.withPlugin("com.android.library") {
            val library = extensions.getByType(LibraryExtension::class.java)
            if (library.namespace == null) {
                // The pinned version declares its package in the manifest.
                library.namespace = "com.jhomlala.better_player"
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
