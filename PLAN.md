# Simple Sync + Simple Browser fürs iPhone – Plan

Stand: 13.12.2026. Status: **pausiert** – Michi braucht keine Handy-App. Der Code wurde nie gebaut (GitHub Actions wegen Abrechnungssperre blockiert; `codemagic.yaml` liegt bereit). Simple Sync bleibt im PC-Browser für PC ↔ PC; das Format ist unverändert, die App könnte später wieder anknüpfen.

Kurzfassung für Michi steht ganz unten („In einfachen Worten“).

---

## 1. Ziele und Grenzen des Umfangs

Abgeglichen werden zwischen PC-Browser und iPhone-App:

| Was | Wie | Konflikt |
|---|---|---|
| Lesezeichen (= Startseiten-Kacheln) | ein Eintrag pro Lesezeichen | neuester gewinnt, Löschen = Grabstein |
| Einstellungen (Look, Hell/Dunkel, Suche, Werbeblocker an/aus, Suchvorschläge, Lesezeichen-Ort, Startseiten-Vorlage) | ein Eintrag pro Einstellung | neuester gewinnt |
| Werbeblocker-Ausnahmen pro Seite | ein Eintrag pro Seite | neuester gewinnt |
| Verlauf (letzte 90 Tage, höchstens 5000 Besuche) | ein Eintrag pro Tag | zusammenführen (nichts geht verloren) |
| Offene Tabs | ein Eintrag pro Gerät | nur das eigene Gerät schreibt |

**Nicht** abgeglichen: Passwörter, Cookies/Logins, Chrome-Erweiterungen, Downloads,
Gaming-Modus, „Beim Start“, Update-Prüfung, Widgets-Inhalte (Börse/Musik bleiben PC).

## 2. Login – ohne Konten

Supabase-Logins scheiden aus: Der Trigger `handle_new_user` in Simple Upload legt für
**jeden** neuen `auth.users`-Eintrag ein „wartet auf Freigabe“-Profil an. Sync-Konten
würden dort auftauchen. Darum:

- Der PC erzeugt einen zufälligen **Sync-Schlüssel**: 25 Zeichen Crockford-Base32
  (125 Bit), angezeigt als `K7Q2M-9XHRA-...` plus QR-Code.
- Das iPhone übernimmt ihn per QR-Code (iPhone-Kamera öffnet `simplebrowser://sync?k=…`)
  oder per Abtippen.
- Kein selbst gewähltes Passwort: Ausgedachte Passwörter lassen sich erraten, und ein
  Angreifer mit Serverzugriff könnte offline raten. 125 Zufallsbits nicht.
- Aus dem Schlüssel wird alles abgeleitet (siehe 3). Der Server kennt nur eine
  zufällige Raum-ID und einen Hash des Zugangs-Tokens.
- Der Schlüssel liegt auf dem PC mit Windows-DPAPI verschlüsselt, auf dem iPhone in
  der Keychain. Michi soll ihn zusätzlich aufschreiben oder fotografieren.

## 3. Verschlüsselung

```
seed     = PBKDF2-SHA256(passphrase = normalisierter Schlüssel, salt = "simple-sync/v1", 600 000 Runden, 32 Byte)
space_id = hex(HKDF-SHA256(seed, info "space", 16 Byte))      -> öffentliche Raum-ID
token    = HKDF-SHA256(seed, info "token", 32 Byte)           -> Zugang (Server speichert nur SHA-256 davon)
enc_key  = HKDF-SHA256(seed, info "enc",   32 Byte)           -> AES-256-GCM
id_key   = HKDF-SHA256(seed, info "id",    32 Byte)           -> HMAC für Eintrags-IDs
```

- Eintrags-ID = `hex(HMAC-SHA256(id_key, kind + "\0" + natürlicher Schlüssel))`,
  z. B. `bm\0https://…`. Der Server sieht keine URLs, keine Art des Eintrags.
- Inhalt = JSON `{v:1, kind, key, clock, dev, del, data}`, aufgefüllt auf Vielfache von
  256 Byte (verrät keine URL-Längen), dann AES-256-GCM mit 12 Byte Zufalls-Nonce.
  AAD = `space_id + "/" + item_id` (der Server kann Einträge nicht vertauschen).
