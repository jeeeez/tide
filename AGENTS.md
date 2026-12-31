# Project Instructions

## Unit Testing

- Do not add, restore, generate, or run unit tests in this repository.
- Do not add unit-test files, mocks, fixtures, coverage configuration, test scripts, or unit-test dependencies.
- Do not propose unit tests as follow-up work.
- Verify changes with linting, production builds, and focused manual smoke checks instead.
- Change this policy only when the user explicitly requests it.

## UI Consistency

- Reuse Tide's themed components in `UI/StyledControls.swift` (such as `StyledSwitch`, `StyledToggleRow`, `StyledButton`, `StyledIconButton`, `StyledSelect`, `StyledTextField`, `StyledTextArea`, `StyledNumberField`, and `ShortcutRecorderField`) so controls stay visually and interactively consistent across the entire app.
- Avoid mixing raw SwiftUI/AppKit system controls (e.g., `.toggleStyle(.switch)`) where a themed Tide component already exists.
