allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Some plugins (sentry_flutter) still compile their Java for version 8. javac then prints
// "source value 8 is obsolete" on every build. The app itself targets Java 17; this only hides that notice.
subprojects {
    tasks.withType<JavaCompile>().configureEach {
        options.compilerArgs.add("-Xlint:-options")
    }
}

// camera_android_camerax compiles against CameraX 1.5, whose public classes carry jspecify type annotations
// on fields typed with androidx.concurrent.futures.CallbackToFutureAdapter. CameraX keeps that library off its
// API classpath, and newer javac versions (the JDK bundled with recent Android Studio) must load the class to
// attach the annotations, so the plugin fails with "class file for ...CallbackToFutureAdapter not found".
// Older JDKs (CI's 17) skip that step. Putting the library on the plugin's compile classpath fixes both.
subprojects {
    if (name == "camera_android_camerax") {
        plugins.withId("com.android.library") {
            dependencies.add("implementation", "androidx.concurrent:concurrent-futures:1.2.0")
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
