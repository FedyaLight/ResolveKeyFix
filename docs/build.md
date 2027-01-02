# Building and Packaging ResolveKeyFix

## Prerequisites

- macOS 15+ on Apple Silicon (`arm64`)
- Xcode Command Line Tools (`clang`, `strip`, `codesign`)
- [Blood 0.0.30+](https://blood-lang.org/) (`~/.blood/bin/blood`)

## Development Checks

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
blood lint
```

## Build `.app` Bundle

```sh
# Build into build/ResolveKeyFix.app (signed with local Apple Development identity if available, else ad-hoc)
./scripts/build_app.sh

# Build and install into /Applications/ResolveKeyFix.app
./scripts/build_app.sh --install

# Ad-hoc signed build for public distribution
./scripts/build_app.sh --distribution
```

## Background Service

Opening `/Applications/ResolveKeyFix.app` shows the Settings & Diagnostics UI. Click **Start in Background** to install and bootstrap `~/Library/LaunchAgents/com.fedaefimov.ResolveKeyFix.plist`. Closing the window exits the UI process completely (`0 MB`) while `ResolveKeyFix --daemon` stays running in the background (~5.5 MB physical footprint, 0% idle CPU).
