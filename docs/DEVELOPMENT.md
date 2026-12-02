# Development workflow

Follow the [quick start](../README.md#quick-start) for the native toolchain. Use Node.js for the optional Pi adapter check; there is no npm install step. Run development commands from the repository root.

- Read the affected contract in [architecture](ARCHITECTURE.md) before changing behavior. Keep the diff scoped; preserve unrelated local changes and update the documentation that owns any changed behavior or command.
- Give each README and guide one purpose. Document a fact in its owning guide and link to it from the entry point; do not copy it to other READMEs or introduce intermediate indexes.
- Follow the existing Swift, JavaScript, and POSIX shell patterns. Keep the app dependency-free unless a change explicitly justifies a new dependency.
- Use fakes for development checks. Do not start or stop real Herdr, modify its terminal state, install a real LaunchAgent, or restart a running overlay just to validate a change. Treat live verification as a separate, explicit step.
- Start with the narrowest applicable check in the [test matrix](TESTING.md). Report what ran, what passed or failed, and what was not verified. Do not commit unrelated changes or push without an explicit request.

The [README](../README.md) has the release build and launch commands. For mascot assets, follow [the source art and regeneration guide](../Art/dog/README.md).
