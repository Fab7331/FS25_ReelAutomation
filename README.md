# FS25 Haspelautomatik (Reel Automation)

Farming Simulator 25 mod for combine headers. Author: Fab7331

## Funktionen

- **Haspel-Positionen:** Beim Ausheben fährt die Haspel auf Pos 1, beim Absenken auf Pos 2 (Höhe + vor/zurück). Positionen werden per SET im HUD gespeichert. Kurze Verzögerung beim Ein-/Ausheben.
- **Haspeldrehzahl:** AUTO folgt der Fahrgeschwindigkeit (Original bei 7 km/h, 35–180 %), im ausgehobenen Zustand bleibt die Drehzahl erhalten. MAN = von Hand in 5-%-Schritten (20–200 %). In AUTO korrigiert +/- die Automatik.
- **Querneigung:** Das abgesenkte Schneidwerk folgt dem Boden quer bis ±5° (nur Schneidwerke ohne eingebaute Querneigung).
- **Aushubhöhe:** Begrenzt, wie hoch das Schneidwerk angehoben wird (30–100 %, gilt ab dem nächsten Absenken + Ausheben).
- **Dämpfung:** Dämpft das Schwingen des Schneidwerks im ausgehobenen Zustand (HUD-Knopf DÄMPF).
- Multiplayer, Savegame, Deutsch/Englisch.

## Steuerung

Wie bei AutoSectionControl:

| Taste | Aktion |
|---|---|
| Strg + K | Automatik an/aus |
| Strg + J | HUD per Maus bedienen/verschieben |

Weitere Aktionen (SET Pos 1/2, Haspel schneller/langsamer) sind ohne Standardtaste und in den Einstellungen belegbar.

## Installation

Ordner als ZIP packen (`modDesc.xml` im Stammverzeichnis der ZIP) und nach `Documents\My Games\FarmingSimulator2025\mods` kopieren.

## Hinweis

Aushubbegrenzung und Dämpfung sind ungetestet. Die Dämpfungswerte (`DAMP_SPRING_PER_T`, `DAMP_DAMPING_PER_T`) stehen oben in `scripts/ReelAutomationExtras.lua`.
