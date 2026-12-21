<p align="center">
  <img src="assets/logo/wordmark.svg" width="192" alt="Mecard">
</p>

<p align="center">
  <strong>Offline-First Open-Source Flashcards · FSRS-6 Scheduling · Liquid Glass UI</strong>
</p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="README.en.md">English</a> ·
  <a href="#features">Features</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#documentation">Docs</a> ·
  <a href="#license">License</a>
</p>

<p align="center">
  <img src="assets/badges/flutter.svg" height="24" alt="Flutter 3.47">&nbsp;&nbsp;<img src="assets/badges/platform.svg" height="24" alt="Platform: Android · Web">&nbsp;&nbsp;<img src="assets/badges/license.svg" height="24" alt="License: GPL-3.0">
</p>

<br>

**Mecard** is an offline-first, open-source flashcard app running entirely on your device. Create cards from text, Markdown / Obsidian notes, spreadsheets, or Anki decks, and let **FSRS-6** schedule daily reviews—so you stay focused on active recall.

<p align="center">
  <img src="assets/design-en.svg" width="100%" alt="App overview: complete flow from import to FSRS-6 review">
</p>

> [!TIP]
> **Moving from Anki?** Import `.apkg` / `.colpkg` decks with Q&A, tags, and media intact, and rebuild memory states from valid review logs. 👉 [Read “Moving from Anki” Guide (Chinese)](docs/ANKI-MIGRATION.md)

---

## Features

- **Flexible Authoring & Note Sync**: Q&A, grouped cloze, multiple-choice, matching, type-in spelling, image occlusion, LaTeX, and code blocks; lossless Markdown / Obsidian folder sync and no-code AI prompt templates.
- **Controllable FSRS-6 Engine**: Powered by [py-fsrs v6.3.0](third_party/py-fsrs/NOTICE.md) with per-deck target retention (70%–97%) and offline 21-parameter optimization; daily time budgets, backlog recovery, pre-exam cramming, and isolated practice.
- **Focused Recall Flow**: Clear **Know · Vague · Forgot** rating order, floating scratchpad, desktop/web shortcuts, multi-step undo, plus Android local reminders and home widgets.
- **Liquid Glass Interface**: Switchable classic and modern liquid glass styles, light / dark / pure-black & dynamic themes, subtle global haptics, and reduced-motion support.
- **Local-First & WebDAV Sync**: Offline SQLite storage, multiple profiles, and Backup v2 archives; serverless WebDAV incremental sync with optional end-to-end encryption (E2EE) and OS keystore protection.
- **Zero-Noise Offline Design**: No ads, no bundled cloud deck store, and zero unsolicited network requests; optional self-hosted update feed with integrity checks.

---

## Insights

Track your forgetting curve, upcoming review workload, and rating distribution globally or per deck, aligned with your custom study-day cut-off.

<p align="center">
  <img src="assets/charts/retention-curve-en.svg" width="100%" alt="Forgetting curve: yours vs Ebbinghaus">
</p>

<details>
<summary>More statistics views (15-day workload forecast · 30-day rating breakdown)</summary>

<p align="center">
  <img src="assets/charts/forecast-en.svg" width="100%" alt="Learning load: next 15 days">
</p>

<p align="center">
  <img src="assets/charts/cognition-en.svg" width="100%" alt="Cognition: ratings last 30 days">
</p>

</details>

---

## Quick Start

**Workflow**: Import cards (Text / Markdown / Spreadsheet / Anki / `.mdeck`) → **Add to Plan** → Review in **Today** → Export Backup v2 ZIP or sync via WebDAV.

**Build Android APK** (on Windows with non-ASCII paths, run `./tool/build_android.ps1`):

```sh
flutter pub get
flutter build apk --release --split-per-abi
```

**Local Web Preview** (includes `/phone` mobile frame):

```sh
flutter build web --no-pub --no-web-resources-cdn
node tool/preview.mjs
```

---

## Documentation

| Guide | Topics |
| --- | --- |
| [Moving from Anki](docs/ANKI-MIGRATION.md) | `.apkg` export, migration boundaries, review continuation & starter tips *(zh)* |
| [Card Syntax & Import](docs/IMPORT.md) | Full syntax reference, Markdown/Obsidian sync, spreadsheets, AI & audio *(zh)* |
| [Study & Daily Planning](docs/STUDY.md) | Ratings, shortcuts, day cut-off, time budgets, cramming & metrics *(zh)* |
| [WebDAV Sync & E2EE](docs/WEBDAV.md) | Incremental merge sync, E2EE encryption, Backup v2 & keystores *(zh)* |
| [Study Reminders](docs/REMINDERS.md) | Android local notifications & due-count rules *(zh)* |
| [Self-Hosted Updates](docs/self_hosted_updates.md) | Hosting `latest.json` and split APKs on your own server / NAS *(zh)* |
| [Architecture](ARCHITECTURE.md) | Project layout, SQLite schema, liquid-glass UI & FSRS-6 invariants *(zh)* |

---

## License

**Mecard is licensed as a whole under [GNU General Public License v3.0 (GPL-3.0)](LICENSE).** Any distribution of source code, binaries (including APKs), or modifications must comply with GPL-3.0 and preserve all copyright, license, and modification notices.

[GPL-3.0 License](LICENSE) · [GPL-3.0 Upstream Notices](third_party/GPL-3.0/NOTICE.md) · [py-fsrs Notice (MIT)](third_party/py-fsrs/NOTICE.md) · [liquid_glass_widgets License (MIT)](third_party/liquid_glass_widgets/LICENSE) · [liquid_glass_widgets Third-Party Notices](third_party/liquid_glass_widgets/THIRD_PARTY_NOTICES)
