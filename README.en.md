<p align="center">
  <img src="assets/readme/logo.svg" width="406" alt="Mecard: flashcard emblem and pixel wordmark">
</p>
<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>
<p align="center">
  <a href="pubspec.yaml"><img src="assets/readme/badges/flutter.svg" height="24" alt="Flutter 3.47"></a>
  <a href="third_party/py-fsrs/NOTICE.md"><img src="assets/readme/badges/fsrs6.svg" height="24" alt="Algorithm: FSRS-6"></a>
</p>
<p align="center">
  <a href="ARCHITECTURE.md"><img src="assets/readme/badges/platform.svg" height="24" alt="Platform: Android and Web"></a>
  <a href="LICENSE"><img src="assets/readme/badges/license.svg" height="24" alt="License: MIT"></a>
</p>
<p align="center"><strong>Turn notes into flashcards. Keep the review pace in your hands.</strong></p>

Mecard is an offline-first, open-source flashcard app built with Flutter and Drift/SQLite. Cards, media, and review history stay on your device by default: write cards in plain text, migrate from spreadsheets or Anki, or link a local Markdown/Obsidian folder. When you want multi-device sync, connect your own WebDAV directory.

The app UI and deep-dive docs are primarily in Simplified Chinese. This repository provides both Simplified Chinese and English READMEs, not a localized application interface.

