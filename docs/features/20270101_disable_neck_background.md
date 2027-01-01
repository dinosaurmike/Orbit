# Disable Neck Movement when App Backgrounded

**Date:** 2027-01-01
**Status:** Planned

## Goal
Prevent the neck servos from moving or continuing a movement when the Orbit app is not in the foreground. This saves power, prevents unexpected movements while the phone is in a pocket/bag, and ensures safety.

## Proposed Implementation

### 1. Lifecycle Tracking
Modify `MainActivity.kt` or a dedicated lifecycle observer to detect when the app moves to the background (`onPause` or `onStop`) and returns to the foreground (`onResume`).

### 2. Neck Control Integration
In `Neck.kt`:
- Add a `isEnabled` flag or a `setMovementEnabled(boolean)` method.
- In the `Neck.step(dt)` loop, check this flag before calculating or sending new positions to `NeckLink`.
- When disabled, the neck should either:
    - Stop immediately (hold current position).
    - Or, ideally, move to a "neutral/safe" home position before disabling.

### 3. State Management
- When the app is backgrounded:
    - Call `Neck.setMovementEnabled(false)`.
    - Optionally send a "stop/relax" command to the ESP32 to prevent servo jitter or heat.
- When the app returns to foreground:
    - Call `Neck.setMovementEnabled(true)`.
    - Trigger a "wake up" or "re-center" movement to smoothly resume interaction.

## Testing Checklist
- [ ] Verify neck stops moving immediately upon switching apps.
- [ ] Verify neck resumes movement when returning to Orbit.
- [ ] Ensure no "snap" movements occur during the transition from disabled to enabled.
- [ ] Test behavior when the screen turns off (doze/sleep) vs. just switching apps.
