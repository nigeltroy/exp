---
title: exp — Bottom-Up Architecture & Data Model
project: exp
tags: [exp, architecture, swift, swiftui, swiftdata, ios]
status: active
---

# Bottom-Up Architecture & Data Model

## 1. Layered Modular Design

`exp` is built strictly **bottom-up** with clean dependency inversion so every layer is unit-testable with mock sources (no flaky network, camera roll, or GPS dependencies in tests):

```
┌──────────────────────────────────────────────────────────┐
│                 ExpApp (Native SwiftUI)                  │
│  MapView · DetailSheet · ImportPreview · Roundup · Prefs │
├──────────────────────────────────────────────────────────┤
│              ExpApp Platform Adapters                    │
│  SwiftDataStore · PhotosLibrary · VisionOCR · MapKit     │
│  EventKit · CoreLocation · UNUserNotification · Keychain │
├──────────────────────────────────────────────────────────┤
│              ExpCore (Pure Swift Package)                │
│  ┌────────────────────┐  ┌────────────────────────────┐  │
│  │ Recommendation &   │  │ AI Extraction & Enrichment │  │
│  │ Reminder Planners  │  │ (LLM Protocol + Heuristic) │  │
│  ├────────────────────┤  ├────────────────────────────┤  │
│  │ Keyword Search     │  │ Photo Ingestion Pipeline   │  │
│  │ Engine             │  │ (Privacy + EXIF + OCR)     │  │
│  └────────────────────┴──┴────────────────────────────┘  │
│  ┌────────────────────────────────────────────────────┐  │
│  │ Core Domain Models & ExperienceRepository Protocol │  │
│  └────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────┘
```

### Why `ExpCore` as a Local Swift Package?
- Enforces strict separation between pure business logic and Apple UI/hardware frameworks.
- Every external boundary (`ExperienceRepository`, `PhotoAssetSource`, `OCRTextRecognizer`, `ExperienceExtractor`, `PlaceEnricher`, `CalendarService`, `ProximityMonitor`, `NotificationScheduler`, `Clock`) is a clean Swift protocol.
- Deterministic mock implementations make Example 1 (furniture storefront photo) and Example 2 (Instagram clothing screenshot) 100% reproducible in CI.

---

## 2. Central Unified Database Schema (`Experience`)

Everything in `exp` reads from and writes to one unified database of `Experience` records:

```swift
Experience
├── id: UUID
├── title: String                      // e.g. "Nordic Oak Furniture" or "Heavyweight Boxy Tee — Studio K"
├── brandOrVenueName: String?          // e.g. "Studio K"
├── summary: String                    // Human-readable summary of what this offers
├── category: ExperienceCategory       // .shopping, .fashion, .foodAndDrink, .event, .meetup, .online, ...
├── kind: ExperienceKind               // .physicalPlace, .datedEvent, .onlineItem, .plannedEvent
├── status: ExperienceStatus           // .saved, .scheduled, .completed, .snoozed, .archived
├── location: ExperienceLocation?      // Optional (nil for online-only experiences)
│   ├── coordinate: GeoCoordinate      // latitude, longitude
│   ├── address: String?
│   ├── neighborhood: String?          // e.g. "Area A", "SoHo", "Kitsilano"
│   ├── city: String?
│   └── mapItemIdentifier: String?
├── openingHours: OpeningHours?        // Weekly open intervals + timezone + display text
├── occurrences: [ScheduledOccurrence] // Potential or confirmed dated windows (events, pop-ups, booked plans)
├── highlightedItems: [HighlightedItem]// e.g. "Heavyweight Boxy T-Shirt ($65)" from an IG post
├── keywords: [String]                 // Normalized searchable terms: category, brand, neighborhood, items
├── websiteURL: URL?                   // Online shop / event link
├── provenance: SourceProvenance       // Source type, local asset ID, capturedAt, extractedAt, raw OCR snippet
├── createdAt: Date
└── updatedAt: Date
```

### Persistence Strategy
- **Production (`ExpApp`):** `SwiftDataExperienceRepository` backed by iOS 18 `SwiftData` (`@Model` persistence entity mapped cleanly to/from `ExpCore.Experience` value types so SwiftUI & concurrency stay `Sendable`-safe).
- **Tests & Previews (`ExpCore`):** `InMemoryExperienceRepository` actor for instantaneous, deterministic tests and SwiftUI previews.

---

## 3. Photo Processing & AI Extraction Pipeline

```
[Privacy Gate Check]
       │ (Camera Photos / Screenshots toggle)
       ▼
[PhotoAssetSource] ──► Skip already-ingested asset IDs
       │
       ▼
[On-Device Signal Extraction]
  • ImageIO EXIF GPS + Capture Date
  • Apple Vision VNRecognizeTextRequest (OCR)
  • Screenshot vs Camera Photo classifier
       │
       ▼
[ExperienceExtractor (Protocol)]
  • Primary: MultimodalLLMExtractor (Gemini / OpenAI via Keychain API key)
  • Fallback: HeuristicFallbackExtractor (zero-key offline mode)
       │
       ▼
[PlaceEnricher (Protocol)]
  • MapKit MKLocalSearch / Reverse Geocoding
  • Resolves address, neighborhood, hours, or nearby brand storefront
       │
       ▼
[Extraction Preview Card] ──► User confirms/edits ──► [ExperienceRepository]
```

## 4. Reminders & Recommendation Rules

1. **Daily Morning Digest (Date-Based):** Runs at the user's configured morning time (default `08:30`) summarizing dated experiences occurring today or within the next 3 days, plus any conflicting/adjacent calendar events.
2. **Dynamic Location Proximity (Geofencing):** Ranks nearby uncompleted physical experiences by distance + open-now compatibility and registers the top `<= 18` regions with CoreLocation (safely reserving slots under iOS's hard 20-region per-app cap).
3. **Weekly Roundup:** Generates a curated digest of next week's dated events, top nearby unlocked spots, and saved online items ready for downtime.

## Related Notes
- [[00-Vision-and-Roadmap]]
- [[01-UX-Research-and-Design-System]]
- [[03-CI-CD-and-Signing]]
