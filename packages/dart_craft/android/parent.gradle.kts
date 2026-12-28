// Applied by a plugin's build.gradle.kts. Answers where the CraftBridge Maven artifacts come from, and at which
// version, from the plugin's generated craftbridge.properties alone, so a release changes that file and no build
// logic.
import java.util.Properties

val pinFile = file("generated/craftbridge.properties")
val config = Properties().apply { pinFile.reader().use { load(it) } }
val repository = config.getProperty("repository", "")
val craftbridgeGroup = "io.github.christopherlinnett.craftbridge"

// What the file must give. One written before this script came to read a key does not give it, and a key read as
// nothing is a place nobody chose: the build is refused by name, with the command that writes the file again.
fun need(key: String): String = config.getProperty(key) ?: throw GradleException(
    "$pinFile gives no $key: an earlier generator wrote this file; write it again with " +
        "dart run craft_gate:generate, in the repository the file is in"
)

if (repository.isEmpty()) {
    // Before a release: the artifacts the parent's own publishing made, in the built folder of the pinned commit.
    // One place for every plugin of every repository, named by CRAFTBRIDGE_PARENTS alone, and in it one folder per
    // pinned commit that is never changed after it is made, so a parent of another commit cannot be there. A
    // folder beside each repository would be a different path for each, and Xcode refuses one package at two
    // paths. There is no default: a build that cannot see the variable is refused with the fix, never pointed at a
    // folder nobody chose.
    val parents = System.getenv("CRAFTBRIDGE_PARENTS")?.takeIf { it.isNotEmpty() }
        ?: throw GradleException(need("unset"))
    val built = File(parents, need("folder")).canonicalFile
    // Where the parent's builder puts the Maven repository in that folder is its to say, and the file carries it.
    val maven = File(built, need("maven"))
    if (!maven.isDirectory) {
        throw GradleException(need("missing").replace("{folder}", built.path))
    }
    // The app resolves a plugin's transitive dependencies with its own repositories, not the plugin's.
    rootProject.allprojects { repositories { maven { url = uri(maven) } } }
} else if (repository != "central") {
    // A release on GitHub keeps its files side by side, in no Maven layout, so the file says by a pattern how each is
    // found there. Only an ivy repository takes a pattern; the artifacts are the same, read through the Gradle module
    // metadata beside them alone, and no other library is looked for there.
    val pattern: String? = config.getProperty("pattern")
    rootProject.allprojects {
        repositories {
            if (pattern == null) {
                maven { url = uri(repository) }
            } else {
                ivy {
                    url = uri(repository)
                    patternLayout { artifact(pattern) }
                    metadataSources { gradleMetadata() }
                    content { includeGroup(craftbridgeGroup) }
                }
            }
        }
    }
}

// Every CraftBridge module at the one version, strictly: two plugins of one app that pin different versions fail
// the build by name, as SwiftPM fails two exact versions, rather than Gradle quietly taking the higher one, whose
// Kotlin would not match the other's native library. A build file names the modules without a version.
val craftbridgeVersion = need("version")
dependencies {
    constraints {
        for (module in need("modules").split(",")) {
            add("api", "$craftbridgeGroup:$module") { version { strictly(craftbridgeVersion) } }
        }
    }
}
