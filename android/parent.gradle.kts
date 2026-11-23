// Applied by a plugin's build.gradle.kts. Answers where the CraftBridge Maven artifacts come from, and at which
// version, from the plugin's generated craftbridge.properties alone, so a release changes that file and no build
// logic.
import java.util.Properties

val config = Properties().apply { file("generated/craftbridge.properties").reader().use { load(it) } }
val repository = config.getProperty("repository", "")

if (repository.isEmpty()) {
    // Before a release: the artifacts the parent's own publishing made, in the built folder of the pinned commit.
    // One place for every plugin of every repository, named by CRAFTBRIDGE_PARENTS alone, and in it one folder per
    // pinned commit that is never changed after it is made, so a parent of another commit cannot be there. A
    // folder beside each repository would be a different path for each, and Xcode refuses one package at two
    // paths. There is no default: a build that cannot see the variable is refused with the fix, never pointed at a
    // folder nobody chose.
    val parents = System.getenv("CRAFTBRIDGE_PARENTS")?.takeIf { it.isNotEmpty() }
        ?: throw GradleException(config.getProperty("unset"))
    val built = File(parents, config.getProperty("folder")).canonicalFile
    val maven = File(built, "maven")
    if (!maven.isDirectory) {
        throw GradleException(config.getProperty("missing").replace("{folder}", built.path))
    }
    // The app resolves a plugin's transitive dependencies with its own repositories, not the plugin's.
    rootProject.allprojects { repositories { maven { url = uri(maven) } } }
} else if (repository != "central") {
    rootProject.allprojects { repositories { maven { url = uri(repository) } } }
}

// Every CraftBridge module at the one version, strictly: two plugins of one app that pin different versions fail
// the build by name, as SwiftPM fails two exact versions, rather than Gradle quietly taking the higher one, whose
// Kotlin would not match the other's native library. A build file names the modules without a version.
val craftbridgeVersion = config.getProperty("version")
dependencies {
    constraints {
        for (module in config.getProperty("modules").split(",")) {
            add("api", "io.github.christopherlinnett.craftbridge:$module") { version { strictly(craftbridgeVersion) } }
        }
    }
}