- Gespeichert wird `nonce || chiffrat` (bytea).
- Der Server sieht: Raum-ID, Anzahl und Größe der Einträge, Zeitpunkte, IP-Adressen.
  Er sieht nicht: Adressen, Titel, Einstellungen, Tabs.
- Gemeinsame **Testvektoren** (JSON-Datei, vom Rust-Test erzeugt, vom Swift-Test
  geprüft) stellen sicher, dass PC und iPhone bitgenau gleich ver- und entschlüsseln.

## 4. Konfliktregeln

- `clock` = Hybrid-Uhr: `max(jetzt_ms, letzte + 1)`, 64 Bit. Klartext-Spalte, damit der
  Server ältere Schreibvorgänge ablehnen kann (verrät nur den Zeitpunkt, den der
  Server ohnehin kennt).
- Ablauf jeder Runde: **holen → lokal zusammenführen → senden**. Lehnt der Server einen
  Eintrag als veraltet ab (jemand war schneller), wird neu geholt und erneut versucht.
- Lesezeichen, Einstellungen, Ausnahmen: der Eintrag mit der höheren `clock` gewinnt
  (bei Gleichstand die höhere Geräte-ID).
- Verlauf: Tages-Eintrag = Menge von Besuchen (`url`, `title`, `t`); zusammenführen =
  Vereinigung, nie Verlust. „Verlauf löschen“ schreibt einen Marker „gelöscht bis T“;
  alle Geräte werfen ältere Besuche weg. Löschen gilt also auf allen Geräten.
- Tabs: Eintrag `tabs\0<geräte-id>` mit Gerätename, Tab-Liste, aktivem Tab, Zeit. Nur
  das eigene Gerät schreibt. Älter als 14 Tage = ausgeblendet.
- Grabsteine (gelöschte Lesezeichen) bleiben liegen (wenige Byte), damit ein lange
  offline gewesenes Gerät nichts wiederbelebt.

Wann gesynct wird: beim Start, wenn das Fenster bzw. die App in den Vordergrund kommt,
5 s nach einer lokalen Änderung, und alle 2 Minuten, solange offen. Kein Realtime
nötig (spart Free-Kontingent). Sync ist **aus**, bis Michi ihn einschaltet.

## 5. Supabase-Schema (Projekt simple-upload, nur per Migration)

```sql
create table public.sync_spaces (
  id          text primary key check (id ~ '^[0-9a-f]{32}$'),
  token_hash  bytea not null,            -- sha256(token)
  bytes_used  bigint not null default 0,
  item_count  int    not null default 0,
  created_at  timestamptz not null default now(),
  last_seen   timestamptz not null default now()
);
create table public.sync_items (
  space_id    text   not null references public.sync_spaces(id) on delete cascade,
  item_id     text   not null check (item_id ~ '^[0-9a-f]{64}$'),
  clock       bigint not null,
  rev         bigint not null,           -- aus Sequenz, für „alles seit rev X“
  blob        bytea  not null check (octet_length(blob) <= 65536),
  updated_at  timestamptz not null default now(),
  primary key (space_id, item_id)
);
create index on public.sync_items (space_id, rev);
alter table public.sync_spaces enable row level security;  -- keine Policies:
alter table public.sync_items  enable row level security;  -- direkt kein Zugriff
```

Zugriff nur über vier Funktionen (`security definer`, `search_path = ''`, für `anon`
freigegeben, sonst `revoke all`):

- `sync_open(space, token)` – legt den Raum beim ersten Mal an, prüft sonst den Token.
- `sync_pull(space, token, since_rev, lim ≤ 500)` – Einträge mit `rev > since_rev`.
- `sync_push(space, token, items jsonb)` – ≤ 200 Einträge; schreibt nur, wenn `clock`
  neuer ist; gibt die abgelehnten IDs und die neue `rev` zurück.
- `sync_forget(space, token)` – löscht den Raum („Sync aus und Serverdaten löschen“).

