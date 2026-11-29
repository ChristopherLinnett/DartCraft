package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.content.ContextWrapper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineStarter
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.effectsdart.EffectsDartPlugin
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.objectweb.asm.ClassReader
import org.objectweb.asm.ClassVisitor
import org.objectweb.asm.FieldVisitor
import org.objectweb.asm.Handle
import org.objectweb.asm.MethodVisitor
import org.objectweb.asm.Opcodes
import org.objectweb.asm.Type
import java.io.File
import java.util.jar.JarFile

/**
 * The plugin's native side, which is a registration and nothing else. What it does is read from what the compiler
 * made of it, every class of the plugin's own, so the rule holds whatever the source is written as.
 */
class EffectsDartPluginTest {
    @Test fun `the plugin asks the parent for a start and the engine's core, and the core for its registry and its adapter`() {
        val calls = compiledPlugin().flatMap(::callsOf)
        assertEquals(setOf("start", "getCore"), calls.madeOf(PARENT))
        assertEquals(setOf("register", "asPreviewingBridgeEngine"), calls.madeOf(CORE))
    }

    @Test fun `no class of the plugin answers the core as an engine - a started engine is the parent's own`() {
        val classes = compiledPlugin().map(::classOf)
        assertTrue(classes.contains(EffectsDartPlugin::class.java))
        for (compiled in classes) {
            assertFalse("${compiled.name} answers the core as an engine", BridgeEngine::class.java.isAssignableFrom(compiled))
        }
    }

    // The registry keeps the first starter a plugin of the process registers, and every Flutter engine's calls go to
    // it: a starter that kept anything, the first Flutter engine's binding above all, would hand it to the others.
    // Kotlin keeps what a lambda captures in a field of a class of its own, or passes it to the call that makes the
    // lambda, so neither may be there.
    @Test fun `the starter keeps nothing - no class of the plugin holds a field, and the lambda that starts captures nothing`() {
        val compiled = compiledPlugin()
        assertEquals(emptyList<String>(), compiled.flatMap(::instanceFieldsOf))
        val made = compiled.flatMap(::startersMadeBy)
        val starterClasses = compiled.filter { EngineStarter::class.java.isAssignableFrom(classOf(it)) }
        assertTrue("the plugin makes no starter", made.isNotEmpty() || starterClasses.isNotEmpty())
        for (captured in made) {
            assertEquals("a starter is made with what it captures", emptyList<String>(), captured)
        }
    }

    @Test fun `attaching registers the starter under effects, once, and a detach leaves it`() {
        val host = CraftBridgeHost(ContextWrapper(null), defaultFolders = { Folders("/c", null, "/c/config", "/c/cache", "/c/models", "/c/staged", null, emptyList()) })

        fun start(): FlutterError {
            try {
                runBlocking { host.startEngine("effects", StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED)) }
            } catch (error: FlutterError) {
                return error
            }
            fail("an EffectCraft engine started on a machine that has no native library of it")
            throw AssertionError()
        }
        assertEquals("unknown-noun", start().code)

        val plugin = EffectsDartPlugin()
        plugin.onAttachedToEngine(binding)
        // The parent's start is what answers now. It cannot start an engine here, where neither Android nor the
        // native library is, and says so as any native failure does.
        val refused = start()
        assertEquals("internal", refused.code)

        // A second Flutter engine attaches the plugin again, and the first one's detach is not the process's.
        EffectsDartPlugin().onAttachedToEngine(binding)
        plugin.onDetachedFromEngine(binding)
        assertEquals(refused.message, start().message)
    }
}

/** The parent's Kotlin libraries, as a compiled class names their classes. */
private const val PARENT = "io/github/christopherlinnett/craftbridge/"

/** The core plugin's Kotlin, as a compiled class names its classes. */
private const val CORE = "io/github/christopherlinnett/dartcraft/"

/** The plugin's own Kotlin, as a compiled class names its classes. */
private const val PLUGIN = "io/github/christopherlinnett/effectsdart/"

/** A method one compiled class calls: the class that owns it, and its name. */
private data class Call(
    val owner: String,
    val name: String,
)

