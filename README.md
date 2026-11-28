# MaxMon

MaxMon ist eine Finanz-App für Privatpersonen in der Schweiz: Sie zeigt das ganze Vermögen (Konten, ETFs, Aktien, Krypto, Gold, Vorsorge) und die Ausgaben aus den Bankauszügen an einem Ort, in CHF.

*A personal finance app for Switzerland (German UI): net worth across all asset classes with live prices, plus budgeting from imported bank statements. Single HTML file, plain JavaScript, no frameworks, all data stays on the user's device.*

**▶ Live-Demo:** [jovancvet1412.github.io/MaxMon](https://jovancvet1412.github.io/MaxMon/)

> Die Demo zeigt ein **erfundenes Beispiel**. Alle Namen, Beträge und Buchungen sind ausgedacht. Was du darin änderst, bleibt nur in deinem Browser.

![Übersicht](screenshots/uebersicht.png)

## Funktionen

**Investieren**
- **Positionen** mit Live-Kursen (Krypto über CoinGecko, Aktien/ETFs über den lokalen Kurs-Helfer) und Wechselkursen in CHF.
- **Einstand, Gewinn/Verlust und „Seit Kauf“** pro Position, total und pro Jahr. Käufe und Verkäufe nach der Durchschnittskosten-Methode, realisierte Gewinne separat.
- **Verlauf** des Vermögens nach Klasse, **Analyse** nach Regionen und Währungen mit **Dividenden & Zinsen**, **Steuern** (Säule 3a).

**Alltag**
- **Import von Bankauszügen** (CSV und PDF): LUKB, Raiffeisen, Revolut. Mit Saldo-Kontrolle und Erkennung von Duplikaten.
- **Automatische Kategorien** über Stichwort-Regeln und gemerkte Empfänger. Gekürzte Buchungstexte lernen von früheren Buchungen.
- **Ausgaben & Einnahmen** pro Monat, mit Limits pro Kategorie. Lebensmittel lassen sich nach Laden aufklappen (Migros, Coop, Aldi …).
- **Gemeinsamer Haushalt**: Ein gemeinsames Konto zählt nur zum eigenen Anteil (z.B. 50 %).
- **Fixkosten & Rechnungen**: Wiederkehrende Zahlungen werden erkannt, dazu wie viel man pro Monat für jährliche Rechnungen zurücklegen sollte.
- **Monatsabschluss**: Checkliste, ob alle Auszüge importiert und alle Buchungen zugeordnet sind.

**Strategie**
- **Finanzziel**: Wann ist das Ziel mit der aktuellen Sparrate erreicht?
- **Rebalancing**: Zielquoten pro Anlageklasse, Abweichungen und Vorschläge, wie neues Geld verteilt werden soll, dazu der Notgroschen.
- **Portfolio-Check**: Hinweise wie Klumpenrisiken, Abweichungen von den Zielen oder fehlende Kaufpreise.

| | |
|---|---|
| ![Positionen](screenshots/positionen.png) | ![Ausgaben & Einnahmen](screenshots/budget.png) |
| ![Fixkosten & Rechnungen](screenshots/fixkosten.png) | ![Verlauf](screenshots/verlauf.png) |
| ![Finanzziel](screenshots/ziel.png) | ![Portfolio-Check](screenshots/check.png) |

## Technik

- **Eine einzige HTML-Datei** (`index.html`): HTML, CSS und JavaScript ohne Frameworks oder Bibliotheken. Alle Diagramme sind selbst gezeichnet (SVG).
- **Daten bleiben lokal**: im Browser (`localStorage`) und, mit dem Kurs-Helfer, in einer JSON-Datei auf dem eigenen Rechner. Es gibt keinen Server und kein Konto.
- **Schutz vor Datenverlust**: Jede gespeicherte Datei hat eine Version. Ein veralteter Stand (z.B. aus einem zweiten Fenster oder Gerät) überschreibt nie einen neueren. Dazu kommen tägliche Sicherungen.
- **Kurs-Helfer** (`kurs-helfer.ps1`): ein kleiner lokaler Webserver in PowerShell, nur von `localhost` erreichbar. Er speichert die Datei, holt Aktienkurse und Kursverläufe und liest PDF-Auszüge.
- **PDF-Leser** (`Werkzeuge/PdfText.cs`, `kontoauszug-pdf.ps1`): liest Kontoauszüge ohne fremde Bibliothek. Das Vorzeichen jeder Buchung ergibt sich aus der Saldo-Differenz, der Endsaldo wird geprüft.
- **Selbsttest**: `index.html?selbsttest` prüft über 50 Rechnungen und Abläufe, darunter Import, Kategorien, Durchschnittskosten und Konfliktschutz.
- **Android**: Dieselbe HTML-Datei läuft auch als Android-App (Capacitor). Das Android-Projekt ist nicht Teil dieses Repositorys.

## Selbst ausprobieren

- **Im Browser:** die Live-Demo oben öffnen.
- **Auf dem eigenen PC (Windows):** Repository herunterladen (*Code → Download ZIP*), entpacken und `MaxMon starten.bat` doppelklicken. Die App öffnet sich unter `http://localhost:8765/` und speichert in `vermoegen-daten.json` im selben Ordner.

## Projektstruktur

```
index.html                  die App
kurs-helfer.ps1             lokaler Helfer: Speichern, Kurse, PDF-Import
MaxMon starten.bat          startet den Helfer und öffnet die App
Werkzeuge/PdfText.cs        PDF-Textleser (C#)
Werkzeuge/kontoauszug-pdf.ps1  Kontoauszug-PDF → Buchungen
screenshots/                Bilder für diese Seite
```

## Entstehung

Die App ist 2026 mit Unterstützung einer KI (Claude von Anthropic) entstanden. Ich habe festgelegt, was die App können soll, die Abläufe gestaltet, die Entscheide getroffen und alles getestet. Den Code hat zum grössten Teil die KI geschrieben.
