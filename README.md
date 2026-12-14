# exp

**`exp`** is a native iOS life experiences recommendation engine. Capture fleeting moments of inspiration — passing a closed storefront on a walk, screenshotting a clothing brand on Instagram, or saving upcoming events — and let `exp` extract structured details into one unified map-first database that surfaces the right experience when you're nearby, planning your day, or searching by keyword.

## Documentation (Obsidian-Ready)
All project notes, UX research, architecture specs, and CI/signing guides live under [`docs/`](docs/):
- [Product Vision & Bottom-Up Roadmap](docs/00-Vision-and-Roadmap.md)
- [Deep iOS Map UX Research & Design System](docs/01-UX-Research-and-Design-System.md)
- [Bottom-Up Architecture & Data Model](docs/02-Architecture-and-Data-Model.md)
- [CI/CD Pipeline & iOS Code Signing](docs/03-CI-CD-and-Signing.md)

## Quick Start (macOS + Xcode)
```bash
brew install xcodegen swiftlint
xcodegen generate
open Exp.xcodeproj
```

## Development Workflow
Every feature is tracked as a granular [GitHub Issue](https://github.com/nigeltroy/exp/issues) and delivered bottom-up via a single Pull Request verified by macOS Xcode CI before merging to `main`.
