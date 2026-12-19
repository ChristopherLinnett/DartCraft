package io.github.christopherlinnett.effectsdart.effects_dart_example

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which builds and which launches give the engine's starts to the measuring program's probe: a launch's route comes
 * from outside the app, so only a build made for measuring may hand the process's starter to the probe.
 */
class GpuProbeTest {
    @Test fun `this ordinary build launched with the measuring route keeps the plugin's starter`() {
        // The build these tests run in is made with no measuring flag, as an ordinary example build is.
        assertFalse(BuildConfig.MEASURING_BUILD)
        assertFalse(probeTakesStarts(BuildConfig.MEASURING_BUILD, GpuProbe.ROUTE))
    }

    @Test fun `an ordinary build keeps the plugin's starter whatever its launch names`() {
        for (route in listOf(GpuProbe.ROUTE, "/trips", "/", null)) {
            assertFalse("route $route", probeTakesStarts(measuringBuild = false, route = route))
        }
    }

    @Test fun `a measuring build gives the probe the starts of the launch that names the gpu part alone`() {
        assertTrue(probeTakesStarts(measuringBuild = true, route = GpuProbe.ROUTE))
        for (route in listOf("/trips", "/", null)) {
            assertFalse("route $route", probeTakesStarts(measuringBuild = true, route = route))
        }
    }
}