Schutz gegen Missbrauch (der Publishable Key ist öffentlich): höchstens 10 MB und
20 000 Einträge pro Raum, höchstens 30 neue Räume pro Tag, insgesamt höchstens 200 MB
für Sync. Räume, die 180 Tage niemand benutzt, löscht `sync_open` beim nächsten Aufruf
eines beliebigen Raums (ohne pg_cron). Heute belegt die DB 12 MB von 500 MB.
Danach: `get_advisors` (security + performance).

## 6. PC-Browser (Stufe a)

- Neues Rust-Modul `src-tauri/src/sync/` (`crypto.rs`, `model.rs`, `engine.rs`,
  `net.rs`): RustCrypto (`aes-gcm`, `pbkdf2`, `hkdf`, `hmac`, `sha2` schon da), HTTP
  über den vorhandenen Windows.Web.Http-Weg (kein reqwest), DPAPI für den Schlüssel.
- `storage.rs`: Tabelle `sync_meta` (Geräte-ID, letzte rev, Uhr) und Änderungszeiten/
  Grabsteine für Lesezeichen; Hooks bei Lesezeichen/Einstellungen/Verlauf/Tabs.
- UI: Einstellungen → Abschnitt „Sync“: Einschalten (Schlüssel + QR), Schlüssel
  eingeben (zweiter PC), „Zuletzt: vor 2 min“, Ausschalten. Neuer-Tab-Seite: kleine
  Zeile „Vom iPhone weiterlesen“, wenn dort in den letzten 10 min ein Tab offen war.
  Ganz im Stil „Papier und Tinte“, keine Erklärtexte.
- Neue Commands in `lib.rs`, `build.rs`, `permissions/app.toml` (Stolperfalle 5).
- Tests: Krypto-Testvektoren, Zusammenführen, Hybrid-Uhr, Ende-zu-Ende gegen das echte
  Supabase mit Wegwerf-Raum (danach `sync_forget`).
- **Abstimmung:** Der Ordner gehört der Session „Simple Browser“. Vor dem ersten
  Eingriff frage ich sie, ob sie gerade an `storage.rs`/`lib.rs`/Einstellungen
  arbeitet, und baue dann selbst (gleiches Protokoll, kurze Wege) oder übergebe ihr
  diese Spezifikation.

## 7. iPhone-App (Stufe b)

**Entscheidung: native Swift-App (SwiftUI + WKWebView), kein Tauri, keine Rust-Crate.**

Warum nicht Tauri 2: Tauri kann auf iOS nur eine Webview pro Fenster; mehrere
Seiten-Webviews (Tabs), Content-Blocker, Wisch-Gesten und Teilen müssten ohnehin als
Swift-Plugin gebaut werden. Dazu kämen Rust-Crosskompilierung und `tauri ios init`,
das einen Mac braucht. Warum keine gemeinsame Rust-Crate (UniFFI): sparte nur ~300
Zeilen Krypto/Zusammenführen, kostet aber xcframework-Bau in CI. Gleichheit sichern
die Testvektoren.

- iOS 16+, Bundle-ID `app.simple.browser.ios`, Projekt per **XcodeGen** (`project.yml`,
  keine handgeschriebene pbxproj).
- Oberfläche: Adressleiste unten, Tabs als Raster, Wischen für Zurück/Vor, Teilen,
  Startseite mit Lesezeichen-Kacheln, „Vom PC weiterlesen“, „Tabs auf dem PC“,
  Verlauf, Einstellungen. Looks „Bunt“ und „Schwarz-Weiß“ aus `tokens.css` (Werte
  1:1 als Swift-Farben), Inter + Instrument Serif gebündelt (OFL).
- Werbeblocker: EasyList + EasyPrivacy + `simple-extra.txt` → Safari-Content-Blocker-
  JSON mit adblock-rust (Feature `content-blocking`, wie Brave iOS), als
  `WKContentRuleList` (aufgeteilt, ≤ 150 000 Regeln pro Liste). YouTube: das
  vorhandene Skript aus `youtube.rs` als `WKUserScript` am Dokumentanfang.
  `navigator.globalPrivacyControl = true` per Skript (Header gehen in WKWebView nicht).
