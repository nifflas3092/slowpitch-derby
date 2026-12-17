# Slowpitch Derby

An arcade slowpitch softball home run derby for phones, by Khabana Games.
Built with Godot 4.5 and exported for the web.

## How to play
Tap anywhere to swing. Time your swing as the arcing pitch drops into the zone.
Home runs score their distance in feet, and back to back homers multiply your score.
You get 10 outs. Golden balls are worth +500 and give an out back when you homer.

## Development
- Open the folder in Godot 4.5 (Compatibility renderer).
- `scripts/game.gd` holds the whole game: pitching, swing timing, ball flight, fielders and drawing.
- `tools/make_sounds.py` regenerates the chiptune sound effects and music in `audio/`.
- The game renders at 240 px wide and scales up for the 16-bit pixel look. Font: Press Start 2P (SIL Open Font License, see `fonts/OFL-LICENSE.txt`).
- `godot --headless -s tools/sim.gd` prints hit outcome rates for tuning.
- Web build: `godot --headless --export-release Web build/web/index.html`.
- Add `?auto` to the game URL to let it swing by itself, or `?paper` to jump to the results page (testing).
- `tools/make_slugger_skins.py` makes the jersey colour variants for each slugger.
