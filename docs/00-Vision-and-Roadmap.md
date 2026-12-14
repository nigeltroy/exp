---
title: exp — Product Vision & Bottom-Up Roadmap
project: exp
tags: [exp, ios, roadmap, vision]
status: active
---

# exp — Life Experiences Recommendation Engine

> **Core Thesis:** Humans constantly encounter compelling potential experiences — passing a closed storefront on a walk, spotting a clothing brand on Instagram, hearing about a pop-up or gallery show, or seeing a restaurant online — when they don't have time to act in that moment. `exp` captures those fleeting signals from your existing life (photos, screenshots, calendar, and later social saves), extracts structured details with AI into a unified personal database, and resurfaces the right experience at the right **place**, **time**, or **search query**.

## Core User Scenarios

### Scenario 1 — Physical Storefront Walk-By (Camera Photo + EXIF GPS)
1. You walk past a cool furniture store while it's closed and snap a photo of the storefront.
2. `exp` ingests the photo (when **Camera Photos** is enabled in Settings), extracts EXIF GPS + timestamp + on-device Vision OCR, and runs multimodal AI + MapKit place enrichment.
3. The experience is saved to the central database as a **Furniture Store** in **Area A** with opening hours, map coordinates, source photo provenance, and keywords (`furniture`, `home`, `decor`, `area a`, store name).
4. Later:
   - When you approach or plan to be in Area A during open hours, `exp` surfaces a **dynamic proximity recommendation**.
   - Searching `"furniture"` or `"Area A"` surfaces the store on the map and in the bottom sheet.
   - Tapping the marker opens the rich location card with an **Add to Calendar** button.

### Scenario 2 — Online Discovery (Instagram Screenshot)
1. You see an Instagram ad/post from a clothing brand featuring a standout heavyweight boxy t-shirt and take a screenshot (Instagram API/sync comes in a later phase).
2. `exp` detects the screenshot (when **Screenshots** is enabled), runs Vision OCR + multimodal AI extraction, and stores the brand, category (`clothing`), highlighted item (`Heavyweight Boxy T-Shirt`), online shopping link, and searchable keywords (`clothing`, `tshirt`, `tee`, `<brand-name>`).
3. If the brand also has physical retail stores nearby (resolved via MapKit enrichment), those locations appear on your map and trigger proximity nudges when you pass by.
4. Otherwise, it lives in your **Online / Anytime** queue, slotted into free downtime and weekly roundups, and appears immediately when searching `"clothing"`, `"tshirt"`, or the brand name.

### Scenario 3 — Dated Events, Meetups & Schedule-Aware Day Planning
- Events, pop-ups, concerts, and already-planned calendar items live in the same database.
- **Daily Morning Reminders** notify you each morning about upcoming date-based experiences.
- **Weekly Roundup** summarizes upcoming dated events, nearby unlocked spots, and saved online finds.
- Recommendations account for your existing schedule so `exp` helps plan your day around what you already have booked.

## Privacy-First Ingestion Architecture

All ingestion sources are **explicitly opt-in and toggleable in Settings**:

| Source | Phase 1 Status | What It Reads |
|---|---|---|
| Camera Photos | Enabled (toggleable) | Recent camera photos (EXIF GPS, capture time, Vision OCR, optional AI vision) |
| Screenshots | Enabled (toggleable) | iOS Screenshots album (Vision OCR, optional AI vision) |
| Calendar | Enabled (toggleable) | Existing events via EventKit for schedule-aware slotting & "Add to Calendar" |
| Instagram Likes & Saves | Planned (Phase 2) | Placeholder toggle in Settings; Phase 1 uses screenshots |

## Granular Bottom-Up Roadmap (GitHub Tickets)

Every ticket is delivered bottom-up as a single PR linked via `Closes #<id>` and verified by macOS Xcode CI before merging to `main`.

### Milestone 1: Foundation & CI
- **#1** UX Research, Architecture Spec & Obsidian-Ready Project Docs (`docs/`)
- **#2** Native iOS App Scaffold (`ExpApp` + `ExpCore` SwiftPM + XcodeGen), SwiftLint & macOS GitHub Actions CI/Signing Pipeline

### Milestone 2: Core Database & Intelligence (`ExpCore`)
- **#3** Core Domain Models & Central Experience Database Layer (`ExperienceRepository` + SwiftData + InMemory Mock)
- **#4** Keyword Indexing, Normalization & Multi-Facet Search Engine
- **#5** Photo Ingestion Pipeline (Privacy Gating, EXIF GPS & Apple Vision OCR + Mocks)
- **#6** AI Experience Extraction & Place Enrichment Engine (Gemini/OpenAI + Heuristic Fallback + MapKit)
- **#7** Context-Aware Recommendation Engine & Reminder Planner (Proximity, Morning Digest, Weekly Roundup, Online Slotting)

### Milestone 3: Map-First iOS App & Reminders (`ExpApp`)
- **#8** Design System & Map-First Primary Experience (Corner / Apple Maps UX)
- **#9** Location Detail Sheet, EventKit Calendar Actions & Photo Import Preview
- **#10** Privacy Settings, Live CoreLocation/UserNotifications, Weekly Roundup & E2E Simulator Test Suite

## Related Notes
- [[01-UX-Research-and-Design-System]]
- [[02-Architecture-and-Data-Model]]
- [[03-CI-CD-and-Signing]]