- Sync: Swift-Port (CryptoKit für AES-GCM/HKDF/HMAC, CommonCrypto für PBKDF2),
  Supabase-Funktionen direkt per `URLSession` (kein SDK), Daten lokal in SQLite.
- Keine Telemetrie, keine Analyse.

## 8. Build und Verteilung (Stufe c)

- Neues **öffentliches** Repo `Flamecodes1/simple-browser-ios` (macOS-Runner sind für
  öffentliche Repos kostenlos; privat gäbe es nur ~200 macOS-Minuten im Monat).
  Im Repo steht nur der Publishable Key, nie ein Secret.
- GitHub Actions (`macos-latest`): XcodeGen → Unit-Tests → UI-Test im Simulator mit
  Screenshots (als Artefakt, so sehe ich die App ohne Mac) → `xcodebuild archive`
  mit `CODE_SIGNING_ALLOWED=NO` → `Payload/` zippen → unsignierte `.ipa`.
- Bei Tag `ios-vX.Y.Z`: GitHub-Release mit der `.ipa`.
- AltStore-Quelle `altstore.json` (Format geprüft: name, apps[bundleIdentifier,
  versions[version, buildVersion, date, downloadURL, size]]) – Vorschlag: im Pages-Repo
  `Flamecodes1.github.io`, also `https://flamecodes1.github.io/altstore.json`.
  Stimme ich vorher mit der Session „Simple Hub“ ab.
- Vor jedem Repo, Push und Release frage ich Michi.

## 9. Grenzen (ehrlich)

- Kostenlose Apple-ID: App läuft 7 Tage, dann muss AltStore sie auffrischen
  (AltServer läuft am PC, iPhone im selben WLAN). Abgelaufen = App startet nicht, Daten
  bleiben, Auffrischen behebt es.
- Höchstens 3 selbst signierte Apps gleichzeitig, **AltStore zählt mit** → Simple +
  eine weitere.
- iOS 16+: Entwicklermodus muss an sein.
- Jeder Freund braucht seinen eigenen PC mit AltServer und seine eigene Apple-ID.
- Auf dem iPhone: keine Chrome-Erweiterungen, keine Sync-Party (vorerst), YouTube
  spielt nicht im Hintergrund weiter. Der YouTube-Werbeblock kann brechen, wenn YouTube
  etwas ändert; dann braucht es ein Update.
- Schlüssel verloren = Serverdaten unlesbar (auch für mich). Die Geräte behalten ihre
  Daten; einfach neuen Schlüssel anlegen.
- Ich habe keinen Mac und kein iPhone: Ich prüfe per Tests und Simulator-Screenshots in
  GitHub. Den letzten Test auf dem echten iPhone macht Michi.

## 10. Was Michi selbst tun muss

1. Plan freigeben (Fragen unten).
2. Später: neues GitHub-Repo, Pushes und Releases freigeben.
3. iTunes aus dem Microsoft Store installieren, AltServer von altstore.io installieren,
   iPhone per Kabel verbinden, in iTunes „WLAN-Sync“ an, AltStore aufs iPhone spielen.
   Apple-ID tippt nur Michi (geht nur an Apple).
4. Auf dem iPhone: Einstellungen → VPN & Geräteverwaltung → Apple-ID vertrauen;
   Datenschutz & Sicherheit → Entwicklermodus an.
5. In AltStore die Quelle hinzufügen, Simple Browser installieren.
6. Alle 7 Tage: AltServer läuft am PC, iPhone im WLAN → AltStore frischt selbst auf
   (oder in AltStore „Alle aktualisieren“ tippen).

## 11. Reihenfolge

a) Supabase-Migration + Advisors → Rust-Sync im PC-Browser + Tests → Commit.
b) iOS-Projekt (XcodeGen), Browser-Grundgerüst, Werbeblocker, Sync-Port, Tests → Commit.
c) Repo (nach OK), Actions-Build, Simulator-Screenshots, Release + AltStore-Quelle
   (nach OK, mit Hub-Session) → Michi installiert → Sync PC↔iPhone echt testen und
   per SQL zeigen, dass auf dem Server nur Chiffrat liegt.
