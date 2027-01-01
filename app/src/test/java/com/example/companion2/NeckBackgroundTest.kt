package com.example.companion2

import org.junit.Assert.assertEquals
import org.junit.Test
import org.mockito.Mockito.*
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever

class NeckBackgroundTest {
    @Test fun stepDoesNothingWhenDisabled() {
        val settings = mock<Settings>()
        val tracker = mock<FaceTracker>()
        val gemini = mock<GeminiLive>()
        val link = mock<NeckLink>()
        val neck = Neck(settings, tracker, gemini, link)

        // Set initial position
        neck.isEnabled = true
        neck.step(0.033f)
        val panBefore = neck.pan
        val tiltBefore = neck.tilt

        // Disable and step
        neck.isEnabled = false
        neck.step(0.033f)

        // Position should not have changed
        assertEquals("pan should not change when disabled", panBefore, neck.pan, 0f)
        assertEquals("tilt should not change when disabled", tiltBefore, neck.tilt, 0f)
    }

    @Test fun movementResumesWhenEnabled() {
        val settings = mock<Settings>()
        val tracker = mock<FaceTracker>()
        val gemini = mock<GeminiLive>()
        val link = mock<NeckLink>()
        val neck = Neck(settings, tracker, gemini, link)

        // Mock settings for panRange
        whenever(settings.panRange).thenReturn(90f)
        whenever(settings.tiltUp).thenReturn(20f)
        whenever(settings.tiltDown).thenReturn(20f)

        // Disable, step, and verify no change
        neck.isEnabled = false
        val panBefore = neck.pan
        neck.step(0.033f)
        assertEquals("pan should not change when disabled", panBefore, neck.pan, 0f)

        // Enable, step, and verify it can move (by simulating a face)
        whenever(tracker.seesFace()).thenReturn(true)
        whenever(tracker.rawX).thenReturn(0.5f) // Look right
        
        neck.isEnabled = true
        neck.step(0.033f)
        
        // It might take a few steps to move significantly, but it should no longer be frozen
        // In a real test we might loop step() a few times
        repeat(10) { neck.step(0.033f) }
        
        // It should have moved away from 0f now
        org.junit.Assert.assertNotEquals("pan should change when enabled and face seen", panBefore, neck.pan, 0f)
    }
}
