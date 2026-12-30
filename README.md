# Zettelwerk

Offline-first, Apple-Notes-inspired note-taking app for **Android, macOS, and Windows** (Flutter) with a lightweight **self-hosted multi-user Docker sync backend** for your NAS and a **Raycast extension** (macOS & Windows).

## Features

- **Rich Block Editor (Apple Notes feel):**
  - Headings (H1–H3), bold, italic, underline, strikethrough, highlight, inline code, quotes
  - **Nested bullet & numbered lists** (Tab / Shift+Tab on desktop, indent toolbar buttons on mobile)
  - **Interactive ToDo checklists** (with one-tap „Sort completed to bottom“ & „Clear completed“)
  - **Simple tables** (add/remove rows & columns, inline cell editing)
  - **Images** (pick from gallery/files, automatic WebP compression on server, local offline cache)
  - **Clickable links** (insert & open directly)
- **Multi-User Accounts & Collaboration:**
  - Dedicated user accounts (each user keeps their own private folders and notes)
  - Share entire **folders** (e.g. *„Gemeinsam“*) or **individual notes** with read or write permissions
  - **Offline-first** local SQLite database (WAL + FTS5) with **delta sync + WebSocket live updates**
- **Organization:**
  - Folders, pinning, tags (`#tag`), instant full-text search (offline), trash with restore
  - Responsive 3-column layout on macOS/Windows/Tablets, clean mobile layout on Android
  - Light, Dark & System themes
- **Automation & Raycast (macOS & Windows):**
  - Local SQLite FTS5 database in standard OS App Support path
  - Custom URL scheme: `zettelwerk://note/<id>` & `zettelwerk://new?title=...&body=...`
  - Ready-to-use Raycast extension in [`raycast/`](raycast/)

## Project Structure

- [`app/`](app/) — Flutter client for Android, macOS, and Windows
- [`server/`](server/) — Multi-user Node.js/TypeScript sync backend (Fastify, SQLite, WebSockets, Sharp WebP) + Dockerfile
- [`raycast/`](raycast/) — Raycast extension for macOS & Windows (offline FTS5 search + Quick Note)
- [`.github/workflows/release.yml`](.github/workflows/release.yml) — Automated builds for Android APK, macOS DMG, Windows ZIP & Docker image

## Self-Hosting the Sync Server (Docker / Unraid)

```bash
cd server
# Generate a strong JWT secret (min. 32 chars)
echo "JWT_SECRET=$(openssl rand -hex 32)" > .env
echo "ALLOW_REGISTRATION=true" >> .env
docker compose up -d
```

1. Register your own account (first user becomes `admin`) and your partner's account in the Zettelwerk app.
2. Optionally set `ALLOW_REGISTRATION=false` in `.env` and restart the container so no further public signups are possible.
3. Back up the single mounted `/data` volume (`zettelwerk.db` + `media/`).

## Obtainium Auto-Updates (Android)

Add `https://github.com/sotsoguk/zettelwerk` in **Obtainium**:

| Target | Release Asset Filename | Obtainium Regex |
| :--- | :--- | :--- |
| **Android** | `zettelwerk-android-v<version>.apk` | `zettelwerk-android-.*\.apk` |
| **macOS** | `zettelwerk-macos-v<version>.dmg` | Native macOS Installer |
| **Windows** | `zettelwerk-windows-x64-v<version>.zip` | Portable Windows Bundle |

## Raycast Extension (macOS & Windows)

```bash
cd raycast
npm install
npm run dev
```

Commands:
- **Search Notes:** Full-text searches your local `zettelwerk.db` via FTS5 (even offline / when Zettelwerk is closed) and opens notes via `zettelwerk://note/<id>`.
- **Quick Note:** Creates a new note via `zettelwerk://new`.
