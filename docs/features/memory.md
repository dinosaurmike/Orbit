# Memory Feature

The memory feature allows Orbit to remember specific facts about you, your interests, and your environment across different conversations. It serves as a long-term memory for the AI, helping it provide more personalized and context-aware responses.

## How it Works

- **Storage**: Memory is stored as a list of dated notes, with each line representing a separate memory.
- **Capacity**: Up to 80 notes are kept in memory, with the oldest ones being dropped off first as new ones are added.
- **Persistence**: All memory is stored locally on the device and persists across app restarts. It is not included in any cloud backups.
- **Privacy**: Users can turn the memory feature on or off in the Privacy settings.

## Context in Conversations

At the start of every conversation, Orbit's current memory is included in the system instructions. This ensures that the AI is aware of the things you've told it to remember before it starts responding to your requests.

## Interaction

### User Interaction
Users can manage their memories through the Settings screen:
- **View**: See a list of everything Orbit currently remembers.
- **Edit**: Update existing memories to keep them accurate.
- **Clear**: Wipe specific memories or the entire memory list.

### AI Interaction
Orbit can interact with its memory dynamically during a conversation using the following tools:
- `remember(note)`: Used by Orbit to save a new fact or piece of information about you.
- `forget(number)`: Used by Orbit to remove a specific memory from its list when it's no longer relevant.
- `set_user_name(name)`: A specific tool to update how Orbit addresses you.

## Technical Details
- **Maximum Notes**: 80
- **Sync**: Real-time updates via `SharedPreferences` and Compose state.
- **Identity**: It keeps a specific memory of your name to personalize the experience.