[How it works](#how-it-works) · [Moving from Anki](#moving-from-anki) · [Quick start](#quick-start) · [Your first study session](#your-first-study-session) · [Algorithm and data boundaries](#algorithm-and-data-boundaries) · [Development and checks](#development-and-checks) · [Documentation](#documentation)

<picture>
  <source media="(max-width: 600px)" srcset="assets/readme/overview-mobile-en.svg">
  <img src="assets/readme/overview-en.svg" width="920" alt="Workflow diagram, not a screenshot: write and import → pick for plan → active recall → FSRS-6 review. Data stays local in SQLite with optional WebDAV sync and E2EE.">
</picture>

Write or import → add selected cards to your plan → recall and rate → FSRS-6 review loop.

This is a workflow diagram, not a product screenshot. Mecard does not dump newly imported cards into Today automatically: you decide which cards enter the plan and how many to take on.

## How it works

### Built around everyday study friction

- **Import five hundred cards without waking up to a wall of reviews.** New imports stay in your deck library until you add them in batches. Cards rated Vague or Forgot re-enter same-day relearning without distorting later intervals.
- **Edit your notes once instead of twice.** Link a local Markdown or Obsidian folder, edit the source files as usual, then re-read and confirm changes in a diff view while keeping FSRS history intact.
- **Switch from Anki without wiping out past work.** Importing `.apkg` / `.colpkg` replays valid review logs by study day to approximate initial memory state, and previews how many cards continue versus start as new.

### Existing capabilities

| What you want to do | What Mecard provides |
| --- | --- |
| Write cards across common formats | Q&A, grouped cloze, single/multi-choice, pair matching, typed spelling with character diff, image occlusion, LaTeX & chemistry formulas, highlighted code blocks, tables, audio/TTS, card links, and flags |
| Import existing notes or external decks | Plain-text splitting, `.xlsx` / `.csv` / `.tsv`, Markdown/Obsidian folder diff sync, Anki `.apkg` / `.colpkg`, `.mdeck` sharing packages, and built-in AI authoring prompts |
| Recall with minimal UI friction | Fixed Know / Vague / Forgot rating order (long-press Know for Familiar), floating scratchpad (`D`), multi-step undo (`Z` or swipe right), shortcuts & command palette (`Ctrl/Cmd+K`), liquid-glass UI, and haptics |
| Control FSRS-6 to match your load | Per-deck 70%–97% target retention, daily time budget & backlog phasing, pre-exam cramming, workload simulator (CMRR), and local 21-parameter fitting once 400+ reviews exist |
| Inspect retention and drill weak spots | Forgetting curve, 15-day load forecast, 30-day rating breakdown, durability, and streaks; isolated practice by favorites, hard cards, leeches, chapters, tags, or today's misses, plus timed quizzes |
| Manage libraries and export cleanly | Multiple Profiles (separate SQLite files), FTS5 full-text search, library health checks & orphan-media cleanup, duplicate merge; exports to `.mdeck`, `.apkg`, Markdown ZIP, printable HTML, and TXT |
| Reminders and multi-device sync | Android local daily notifications & home-screen widget (due count + 7/30-day heatmap); Backup v2 ZIP archives; WebDAV incremental sync, optional E2EE, and self-hosted APK updates |

Some OS integrations vary by platform (for instance, reminders and the home-screen widget are Android-only). See [Algorithm and data boundaries](#algorithm-and-data-boundaries) and [docs/VALIDATION.md](docs/VALIDATION.md) for limits.

### Card syntax

The editor preview, card view, and study screen share one parser. Full syntax is in [docs/IMPORT.md](docs/IMPORT.md) (Chinese).

```text
# Calculus · Fundamental Theorem
If F is an antiderivative of f, how is the definite integral computed?
---
$$\int_a^b f(x)\,dx=F(b)-F(a)$$
===CARD===
# Grouped cloze
Memory works through {{c1::right timing}} and {{c2::active recall}}.
===CARD===
Spell the English word meaning "lasting for a very short time":
{{type::ephemeral}}
```

### Statistics views

Statistics can be filtered globally or by deck. The three charts below are sample illustrations, not screenshots of a real account.

![Sample forgetting curve: yours vs. Ebbinghaus](assets/readme/charts/retention-curve-en.svg)

<details>
<summary>Show two more sample charts (15-day load · 30-day ratings)</summary>

![Sample 15-day learning load](assets/readme/charts/forecast-en.svg)

![Sample 30-day rating distribution](assets/readme/charts/cognition-en.svg)

</details>

## Moving from Anki

Importing `.apkg` or `.colpkg` brings in Q&A content, tags, subdecks (as chapters), images, audio, and TTS tags. Single cards with valid review logs replay their history by study day to approximate an initial FSRS-6 state.

Original Anki due dates, intervals, scheduler parameters, and suspended states are not copied over; everything is rescheduled under the target deck's FSRS-6 settings, and merged multi-cloze notes start as new. You can inspect continuation, new-card, and skipped counts before confirming. See [docs/ANKI-MIGRATION.md](docs/ANKI-MIGRATION.md) (Chinese).

## Quick start

Run these commands from the repository root. You need Flutter 3.47.7 and Dart `^3.13.5` (from [pubspec.yaml](pubspec.yaml) and [ci.yml](.github/workflows/ci.yml)); local Web preview also needs Node.js.

### 1. Clone and install dependencies

```sh
git clone https://github.com/coffe01-10/Mecard.git
cd Mecard
flutter pub get
```

If you already have a checkout, run `flutter pub get` inside it. No cloud account or API key is required.

### 2. Build Android APKs

```sh
flutter build apk --release --split-per-abi
```

On Windows paths with spaces or non-ASCII characters, use the helper script (creates a temporary directory junction):

```powershell
./tool/build_android.ps1
```

Most phones use `arm64-v8a`. Put your release keystore config in `android/key.properties` for signed builds; without it, release APKs remain unsigned rather than falling back to debug keys. To package split APKs with a `latest.json` feed for your own server or NAS, run `./tool/package_release.ps1` (see [docs/self_hosted_updates.md](docs/self_hosted_updates.md)).

The iOS app is built as an unsigned IPA by [ios-unsigned.yml](.github/workflows/ios-unsigned.yml). Pushing a tag that matches the `pubspec.yaml` version (for example `v1.0.25`) creates a GitHub Release with the IPA and its SHA-256 file, or appends them when that release already exists. Manual runs only produce build artifacts.

### 3. Local run and Web preview

Development server:

```sh
flutter run -d web-server --web-port 5127 --no-pub
```

Offline Web build and local preview server:

```sh
flutter build web --no-pub --no-web-resources-cdn
node tool/preview.mjs
```

- [Open wide-screen preview](http://127.0.0.1:5127)
- [Open phone-container preview](http://127.0.0.1:5127/phone)

## Your first study session

1. **Add your first cards.** First launch includes a short tutorial deck, or you can import samples from `examples/`, local notes, or an Anki deck.
2. **Pick cards for your plan.** Filter what you want to learn now in the deck and add those cards to your plan.
3. **Recall in Today.** Try to recall before revealing, then rate honestly as Know, Vague, or Forgot. Press `Z` or swipe right to undo.
4. **Drill weak spots separately.** Practice favorites, hard cards, leeches, specific chapters, or today's misses without touching long-term due dates.
5. **Adjust pacing and back up.** Tune daily caps from the 15-day load chart, then export a Backup v2 ZIP or connect your own WebDAV folder.

## Algorithm and data boundaries

Scheduling is adapted from [py-fsrs v6.3.0](third_party/py-fsrs/NOTICE.md) with 85% default target retention and a `4:00` default study-day cut-off. Same-day relearning, focused practice, timed quizzes, and Anki import logs do not count toward daily quotas or true retention. Changing deck parameters or moving a card's primary deck recomputes state from history.

Mecard runs fully offline by default, with no bundled cloud deck store and no preconfigured remote update feed.

- Local data lives in `mecard.sqlite` (`mecard_profile_<id>.sqlite` for extra Profiles). Full backups use Backup v2 ZIP archives; restoring compares summaries first and saves a local pre-restore snapshot.
- `.mdeck` sharing packages include cards and media only, with no review history, so they cannot replace full backups.
- WebDAV supports full snapshots and incremental merges, with a read-only diff preview and optional auto-sync on launch or session end. Passwords and E2EE passphrases live in the OS keystore on native platforms and in tab memory only on Web.
- E2EE is off by default and encrypts only files written after it is enabled. Lost passphrases cannot recover encrypted remote data, and the client refuses to silently downgrade ciphertext to plaintext. See [docs/WEBDAV.md](docs/WEBDAV.md) (Chinese).
- Local notifications and the home-screen widget are Android-only and use standard alarms, so battery savers or force-stopping the app can delay or clear them. TTS depends on system voices and is not yet available on native Linux (embedded audio still plays). WebDAV on Web is subject to browser CORS and mixed-content rules.

## Development and checks

Built with Flutter 3.47.7, Dart `^3.13.5`, Drift/SQLite, and liquid-glass components built on MIT-licensed `liquid_glass_widgets` plus original Flutter primitives. CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs static analysis and the test suite on `ubuntu-latest`.

| Command | Actual scope |
| --- | --- |
| `dart format lib test` | Format Dart sources and tests |
| `flutter analyze` | Run `flutter_lints` static analysis |
| `flutter test --no-pub` | Run unit, scheduling, import, sync, and widget tests |
| `flutter build web --no-pub --no-web-resources-cdn` | Build offline Web bundle for `node tool/preview.mjs` |
| `./tool/build_android.ps1` | Build split-ABI Android APKs (handles Windows spaced/non-ASCII paths) |

Automated checks do not cover physical-device notification channels, home-screen widgets, dynamic color, haptics, or system back gestures. Past checks and open device gaps are tracked in [docs/VALIDATION.md](docs/VALIDATION.md).

```text
lib/algorithms/  FSRS-6 scheduler, offline parameter fitter, workload simulator
lib/content/     Card syntax parser, image occlusion, Markdown/Obsidian sync, importers
lib/data/        SQLite/Drift, FTS5, Profiles, Backup v2, E2EE, keystores, WebDAV
lib/domain/      Decks, cards, study plans, queues, statistics models
lib/ui/          Screens, scratchpad, renderer, themes, liquid-glass UI (lib/ui/glass/)
android/         Android reminders, AppWidget, Keystore, APK installer bridge
web/             Web host, SQLite Wasm, Drift Worker
windows/ linux/  Desktop host projects and OS keystore bridges
test/            Algorithm, import, transaction, sync, and UI tests
tool/            Build, release packaging, Web preview, and chart scripts
docs/            Migration, syntax, study rules, WebDAV, reminders, and validation notes
```

See [AGENTS.md](AGENTS.md) for code style, shared glass-UI conventions, and commit checks.

## Documentation

The linked deep-dive documents are primarily in Simplified Chinese.

| What you want to know | Start here |
| --- | --- |
| Complete Anki migration steps, limits, and starter settings | [Moving from Anki](docs/ANKI-MIGRATION.md) |
| Card syntax, question types, Markdown sync, and import formats | [Card syntax & import](docs/IMPORT.md) |
| Rating rules, shortcuts, day cut-off, time budgets, and exams | [Study controls & daily pacing](docs/STUDY.md) |
| WebDAV incremental sync, E2EE, Backup v2 safety, and keystores | [WebDAV backup & sync](docs/WEBDAV.md) |
| Android local daily notifications and permission details | [Study reminders](docs/REMINDERS.md) |
| Hosting `latest.json` and split APKs on your own server or NAS | [Self-hosted updates](docs/self_hosted_updates.md) · [Update notes](docs/UPDATES.md) |
| Module boundaries, SQLite schema, glass pipeline, and FSRS-6 rules | [Architecture](ARCHITECTURE.md) |
| Automated checks, browser runs, and real-device acceptance gaps | [Validation log](docs/VALIDATION.md) |
| Coding style, shared glass motion rules, and dev conventions | [AGENTS.md](AGENTS.md) |
| Local-only promo video and production files (not distributed) | [Promo assets](docs/PROMO.md) |
| README artwork provenance and SVG regeneration | [README artwork notes](assets/readme/SOURCES.md) |

## License

Licensed under the [MIT License](LICENSE). Please preserve the copyright, license, and third-party notices when redistributing or modifying this project.

[MIT License](LICENSE) · [py-fsrs (MIT)](third_party/py-fsrs/NOTICE.md) · [liquid_glass_widgets (MIT)](third_party/liquid_glass_widgets/LICENSE) · [Third-Party Notices](third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES) · [Pixel font license](assets/readme/LICENSE.pixel-font.txt)
