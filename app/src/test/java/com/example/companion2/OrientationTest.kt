package com.example.companion2

import android.content.pm.ActivityInfo
import org.junit.Assert.assertEquals
import org.junit.Test

// Which way up the screen is: the eyes lie sideways, the pages with things to type turn with you
class OrientationTest {
    @Test
    fun theEyesLieSideways() {
        assertEquals(
            ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE,
            wantedOrientation(filling = false, hanging = false)
        )
    }

    @Test
    fun hangingTurnsTheEyesOver() {
        assertEquals(
            ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE,
            wantedOrientation(filling = false, hanging = true)
        )
    }

    @Test
    fun settingsAndSetupTurnWithThePhoneEvenWhenHanging() {
        for (hanging in listOf(false, true)) {
            assertEquals(
                ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR,
                wantedOrientation(filling = true, hanging = hanging)
            )
        }
    }
}
