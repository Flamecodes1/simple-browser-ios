# Simple für iPhone

Der Simple-Browser als iPhone-App, mit **Simple Sync**: Lesezeichen, Verlauf, offene Tabs
und Aussehen werden mit dem Simple-Browser am PC abgeglichen. Alles wird auf dem Gerät
verschlüsselt. Der Server sieht nur Zeichensalat.

- Werbeblocker: EasyList + EasyPrivacy (+ eigene Regeln), auch YouTube ohne Werbung
- Kein Tracking, keine Konten, keine Passwörter im Sync
- Adressleiste unten, Startseite mit „Vom PC weiterlesen“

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
- Bau: **Codemagic** (`codemagic.yaml`, Gratis-Kontingent, Mac mini M2): Blocklisten,
  Tests im Simulator, Bildschirmfotos, unsignierte `Simple.ipa` als Artefakt. Das Release
  lädt man von dort auf GitHub hoch (`gh release create ios-vX.Y.Z Simple.ipa`) und trägt
  Größe, Datum und Version in `altstore.json` ein.
- `.github/workflows/ios.yml` macht dasselbe auf GitHub Actions (dort ist das Konto zurzeit
  wegen einer Abrechnungssperre blockiert).
