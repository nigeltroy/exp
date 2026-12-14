---
title: exp — Deep iOS Map UX Research & Design System
project: exp
tags: [exp, ux, ios, mobbin, corner, apple-maps, design-system]
status: active
---

# Deep iOS Map UX Research & Design System

## 1. Benchmark Study (Mobbin iOS Patterns, Corner Maps, Apple Maps, Google Maps)

We synthesized best practices across leading map-first iOS apps cataloged on Mobbin and Apple Human Interface Guidelines (HIG):

### Key Takeaways from **Corner Maps** (Mobbin iOS Teardown)
- **Retrieval beats storage:** Modern personal curation apps (Corner, Places, Curater, Alta) succeed or fail on *how fast you retrieve saved items*, not just how pretty saving looks. A first-class **search + filter bar** is mandatory on the main map canvas.
- **Tactile personal scrapbook feel:** Pins should feel personal and expressive (category color + recognizable icon + subtle badges), turning the map into *your* curated city rather than generic enterprise GIS markers.
- **Gap we explicitly improve over Corner:** Corner's import flow runs blindly in the background ("we'll ping you when done") with **no preview of recognized places** before committing, leaving half-matched entries for users to clean up later. In `exp`, every photo/screenshot import displays an **Extraction Preview & Edit Card** showing provenance, extracted title, location, hours, highlighted item, and keywords before saving.
- **Privacy & organization:** Corner users frequently request private-by-default lists, custom tags/keywords, and richer filtering by distance, hours, and category. `exp` is local-first and private-by-default with keyword search built into the core schema.

### Key Takeaways from **Apple Maps** & **Google Maps** (iOS)
- **Full-bleed map canvas:** The map is always alive edge-to-edge behind translucent iOS materials (`ultraThinMaterial` / `regularMaterial`). No heavy opaque navigation bars blocking geography.
- **Non-modal multi-detent bottom sheet:** Signature Apple Maps pattern — persistent draggable sheet with 3 detents (`peek`, `medium`, `large`) using `.presentationDetents` + `.presentationBackgroundInteraction(.enabled(upThrough: .medium))` so users can pan/zoom/tap pins while the list stays reachable.
- **Thumb-zone ergonomics:** Floating quick actions, filter pills, and sheet controls stay reachable without awkward top-corner stretches.
- **Pin selection choreography:** Tapping a marker triggers light haptic feedback (`UIImpactFeedbackGenerator` / `.sensoryFeedback(.selection)`), scales the pin smoothly with a spring animation, centers the camera slightly offset above the detail sheet, and swaps into a focused **Location Detail Card**.
- **Progressive disclosure on detail cards:**
  1. Immediate glanceable header: Name, category pill, neighborhood, distance, Open/Closed badge.
  2. Primary action row: **Add to Calendar** (prominent), **Directions**, **Visit Link / Shop**, **Done**.
  3. Experience specifics: Upcoming dates/events at this location, highlighted items (e.g., t-shirt from IG post), opening hours, source photo provenance.
  4. Tappable keyword chips that jump directly into filtered search.

### Handling Non-Location (Online) Experiences Without Map Clutter
Online experiences (like a saved clothing brand without a local storefront) don't belong as fake pins in the ocean. Instead:
- The bottom sheet features a crisp **Lens Bar**: `Nearby` (synced with map), `Upcoming` (dated events & morning digest), and `Online` (shopping / anytime queue).
- Searching any keyword (e.g., `"tshirt"` or `"furniture"`) searches the **entire unified database** across both physical and online experiences, framing map pins for physical matches while listing online matches cleanly in the sheet.
- If an online brand *does* have a nearby physical store resolved by MapKit, it gets **both** a map pin and its online shopping link!

---

## 2. Visual Design System (`ExpDesignSystem`)

### Color Palette (Dynamic Light & Dark Mode)
Designed for high legibility over both Apple Maps Standard light and muted dark map tiles:

| Token | Light Mode | Dark Mode | Usage |
|---|---|---|---|
| `inkPrimary` | `#121417` | `#F5F7FA` | Primary titles, pin labels |
| `inkSecondary` | `#555E6B` | `#9BA4B4` | Subtitles, neighborhoods, metadata |
| `surfaceGlass` | `.regularMaterial` | `.regularMaterial` | Floating pills, search bar, map controls |
| `accentBrand` | `#FF5A36` (Warm Terracotta) | `#FF6E4E` | Primary CTA, active lens, selected state |
| `statusOpen` | `#16A34A` | `#22C55E` | "Open now" badge |
| `statusClosed` | `#DC2626` | `#F87171` | "Closed" badge |
| `badgeUpcoming` | `#7C3AED` | `#A78BFA` | Dated event indicator & morning digest |

### Category Pin Palette & SF Symbols
| Category | SF Symbol | Pin Accent |
|---|---|---|
| `shopping` / Furniture / Retail | `bag.fill` | `#E67E22` (Warm Amber) |
| `fashion` / Clothing / Brand | `tshirt.fill` | `#EC4899` (Rose) |
| `foodAndDrink` | `fork.knife` | `#EF4444` (Coral Red) |
| `event` / Pop-up / Concert | `sparkles` | `#8B5CF6` (Violet) |
| `culture` / Museum / Gallery | `building.columns.fill` | `#0EA5E9` (Sky Blue) |
| `outdoors` / Park / Activity | `leaf.fill` | `#10B981` (Emerald) |
| `meetup` / Social | `person.2.fill` | `#F59E0B` (Gold) |
| `online` / Digital / Shop | `globe` | `#6366F1` (Indigo) |
| `other` | `mappin` | `#64748B` (Slate) |

### Typography (Dynamic Type Compliant)
- Uses Apple's SF Pro / SF Rounded display hierarchy (`.rounded` design for numeric counters, distance badges, and friendly Corner-inspired category pills; default SF Pro for body legibility).
- Respects iOS Dynamic Type scaling throughout; zero hardcoded cramped heights that truncate accessibility text.

### Motion & Haptics
- **Marker tap:** Spring (`response: 0.32, dampingFraction: 0.72`) + `.selection` haptic.
- **Filter chip toggle:** Snappy spring + `.impact(flexibility: .soft)` haptic.
- **Save extracted experience / Add to Calendar:** `.success` notification haptic + subtle confirmation toast.

### Accessibility Checklist
- Minimum `44×44 pt` hit targets for all floating buttons, map pins, and action icons.
- VoiceOver labels on every map annotation (announcing title, category, neighborhood, and open/upcoming status).
- High-contrast badges with text + icon (never color-only status).

## Related Notes
- [[00-Vision-and-Roadmap]]
- [[02-Architecture-and-Data-Model]]
