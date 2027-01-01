# Vision and Movement

This feature combines real-time face tracking with a physical ESP32-powered neck to create a responsive, "alive" companion.

## Face Tracking
- **Real-time Awareness**: The app uses ML Kit to track the user's face, providing data on position, size, and even "smile" intensity.
- **Mood and Emotion**: Based on the interaction (listening, speaking, thinking), the eyes change their shape and behavior, reacting to the conversation.
- **Person-Aware**: The system distinguishes between the user being present, looking at the camera, or interacting with the device.

## Neck Movement
- **Reactive Awareness**: The neck behaves like a pet. When you are in view, it watches you, maintaining your position in its "field of vision."
- **Dynamic Behaviors**:
    - **Watching**: Keeps the head centered on your face when you are nearby.
    - **Lost You**: If you move away, the neck remembers where you were and looks in that direction before beginning a search.
    - **Scanning**: When you are gone for a while, it periodically scans the room to see if you've returned.
    - **Wandering**: In the absence of any activity, it performs random, smooth "idle" movements to remain lifelike.
- **Interaction**: It reacts to voice direction, specific commands (like "look at me"), and also syncs with the conversational rhythm (bobbing to music or nodding during speech).

## How They Work Together
The system splits responsibility between **Visual Intent** and **Physical Execution**:
1.  **Face Tracking** provides the "Eyes" and the "Intent." It determines what the character is feeling (Mood) and where it wants to look.
2.  **Neck Movement** provides the "Body." It translates the visual intents into actual servo movements while handling the complex logic of spatial awareness (e.g., "I saw you here a second ago, so I'll look that way while I scan").
3.  **Contextual Synergy**: Because the face tracker provides a high-frequency update of your position, the neck can smoothly transition between different states (Watching, Lost, Scanning) without feeling jarring. This creates a cohesive experience where the character feels like it is aware of your presence in a 3D space.
