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

// The integration_test plugin asks for `androidx.test:runner:1.2+`. An open
// range like that makes Gradle ask Maven Central which versions exist, on
// every build that has to resolve it, and that one request is what kept
// failing: "Could not resolve androidx.test:runner:1.2+ > Remote host
// terminated the handshake", with the whole build going down with it.
//
// Naming the version outright removes the question. 1.3.0 is what `1.2+`
// already resolved to here -- a `strictly 1.3.0` constraint elsewhere in the
// graph was pinning it -- so this changes no version, only how Gradle
// arrives at it. Raise the number when the runner needs updating; nothing
// else looks it up.
//
// Caching the range for longer does NOT fix this: Gradle only caches a
// listing it managed to fetch, and here it never had one.
subprojects {
    configurations.all {
        resolutionStrategy.force("androidx.test:runner:1.3.0")
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
