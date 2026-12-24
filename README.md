# Simple für iPhone

Der Simple-Browser als iPhone-App, mit **Simple Sync**: Lesezeichen, Verlauf, offene Tabs
und Aussehen werden mit dem Simple-Browser am PC abgeglichen. Alles wird auf dem Gerät
verschlüsselt. Der Server sieht nur Zeichensalat.

- Werbeblocker: EasyList + EasyPrivacy (+ eigene Regeln), auch YouTube ohne Werbung
- Kein Tracking, keine Konten, keine Passwörter im Sync
- Adressleiste unten mit Vorschlägen, Startseite mit „Vom PC weiterlesen“
- Downloads (auch in der App „Dateien“ unter „Simple“), Suche auf der Seite, Desktop-Ansicht
- Hintergrund-Tabs schlafen und geben ihren Speicher frei

## Neu in 0.2.0

- **Startseite:** Schnee und Grüße vom 1. Dezember bis 6. Januar, dein Name in der Begrüßung,
  drei Schriften, Spruch des Tages, echte Symbole der Seiten statt Buchstaben.
- **Adressleiste:** Vorschläge aus Lesezeichen, Verlauf und Suchmaschine (abschaltbar). Gerätenamen
  im Heimnetz (`fritz.box`, `nas:5000`) öffnen, `next.js` wird gesucht. Gibt es eine erratene
  Adresse nicht, wird danach gesucht.
- **Downloads:** Dateien, die eine Seite nicht anzeigen kann, werden gespeichert. Vorher passierte nichts.
- **Anmelde-Fenster** („Mit … anmelden“) bleiben mit ihrer Seite verbunden und melden sich zurück.
- **Sparsamer:** höchstens sechs Seiten bleiben im Speicher, der Rest schläft und wacht an derselben
  Stelle auf. Der Werbeblocker übersetzt seine Listen nur neu, wenn sie sich geändert haben.
- **Sync:** gleicher Stand wie der PC (0.6.3). Neue Einstellungen übernehmen die Wahl vom PC, und
  beim Verlassen der App wird noch schnell abgeglichen.
- **YouTube:** dasselbe Skript wie am PC, ohne ständige Abfrage alle 250 ms.

## Installieren (AltStore, kostenlose Apple-ID)

Einmalig am PC (Windows):

1. **iTunes** aus dem Microsoft Store installieren und einmal öffnen.
2. **AltServer** von [altstore.io](https://altstore.io) installieren und starten (Symbol unten rechts in der Taskleiste).
3. iPhone per Kabel anschließen, am iPhone „Vertrauen“ tippen. In iTunes beim iPhone
   „Mit diesem iPhone über WLAN synchronisieren“ anhaken (damit klappt das Auffrischen ohne Kabel).
4. AltServer-Symbol → „Install AltStore“ → dein iPhone wählen → **Apple-ID selbst eintippen**.
5. Am iPhone: Einstellungen → Allgemein → VPN und Geräteverwaltung → deine Apple-ID → „Vertrauen“.
6. Am iPhone: Einstellungen → Datenschutz und Sicherheit → **Entwicklermodus** an (iPhone startet neu).

Dann Simple installieren:

- In AltStore → „Browse“/„Sources“ → **+** → diese Quelle eintragen:
  `https://raw.githubusercontent.com/Flamecodes1/simple-browser-ios/main/altstore.json`
- oder die `Simple.ipa` aus den [Releases](https://github.com/Flamecodes1/simple-browser-ios/releases) im iPhone öffnen → „In AltStore öffnen“.

**Alle 7 Tage auffrischen:** Mit kostenloser Apple-ID läuft die App nach 7 Tagen ab.
Wenn iPhone und PC im selben WLAN sind und AltServer läuft, frischt AltStore von selbst auf.
Sonst AltStore öffnen → „My Apps“ → „Refresh All“.

## Mit dem PC verbinden

Am PC in Simple: Einstellungen → Sync → „Einschalten“ → „Gerät verbinden“.
Den QR-Code mit der iPhone-**Kamera** scannen → „In Simple öffnen“. Fertig.
(Oder den Schlüssel in der App unter Einstellungen → Simple Sync eintippen.)

## Für Entwickler

- SwiftUI + WKWebView, iOS 16+, Projekt mit [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`).
- Werbeblocker-Listen: `tools/blocklist` wandelt `Blocklists/*.txt` mit adblock-rust in
  WebKit-Content-Blocker-JSON um (macht die CI).
- Sync-Protokoll: siehe `PLAN.md`. `SimpleBrowserTests/testvectors.json` kommt vom PC
  (`src-tauri/src/sync/testvectors.json`). Beide Seiten müssen dieselben Bytes rechnen.
- Bau auf **GitHub Actions** (`.github/workflows/ios.yml`): Blocklisten, unsignierte `Simple.ipa`,
  danach Tests im Simulator und Bildschirmfotos. Beim Konto `Flamecodes1` übernimmt zurzeit kein
  Mac-Runner die Läufe, deshalb braucht der Bau ein Konto, bei dem Actions läuft.
- `codemagic.yaml` macht dasselbe auf Codemagic (Gratis-Kontingent).
- Release: `gh release create ios-vX.Y.Z Simple.ipa`, danach Größe, Datum und Version in
  `altstore.json` eintragen.
- Vom PC übernommen und dort zu pflegen: `youtube.js`, Sprüche (`Quotes.swift`), Winter
  (`Season.swift`), Adressleisten-Regeln (`omnibox.rs`), Filterlisten.
