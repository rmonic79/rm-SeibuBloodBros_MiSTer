# Authors and Credits

## rm Seibu Blood Bros core

**Author**: Umberto Parisi ([rmonic79](https://github.com/rmonic79))

The original RTL source files for the board logic (under `rtl/GundamSD/`,
except the third-party files listed below) and for the video shared by the four
boards (under `rtl/Seibu/`) are copyright Umberto Parisi and distributed under
GNU GPL v3 or later. The project wrapper `rmSeibuBloodBros.sv` is by Umberto
Parisi, derived from the MiSTer core template by Sorgelig (MiSTer-devel).

## Own components

The processors, the sound chips and the SDRAM controller are separate projects
by the same author.

| Component | Folder | Repository |
|-----------|--------|------------|
| **rm68000** — MC68000 core, DTACK generator, external savestate | `rtl/rm68000/` | [rmonic79/rm68000](https://github.com/rmonic79/rm68000) |
| **rmZ80** — Z80 core | `rtl/rmZ80/` | [rmonic79/rmZ80](https://github.com/rmonic79/rmZ80) |
| **rmSdram** — SDRAM controller | `rtl/rmSdram/` | [rmonic79/rmSdram_MiSTer](https://github.com/rmonic79/rmSdram_MiSTer) |
| **YM2151** and **YM3812** — FM synthesizers (OPN / OPM / OPL core) | `rtl/rmYM2203/` | [rmonic79/rmYamahaFM](https://github.com/rmonic79/rmYamahaFM) |
| **MSM6295** — ADPCM sample player | `rtl/rmOKI/` | [rmonic79/rmOKI_MSM_ADPCM](https://github.com/rmonic79/rmOKI_MSM_ADPCM) |
| **CRT Adjust / CRT V-Size** — analog geometry modules | `sys/crt_adjust_sys.sv`, `sys/crt_vsize.sv` | — |
| **CRT Rotate** — column renderer and camera for the vertical game | `rtl/Seibu/Seibu_video_rot.sv`, `rtl/Seibu/Seibu_rot_cam.sv` | — |

## Third-party components

All third-party sources retain their original copyright and license. The core
as a whole is distributed under **GNU GPL v3 or later**.

| Component | Author | Project | License |
|-----------|--------|---------|---------|
| **Savestate infrastructure** — ssbus, memory_stream, save state adaptors (`rtl/GundamSD/ss/savestate.sv`, `savestate_ddr.sv`, `savestate_ram.sv`, `savestate_ui.sv`, `memory_stream.sv`; adapted by Umberto Parisi) | Martin Donlon ([wickerwaka](https://github.com/wickerwaka)) | [wickerwaka/Arcade-TaitoF2_MiSTer](https://github.com/wickerwaka/Arcade-TaitoF2_MiSTer) | GPL-3 |
| **sys/ framework** — MiSTer HPS/IO, OSD, video scaler, screen rotation, audio (with the CRT modules above added by Umberto Parisi) | Sorgelig (Alexey Melnikov) / MiSTer-devel, with files by Till Harbaum, Ludvig Strigeus, TEMLIB (`ascal.vhd`), Ultra-Embedded (`spdif.v`), bellwood420, Kitrinx, Grabulosaure, Mike Simone; Intel/Altera generated PLL files | [MiSTer-devel/Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer) | per file: GPL-2.0-or-later, GPL-3.0-or-later, LGPL-3.0-or-later (`sd_card.sv`), TEMLIB free-use notice (`ascal.vhd`), Intel license (`pll_cfg/`) |

## Contributors

- **Andrea Bogazzi** ([@asturur](https://github.com/asturur)) — help with the CRT
  Adjust implementation (`sys/crt_adjust_sys.sv`). CRT Rotate with the graphics
  in SDRAM was first built on his Power Spikes core.

## Reference

- **The arcade boards** — *Blood Bros* (TAD Corporation, 1990), *Sky Smasher*
  (Nihon System, 1990), *SD Gundam Psycho Salamander no Kyoui* (Banpresto /
  Bandai, 1991, Seibu PB91008) and *D-Con* (Success, 1992), all on Seibu
  hardware. This FPGA core is a reimplementation from the MAME source code
  (`seibu/bloodbro.cpp`, `seibu/dcon.cpp`, `seibu/seibu_crtc.cpp`,
  `seibu/seibusound.cpp`) and from the disassembly of the program ROMs. ROMs
  are **not** included and must be provided by the user.
- **MAME project** — invaluable reference for memory maps, timing, and driver
  behavior: `bloodbro.cpp` by Carlos A. Lozano, `dcon.cpp` by Bryan McPhail.
  [mamedev/mame](https://github.com/mamedev/mame)
