# rm-SeibuBloodBros_MiSTer

FPGA core for the Seibu hardware behind **Blood Bros** — the boards MAME
collects in `bloodbro.cpp` and `dcon.cpp` — targeting the
[MiSTer FPGA](https://github.com/MiSTer-devel) platform (Terasic DE10-Nano).

**One RBF, four games**: *Blood Bros* (TAD Corporation, 1990), *Sky Smasher*
(Nihon System, 1990), *SD Gundam Psycho Salamander no Kyoui* (Banpresto /
Bandai, 1991) and *D-Con* (Success, 1992). The four boards are one design — a
68000, a Z80 behind the Seibu sound interface, one FM chip and one OKI MSM6295,
Seibu tilemaps, a text layer and SEI021x sprites — and differ in resolution,
number of layers, sprite chip, FM chip and clocks. The MRA tells the core which
board to be with a single byte, loaded before the ROMs.

The core reimplements the hardware in SystemVerilog from the MAME drivers
(`seibu/bloodbro.cpp`, `seibu/dcon.cpp`, `seibu/seibu_crtc.cpp`,
`seibu/seibusound.cpp`) and from the program ROMs themselves, disassembled.

**The processors, the sound chips and the SDRAM controller are my own
designs**, each written from scratch and published in its own repository:
[rm68000](https://github.com/rmonic79/rm68000) for the 68000,
[rmZ80](https://github.com/rmonic79/rmZ80) for the Z80,
[rmYamahaFM](https://github.com/rmonic79/rmYamahaFM) for the YM2151 and the
YM3812, [rmOKI_MSM_ADPCM](https://github.com/rmonic79/rmOKI_MSM_ADPCM) for the
MSM6295 and [rmSdram](https://github.com/rmonic79/rmSdram_MiSTer) for the SDRAM.

---

# The `rm` version

*This section explains what the `rm` line is and what it adds in this core.
Skip it if you already know.*

**`rm` cores are my own builds, published outside the MiSTer-devel tree.** On
top of the emulation they carry what the official tree cannot host, because it
requires editing the `sys/` framework and MiSTer-devel does not take those
changes.

### 1. CRT geometry that leaves HDMI alone

**CRT Adjust** (H-Size, H-Position, V-Shift) and **CRT V-Size** let you align
and size the picture on a 15 kHz tube from the OSD, with the sync left native
so the screen never loses lock.

The point of the whole thing is *where* they sit: **sys-side**, on the analog
branch of the framework, after the point where the HDMI scaler takes its
picture. **HDMI stays as it is while you adjust the CRT** — you can align a
tube without touching what a capture card or a streaming setup sees.

### 2. CRT Rotate

The vertical game of the core, Sky Smasher, comes out **already upright on a
horizontal 15 kHz CRT**, with no frame buffer and no added latency. See
[CRT Rotate](#crt-rotate).

### 3. Pause overlay

Logo, supporters list and scrolling credits, shown while the game is paused.
*Clean Pause* in the OSD hides it.

### Naming

| | |
|---|---|
| repository / folder | `rm-SeibuBloodBros_MiSTer` |
| Quartus project and RBF | `rmSeibuBloodBros` |
| MRA files | `rm <MAME title>.mra` |

The RBF has its own file name, so it can sit on the same SD card next to the
single-game cores of these games without overwriting them, and you choose which
one to launch from the MRA.

---

## Games

All the sets use the same RBF, `rmSeibuBloodBros`.

| Game | Year | Company | Screen | MRA | Other sets |
|---|---|---|---|---|---|
| Blood Bros | 1990 | TAD Corporation | 256×224, horizontal | `rm Blood Bros (World).mra` | Japan rev A, Japan, Korea, US |
| Sky Smasher | 1990 | Nihon System | 256×224, **vertical** | `rm Sky Smasher.mra` | — |
| SD Gundam Psycho Salamander no Kyoui | 1991 | Banpresto / Bandai | 320×224, horizontal | `rm SD Gundam Psycho Salamander no Kyoui.mra` | — |
| D-Con | 1992 | Success | 320×224, horizontal | `rm D-Con.mra` | — |

## About the games

**Blood Bros** is a shooting gallery in the line of *Cabal*, moved to the Wild
West: a cowboy and an Indian, seen from behind, run along the bottom of the
screen and aim a crosshair at everything that shoots back. One or two players
at once, with a roll to dodge and sticks of dynamite to throw.

**Sky Smasher** is a vertical shoot-'em-up on the same board as Blood Bros: two
jet fighters, a main shot and a stock of missiles, over desert, sea and
mountains. It is the one vertical game of the core, and the reason the core has
screen rotation on HDMI and [CRT Rotate](#crt-rotate) on the analog output.

**SD Gundam Psycho Salamander no Kyoui** (SD ガンダム サイコサラマンダーの脅威) is
a side-scrolling action game starring the super-deformed (SD) Gundam mecha: you
run, jump and shoot through caves, forests and jungle against waves of enemy
mobile suits, all drawn in the *SD* style that Bandai and Banpresto built a
whole franchise around.

**D-Con** is a shooting gallery seen from a cockpit: a crosshair, a fire button
and a bomb against waves of flying saucers over the city, for one or two
players.

## Status

**Current version: 2.0** (December 2026).

The four games run with audio and inputs on real MiSTer hardware.

| Game | Sets | Notes |
|---|---|---|
| Blood Bros | 5 | World, Japan rev A, Japan, Korea, US |
| Sky Smasher | 1 | rotation on HDMI, CRT Rotate on the analog output |
| SD Gundam Psycho Salamander no Kyoui | 1 | |
| D-Con | 1 | |

## What's new in 2.0

### From four cores to one

These four games were four single-game cores of mine. This core brings them
together on the base of the newest of them, and gives all four what only that
one had.

### Own processors, sound chips and SDRAM controller

**No third-party processor, sound chip or SDRAM controller code is in the
core.**

- **rm68000** for the main 68000, with its DTACK generator inside the CPU node:
  the bus cycle is stretched while the SDRAM is busy, and the cycles lost to a
  stall are recovered, so the CPU keeps the pace of the original board.
- **rmZ80** for the sound Z80, paced by one clock enable per half T-state.
- **YM2151** (SD Gundam) and **YM3812** (the other three), from the same FM
  core, and the **MSM6295**. Each game gets the clocks of its own board from
  fractional dividers: the Z80 and the FM chip at 3.579545 MHz or 4 MHz, the
  MSM6295 at 1 MHz, 1.25 MHz or 1.32 MHz.
- **rmSdram**: each graphics client (the tilemaps, the text layer, the sprites)
  has its own read port, with no arbiter in front. It drives one chip with
  9-bit columns, so it fits the 32, 64 and 128 MB modules.

### One board, four configurations

- The **game byte** of the MRA selects, at load time, the memory map, the
  interrupt, the inputs, the sound section and the video: one bitstream covers
  the four boards, with no build-time switch.
- **One video pipeline**: the same tile layer, text layer and sprite renderer
  serve the 320-pixel boards with three tilemaps and SEI0211 sprites (SD Gundam,
  D-Con) and the 256-pixel boards with two tilemaps and SEI0210 sprites (Blood
  Bros, Sky Smasher), each with its own priority mixer.
- **One ROM layout** in SDRAM for the four games; the MRAs assemble it from the
  standard MAME sets.

### For all four games

- **Savestates** (experimental): 32 slots, from the OSD or with the keyboard
  (**Alt-F1** saves, **F1** restores).
- **CRT Adjust** and **CRT V-Size** in the framework, with HDMI untouched.
- **48 MHz system clock**, with the CPUs, the sound chips and the pixel clock
  at the frequencies of the boards.
- **Refresh rate** at the original 59.4 Hz or at 60 Hz.

### For Sky Smasher

- **Rotate** (CCW / CW) and **Flip 180** on HDMI, done in the HDMI frame
  buffer: the analog output never changes path when you turn them on.
- **CRT Rotate** on the analog output, with **Fusion**, **Cut**, the position
  of the cut and a **camera that follows the planes**.

## Features

- 68000 main CPU @ 10 MHz (**rm68000**)
- Z80 sound CPU @ 3.579545 MHz, 4 MHz on D-Con (**rmZ80**)
- YM2151 or YM3812 FM + OKI MSM6295 ADPCM, all my own, with separate OSD
  volumes
- SDRAM controller with one port per graphics client (**rmSdram**)
- 320×224 or 256×224 active video area on the same Seibu raster, 59.4 Hz
  original or 60 Hz
- Two or three tilemaps (16×16, 4bpp) with per-layer scroll, text layer (8×8,
  4bpp), 16×16 sprites with priority (Seibu SEI0210 / SEI0211)
- Seibu CRTC registers (scroll, layer enable, flip screen)
- Seibu sound interface between the 68000 and the Z80
- Experimental savestates, 32 slots
- **CRT Adjust** and **CRT V-Size** for the analog output
- **Rotate**, **Flip 180** and **CRT Rotate** for Sky Smasher
- DIP switches of each game, from its MRA
- MiSTer OSD with audio volumes (FM / OKI) and per-layer debug toggles
- Pause overlay with logo and supporters scroll, and a Clean Pause option

**ROM sets supported**
- Blood Bros (World) (`bloodbro`) — parent set
- Blood Bros (Japan rev A) (`bloodbroj`)
- Blood Bros (Japan) (`bloodbroja`)
- Blood Bros (Korea) (`bloodbrok`)
- Blood Bros (US) (`bloodbrou`)
- Sky Smasher (`skysmash`)
- SD Gundam Psycho Salamander no Kyoui (`sdgndmps`)
- D-Con (`dcon`)

## Controls

The button names of each game come from its MRA.

| Game | Button 1 | Button 2 | Button 3 | Service |
|---|---|---|---|---|
| Blood Bros | Fire | Roll | Dynamite | pad button |
| Sky Smasher | Shoot | Missile | — | pad button |
| SD Gundam Psycho Salamander no Kyoui | Fire | Jump | — | *Service Mode* DIP switch |
| D-Con | Fire | Bomb | — | *Service Mode* DIP switch |

Default pad mapping: buttons 1–3 on **A**, **B**, **X**, Service on **Y**,
Coin on **R**, Pause on **L**, Start on **Start**, Start 2P on **Select**.

## OSD

| Entry | Values |
|---|---|
| Savestate Slot | 1 … 32 |
| Save state / Restore state | also **Alt-F1** / **F1** on the keyboard |
| Aspect ratio | Original, Full Screen, [ARC1], [ARC2] |
| Rotate | Off, CCW, CW — Sky Smasher only |
| Flip 180 | Off, On — Sky Smasher only |
| Scale | Normal, V-Integer, Narrower HV-Integer, Wider HV-Integer, HV-Integer |
| Refresh Rate | Original 59.4Hz, 60Hz |
| Clean Pause | Off, On |
| CRT Adjust | Off, On — then H-Size, H-Position, V-Shift, V-Size, V-Size Mode |
| CRT Rotate | Off, CCW, CW — Sky Smasher only, with CRT Adjust on and no scandoubler |
| CRT Rotate Fit | Fusion, Cut |
| CRT Rotate Camera | Fixed, Follow — with Cut |
| CRT Rotate Cut Pos | 0, +1 … +8, −8 … −1 — with Cut and the Fixed camera |
| DIP | the DIP switches of the game |
| FM volume / OKI ADPCM volume | 100%, 12%, 25%, 50%, 75%, 150%, 200%, Mute |
| Debug | BG, Mid, FG and Text layers, Sprites: On, Off |

## CRT Adjust

A set of live controls in the OSD to line the picture up on a real CRT.

| Control | Range | What it does |
|---|---|---|
| **H-Size** | −16 … +15 | Horizontal squeeze / stretch, about 1.6% per step, around the centre of the picture |
| **H-Position** | −48 … +48 | Moves the picture horizontally, in pixels |
| **V-Shift** | −32 … +31 | Moves the picture vertically, in lines |
| **V-Size** | see below | Makes the picture taller (+) or shorter (−) |
| **V-Size Mode** | PVM / Cabinet | How V-Size works |

**V-Size in PVM mode** changes the line rate: the frame is emitted with more or
fewer lines, one per step, from **+8** to **−9**, at both 59.4 Hz and 60 Hz.
The line rate stays between 15.12 and 16.20 kHz; a display that does not follow
a changing line rate will not accept the far values.

**V-Size in Cabinet mode** leaves the sync at its native timing and
redistributes the light of the lines instead, three lines per step, up to
**±14** lines. It is meant for displays that cannot follow a changing line rate.

**Why it lives in `sys/`.** The modules sit on the analog branch of the
framework, after the point where the HDMI scaler takes its picture, so HDMI
stays as it is whatever you adjust. MiSTer-devel does not accept changes to
`sys/`, which is why this core is not in the official tree.

Set **CRT Adjust** to **Off** (default) to leave the analog output untouched
as well. While a scandoubler is forced, CRT Adjust is off.

## CRT Rotate

*Sky Smasher only.*

Sky Smasher is a vertical game: on a horizontal tube its picture lies on its
side. **CRT Rotate** turns it upright on the analog output, at 15 kHz, with
**no frame buffer and no added latency**. A column renderer redraws the picture
column by column, straight from the video memories of the game and from the
graphics in SDRAM, while the beam sweeps the lines. The line rate, the frame
rate and the syncs stay those of the game, and the game itself runs as before:
only the video is switched.

Upright, the picture of the game is 224 pixels wide and 256 tall, and the tube
shows 240 lines (237 at 60 Hz). **CRT Rotate Fit** chooses how the 256 go into
the 240:

- **Fusion** — the whole picture is shown. The 256 rows of the game are fused
  into the lines of the tube: each line takes the two or three rows it falls
  on, each weighted by how much of it the line covers, and mixes them in light.
  No row is lost.
- **Cut** — one row of the game per line, 1:1, through a window as tall as the
  tube allows: 240 of the 256.
  - **Camera: Fixed** — the window sits where **CRT Rotate Cut Pos** puts it:
    0 is the centre, each step moves it by one row, 8 rows each way.
  - **Camera: Follow** — the window follows the planes of the players: it aims
    at the plane in play, or at the midpoint between the two, moves 4, 2 or 1
    rows per frame according to how far it is, and rests when it is within 4
    rows. With no plane in play it goes back to the centre.
  - The **texts of the game** (scores, credits, messages) move with the window,
    so they stay on screen: texts near an edge keep their distance from that
    edge of the window, texts in the middle stay in the middle.

**CRT Rotate** is offered with **CRT Adjust** on and no forced scandoubler, and
the CRT Adjust controls keep working on the turned picture: H-Size steps are
about 2.1% there, and V-Size in Cabinet mode enlarges by up to 9 lines instead
of 14. While CRT Rotate is on, HDMI shows the same upright picture, and
*Rotate* and *Flip 180* are not used.

## Screenshots

### Blood Bros

| | | |
|---|---|---|
| ![Blood Bros — title screen](docs/bloodbros/title.png) | ![Blood Bros — the town](docs/bloodbros/gameplay_town.png) | ![Blood Bros — the river](docs/bloodbros/gameplay_river.png) |
| Title screen | The town | Two players at the river |

### Sky Smasher

| | | |
|---|---|---|
| ![Sky Smasher — title screen](docs/skysmasher/title.png) | ![Sky Smasher — two players](docs/skysmasher/gameplay_desert.png) | ![Sky Smasher — best players](docs/skysmasher/best_players.png) |
| Title screen | Two players | Best players |

### SD Gundam Psycho Salamander no Kyoui

| | | |
|---|---|---|
| ![SD Gundam — title screen](docs/sdgundam/title.png) | ![SD Gundam — cave stage](docs/sdgundam/gameplay_cave.png) | ![SD Gundam — jungle stage](docs/sdgundam/gameplay_jungle_day.png) |
| Title screen | Cave stage | Jungle stage |

### D-Con

| | | |
|---|---|---|
| ![D-Con — title screen](docs/dcon/title.png) | ![D-Con — over the city](docs/dcon/gameplay_city.png) | ![D-Con — a hit](docs/dcon/gameplay_explosion.png) |
| Title screen | Over the city | A hit |

## Hardware emulated

| | Blood Bros | Sky Smasher | SD Gundam PS | D-Con |
|---|---|---|---|---|
| MAME driver | `bloodbro.cpp` | `bloodbro.cpp` | `dcon.cpp` | `dcon.cpp` |
| Main CPU | 68000 @ 10 MHz | 68000 @ 10 MHz | 68000 @ 10 MHz | 68000 @ 10 MHz |
| Sound CPU | Z80 @ 3.579545 MHz | Z80 @ 3.579545 MHz | Z80 @ 3.579545 MHz | Z80 @ 4 MHz |
| FM | YM3812 @ 3.579545 MHz | YM3812 @ 3.579545 MHz | YM2151 @ 3.579545 MHz | YM3812 @ 4 MHz |
| ADPCM | MSM6295 @ 1 MHz, pin 7 high | MSM6295 @ 1 MHz, pin 7 high | MSM6295 @ 1.25 MHz, pin 7 low | MSM6295 @ 1.32 MHz, pin 7 low |
| Visible area | 256×224 | 256×224, vertical | 320×224 | 320×224 |
| Tilemaps (16×16, 4bpp) | BG, FG — 32×16 tiles | BG, FG — 32×16 tiles | BG, MG, FG — 32×32 tiles | BG, MG, FG — 32×32 tiles |
| Text layer (8×8, 4bpp) | 32×32 characters | 32×32 characters | 64×32 characters | 64×32 characters |
| Sprites (16×16, 4bpp) | Seibu SEI0210 | Seibu SEI0210 | Seibu SEI0211 | Seibu SEI0211 |

Common to the four boards:

| Component | Spec |
|---|---|
| Video controller | Seibu CRTC (scroll, layer enable, flip screen) |
| Palette | xBGR_555, 2048 entries |
| Sound interface | Seibu sound system: command latches and interrupt controller between the 68000 and the Z80 |
| Raster | 384 × 263 @ 6 MHz: 15.625 kHz, 59.4 Hz — 260 lines with *Refresh Rate* at 60Hz |

## Hardware requirements

- Terasic DE10-Nano
- MiSTer I/O board (recommended)
- SDRAM module (32 MB, 64 MB or 128 MB)
- Works on HDMI displays and on 15 kHz CRTs via the analog video output

## Building from source

Requires **Quartus Prime Lite 17.0.x** for Cyclone V (5CSEBA6U23I7).

```bash
quartus_sh --flow compile rmSeibuBloodBros
```

Output: `output_files/rmSeibuBloodBros.rbf`, with a dated copy
`output_files/rmSeibuBloodBros_YYYYMMDD.rbf`.

## Running on MiSTer

### With Update All (recommended)

All the `rm` cores are published in a custom database for the MiSTer
Downloader, [rmcores](https://github.com/rmonic79/rmcores). Add these two lines
at the end of `downloader.ini`, in the root of the SD card, then run Update All:

```ini
[rmonic79/rmcores]
db_url = https://raw.githubusercontent.com/rmonic79/rmcores/db/db.json.zip
```

Update All then installs this core and keeps it up to date together with the
other `rm` cores: the MRA files go to `_Arcade/_rmCores/`, the cores to
`_Arcade/cores/`. The ROMs are still yours to provide (step 3 below).

### Manually

The [releases/](releases/) folder contains the four parent MRAs and a prebuilt
RBF; the other Blood Bros sets are in
[releases/_alternatives/_rm Blood Bros/](releases/_alternatives/_rm%20Blood%20Bros/):

- `rm Blood Bros (World).mra`, `rm Sky Smasher.mra`,
  `rm SD Gundam Psycho Salamander no Kyoui.mra`, `rm D-Con.mra` — parent MRAs
- `rmSeibuBloodBros_YYYYMMDD.rbf` — prebuilt bitstream
- `_alternatives/_rm Blood Bros/rm Blood Bros (Japan rev A).mra` /
  `rm Blood Bros (Japan).mra` / `rm Blood Bros (Korea).mra` /
  `rm Blood Bros (US).mra`

Steps:

1. Copy the `.rbf` to `_Arcade/cores/` on the MiSTer SD card, renamed to
   `rmSeibuBloodBros.rbf` — that is the name the MRAs look for.
2. Copy the `.mra` files to a folder under `_Arcade/` on the MiSTer SD card, and
   the `_alternatives/` folder alongside them if you want the other sets.
3. Provide your legally-owned `bloodbro.zip`, `skysmash.zip`, `sdgndmps.zip`
   and `dcon.zip` where the MRAs expect them (usually in `games/mame/`). The
   other Blood Bros sets also need the zip of their own set (`bloodbroj.zip`,
   `bloodbroja.zip`, `bloodbrok.zip`, `bloodbrou.zip`).

The MRAs use the standard MAME sets as they are.

**ROMs are NOT included in this repository.** You must provide them yourself.

## Repository layout

```
rm-SeibuBloodBros_MiSTer/
├── rtl/
│   ├── GundamSD/            The board: memory map, CPU node, sound section,
│   │                        CRTC, palette, video timing, pause overlay
│   │                        (savestate transport in ss/)
│   ├── Seibu/               Video shared by the four boards: tile layer, text
│   │                        layer, sprite renderer; CRT Rotate column renderer
│   │                        and camera; HDMI rotation queue
│   ├── rm68000/             rm68000: MC68000 core, DTACK generator, savestate
│   │                        sequencer
│   ├── rmZ80/               rmZ80: Z80 core
│   ├── rmYM2203/            YM2151 and YM3812 (the OPN / OPM / OPL core)
│   ├── rmOKI/               MSM6295 ADPCM
│   ├── rmSdram/             rmSdram: SDRAM controller
│   └── pll/                 Clock PLL
├── sys/                     MiSTer framework, with the CRT geometry modules
├── logo/                    Pause overlay assets (font, logo, supporter list)
├── docs/                    Screenshots, one folder per game
├── releases/                Parent MRAs, other Blood Bros sets, prebuilt RBF
├── rmSeibuBloodBros.qpf     Quartus project
├── rmSeibuBloodBros.qsf     Quartus assignments
├── rmSeibuBloodBros.sv      Top-level wrapper
├── Template.sdc             Timing constraints
├── files.qip                HDL file list
├── build_id.v               Build version stamp
├── LICENSE                  GNU GPL v3
├── AUTHORS.md               Credits and third-party licenses
└── README.md                This file
```

## Acknowledgements

- **Martin Donlon** ([wickerwaka](https://github.com/wickerwaka)) for the
  savestate infrastructure, ported from the Arcade-TaitoF2 core.
- **Sorgelig** and the **MiSTer-devel team** for the framework, the screen
  rotation and Template.
- **Carlos A. Lozano**, author of MAME's `bloodbro.cpp`, **Bryan McPhail**,
  author of `dcon.cpp`, and the **MAMEDev team** for the invaluable reference
  on the Seibu hardware: memory maps, clocks and driver behaviour.
- **Andrea Bogazzi** ([@asturur](https://github.com/asturur)) for help with the
  CRT Adjust module, and for the Power Spikes core, on which CRT Rotate with
  the graphics in SDRAM was first built.

Full list in [AUTHORS.md](AUTHORS.md).

## Support this project

If you enjoy this core and want to support its development:

- [Ko-fi](https://ko-fi.com/ibecerivideoludici) — one-time support
- [Patreon](https://www.patreon.com/IBeceriVideoludici) — monthly support
- [PayPal](https://www.paypal.me/IBeceriVideoludici) — one-time donation

## Follow

- [GitHub](https://github.com/rmonic79)
- [Twitch](https://twitch.tv/ibecerivideoludici) — live streams
- [YouTube](https://www.youtube.com/c/IBeceriVideoludici) — playlists and videos
- [X / Twitter](https://x.com/rmonic79)

## License

The core as a whole is distributed under **GNU GPL v3 or later** (see
[LICENSE](LICENSE)). Third-party files keep their original copyright and
license, listed in [AUTHORS.md](AUTHORS.md). Original ROM data is not included;
users must provide their own legally obtained copies.

Original arcade hardware and games: *Blood Bros* © TAD Corporation, 1990;
*Sky Smasher* © Nihon System, 1990; *SD Gundam Psycho Salamander no Kyoui*
© Banpresto / Bandai / Sunrise / SOTSU AGENCY, 1991; *D-Con* © Success, 1992.
