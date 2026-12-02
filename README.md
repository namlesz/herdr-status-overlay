# Herdr Status Overlay

A native macOS floating panel that shows local and remote Herdr agents in one place. It observes an already-running Herdr core; it does not manage core or agent lifecycles.

## Quick start

Requires macOS 13+, Swift Command Line Tools, and Herdr core and GUI. The native app has no third-party package dependencies.

```sh
swift build -c release
bin/open-overlay
```

## Guides

- [Launch, configuration, local state and login autostart](docs/LAUNCH.md)
- [Panel behavior, completion indicators and Auto-hide](docs/PANEL.md)
- [Optional Pi background-job reporting](docs/PI.md)
- [Architecture and runtime contracts](docs/ARCHITECTURE.md)
- [Development workflow](docs/DEVELOPMENT.md) and [test selection](docs/TESTING.md)
- [Mascot art and asset regeneration](Art/dog/README.md)
