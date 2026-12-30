# Contributing

Bug reports, ideas and pull requests are welcome. For a larger change, please open an issue first so we can agree on the approach.

## Making a change

1. Fork the repository and create a branch.
2. Make your change, then run `./build.sh`. It should finish with no warnings.
3. Try it on a real MacBook, and check that your keyboard's brightness and auto-brightness come back after you stop the light and after you quit.
4. Open a pull request that says what changed and which Mac and macOS version you tested on.

## Adding a light mode

1. Write a type that conforms to `LightSource` (see `Sources/Patterns.swift`). `frame(_:)` returns a level from 0 to 1, or `.released` to leave the keyboard alone.
2. Release every monitor, tap and timer in `stop()`.
3. Add a case to `LightMode` in `Sources/LightMode.swift`, and list it in `patterns` or `reactive`.
4. Create it in `makeSource(for:)` in `keys.swift`, and give it a name in `Sources/Intents.swift`.

Only `BlinkController` should touch the backlight, because it is what saves and restores the user's settings.

## Guidelines

- No third-party dependencies.
- Keep patterns at or below three flashes a second by default. `flashesPerSecond` drives the warning in the panel, so keep it accurate.