/** The names of the methods among these calls that a class of the package [prefix] owns. */
private fun List<Call>.madeOf(prefix: String): Set<String> = filter { it.owner.startsWith(prefix) }.map { it.name }.toSet()

/**
 * A binding with nothing in it, which no Flutter engine is needed to make: the plugin reads none of it, and a
 * plugin that came to read it, for a channel of its own, would fail here.
 */
private val binding =
    FlutterPlugin.FlutterPluginBinding::class.java.constructors.single().let {
        it.newInstance(*arrayOfNulls<Any>(it.parameterCount)) as FlutterPlugin.FlutterPluginBinding
    }

/** Every compiled class of the plugin's own module, as its bytes, read from where the plugin's class was loaded. */
private fun compiledPlugin(): List<ByteArray> {
    val home = File(EffectsDartPlugin::class.java.protectionDomain.codeSource.location.toURI())
    val classes =
        if (home.isDirectory) {
            home.walkTopDown().filter { it.isFile && it.extension == "class" }.map { it.readBytes() }.toList()
        } else {
            JarFile(home).use { jar ->
                jar.entries().toList().filter { it.name.endsWith(".class") }.map { jar.getInputStream(it).readBytes() }
            }
        }
    val own = classes.filter { ClassReader(it).className.startsWith(PLUGIN) }
    assertTrue("no compiled class of the plugin in $home", own.isNotEmpty())
    return own
}

/** The class [compiled] is, as this test's class loader loads it. */
private fun classOf(compiled: ByteArray): Class<*> = Class.forName(ClassReader(compiled).className.replace('/', '.'))

/** The instance fields [compiled] declares, each as its class and its name: what an object of it keeps. */
private fun instanceFieldsOf(compiled: ByteArray): List<String> {
    val reader = ClassReader(compiled)
    val fields = mutableListOf<String>()
    reader.accept(
        object : ClassVisitor(Opcodes.ASM9) {
            override fun visitField(
                access: Int,
                name: String,
                descriptor: String,
                signature: String?,
                value: Any?,
            ): FieldVisitor? {
                if (access and Opcodes.ACC_STATIC == 0) {
                    fields += "${reader.className}.$name"
                }
                return null
            }
        },
        0,
    )
    return fields
}

/**
 * For each lambda the methods of [compiled] make into an engine's starter, the types of what the call that makes it
 * is handed, which are what the lambda captures.
 */
private fun startersMadeBy(compiled: ByteArray): List<List<String>> {
    val starter = Type.getInternalName(EngineStarter::class.java)
    val made = mutableListOf<List<String>>()
    ClassReader(compiled).accept(
        object : ClassVisitor(Opcodes.ASM9) {
            override fun visitMethod(
                access: Int,
                name: String?,
                descriptor: String?,
                signature: String?,
                exceptions: Array<out String>?,
            ): MethodVisitor =
                object : MethodVisitor(Opcodes.ASM9) {
                    override fun visitInvokeDynamicInsn(
                        name: String,
                        descriptor: String,
                        bootstrap: Handle,
                        vararg arguments: Any?,
                    ) {
                        if (Type.getReturnType(descriptor).internalName == starter) {
                            made += Type.getArgumentTypes(descriptor).map { it.className }
                        }
                    }
                }
        },
        0,
    )
    return made
}

/** Every method the methods of [compiled] call, a lambda's body among them, which the compiler makes a method. */
private fun callsOf(compiled: ByteArray): List<Call> {
    val calls = mutableListOf<Call>()
    ClassReader(compiled).accept(
        object : ClassVisitor(Opcodes.ASM9) {
            override fun visitMethod(
                access: Int,
                name: String?,
                descriptor: String?,
                signature: String?,
                exceptions: Array<out String>?,
            ): MethodVisitor =
                object : MethodVisitor(Opcodes.ASM9) {
                    override fun visitMethodInsn(
                        opcode: Int,
                        owner: String,
                        name: String,
                        descriptor: String,
                        isInterface: Boolean,
                    ) {
                        calls += Call(owner, name)
                    }
                }
        },
        0,
    )
    return calls
}
