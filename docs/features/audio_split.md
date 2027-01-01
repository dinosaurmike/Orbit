# Audio Split

## Objective
Separate music audio to a Bluetooth speaker while keeping Orbit's voice on the built-in speaker.

## Mechanism
This is achieved by using different audio streams and modes provided by the Android `AudioManager`:

- **Music:** Uses `AudioAttributes.USAGE_MEDIA` and `AudioAttributes.CONTENT_TYPE_MUSIC`. This stream is typically routed to the default media output (e.g., Bluetooth speakers, headphones).
- **Voice:** Uses `AudioAttributes.USAGE_VOICE_COMMUNICATION` and `AudioAttributes.CONTENT_TYPE_SPEECH`. By setting the mode to `AudioAttributes.MODE_IN_COMMUNICATION`, the system treats the audio as a call, which usually routes it to the built-in speaker (earpiece/speakerphone) and enables echo cancellation.

## Behavior
When a Bluetooth speaker is connected:
- The **Music** stream will automatically route to the Bluetooth speaker.
- The **Voice** stream will remain on the built-in speaker because it is handled as a communication stream.

## Implementation Details
- **MusicControl.kt**: Ensures music plays on the media stream.
- **Audio.kt**: Configures the `Speaker` and `Microphone` to use communication attributes.
- **OrbitAudio.kt**: Handles the actual playback of Orbit's voice, ensuring it uses the communication stream.
