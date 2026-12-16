// SPDX-License-Identifier: GPL-3.0-or-later
/*  This file is part of GundamSD_MiSTer.

    GundamSD_MiSTer is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    GundamSD_MiSTer is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with GundamSD_MiSTer.  If not, see <http://www.gnu.org/licenses/>.

    Author: Umberto Parisi (rmonic79)
    Version: 1.0
    Date: 2026

*/

// GundamSD_main_top — SD Gundam game top: one M68000 at 10 MHz on Seibu D-Con hardware,
// the memory map with its RAMs, the sound section and the savestate.
//
// SD Gundam memory map (from MAME dcon.cpp + SD Gundam override):
//   $000000-$07FFFF  68K ROM (512KB)
//   $080000-$08BFFF  Main RAM (48KB)
//   $08C000-$08C7FF  BG  tile RAM      (2KB)
//   $08C800-$08CFFF  FG  tile RAM      (2KB)
//   $08D000-$08D7FF  MG  tile RAM      (2KB)
//   $08D800-$08E7FF  Text tile RAM     (4KB)
//   $08E800-$08F7FF  Palette RAM       (4KB, xBGR_555)
//   $08F800-$08FFFF  Sprite RAM        (2KB)
//   $09D000-$09D7FF  GFX bank select
//   $0A0000-$0A000D  Seibu sound comm (COP-style)
//   $0C0000-$0C004F  Seibu CRTC registers
//   $0E0000-$0E0001  DIP switches
//   $0E0002-$0E0003  Player inputs
//   $0E0004-$0E0005  System inputs (coin/start/service)
//
module GundamSD_main_top
(
	input  wire        clk,
	input  wire        reset,
	input  wire        pause,
	// per game (from the byte of the MRA)
	input  wire        g_alt,        // Blood Bros, Sky Smasher: SEI0210 alt, 2 layers, xBGR_444
	input  wire        g_sdg,        // SD Gundam
	input  wire        g_ss,         // Sky Smasher: IRQ 2, CRTC read_alt/write_alt
	input  wire        g_dcon,       // D-Con: sound clocks
	input  wire  [7:0] p1_input,
	input  wire  [7:0] p2_input,
	input  wire [15:0] system_input,
	input  wire [15:0] dsw_input,
	input  wire [15:0] main_rom_rdata,
	input  wire        main_rom_ready,
	input  wire        vblank_in,    // VBLANK from the video_timing (for IRQ4)
	output wire [23:0] main_rom_addr,
	output wire        main_rom_req,
	input  wire        ioctl_download,
	input  wire        ioctl_wr,
	input  wire [26:0] ioctl_addr,
	input  wire [15:0] ioctl_dout,
	output wire [15:0] xscroll_l0,
	output wire [15:0] xscroll_l1,
	output wire [15:0] yscroll_l0,
	output wire [15:0] yscroll_l1,
	output wire [15:0] xscroll_mg,
	output wire [15:0] yscroll_mg,
	output wire [15:0] ctrl_l0,
	// Palette read port (for the video pipeline)
	input  wire [10:0] pal_b_addr,
	output wire  [7:0] pal_b_r,
	output wire  [7:0] pal_b_g,
	output wire  [7:0] pal_b_b,
	// Text VRAM read port (for the renderer): address out, data back
	input  wire [10:0] text_vram_addr,
	output wire [15:0] text_vram_data,
	// BG VRAM read port
	input  wire [10:0] bg_vram_addr,
	output wire [15:0] bg_vram_data,
	// MG VRAM read port
	input  wire [10:0] mg_vram_addr,
	output wire [15:0] mg_vram_data,
	// FG VRAM read port
	input  wire [10:0] fg_vram_addr,
	output wire [15:0] fg_vram_data,
	// Sprite RAM read port (sprite scanner): one entry, the four words {w3, w2, w1, w0}
	input  wire  [8:0] spr_vram_addr,
	output wire [63:0] spr_vram_data,
	// gfx_bank_select (for the MG, written by the CPU at $9D000)
	output wire [15:0] gfx_bank,
	// HW coin/start inputs (they go via Z80 → seibu_sound coin_r)
	input  wire  [7:0] coin_input,
	// OKI ADPCM ROM bridge ↔ rmMSM6295
	output wire [17:0] oki_rom_addr,
	input  wire  [7:0] oki_rom_data,
	input  wire        oki_rom_ok,
	// OSD volumes (Q4.4)
	input  wire  [5:0] fm_vol_q44,
	input  wire  [5:0] oki_vol_q44,
	output wire signed [15:0] audio_l,
	output wire signed [15:0] audio_r,
	// Savestate: commands from savestate_ui, slot 0..15, and the DDR3 that holds the slots
	input  wire        ss_save,          // pulse
	input  wire        ss_load,          // pulse
	input  wire  [4:0] ss_slot,
	// HDMI rotation: the writes of the rotated frame (Seibu_rotate_fifo) go to the DDR3 through the game side
	// of the savestate gate. rot_ddr_hold: a savestate is in progress, nothing may be emitted
	input  wire [28:0] rot_ddr_addr,
	input  wire [63:0] rot_ddr_din,
	input  wire  [7:0] rot_ddr_be,
	input  wire        rot_ddr_we,
	output wire        rot_ddr_busy,
	output wire        rot_ddr_hold,
	// CRT Rotate camera (Seibu_rot_cam): writes of the 68000 to the work RAM, word address from 0x80000
	output wire        cam_ram_we,
	output wire [14:0] cam_ram_addr,
	output wire  [1:0] cam_ram_be,
	output wire [15:0] cam_ram_wdata,
	input  wire        DDRAM_BUSY,
	output wire  [7:0] DDRAM_BURSTCNT,
	output wire [28:0] DDRAM_ADDR,
	input  wire [63:0] DDRAM_DOUT,
	input  wire        DDRAM_DOUT_READY,
	output wire        DDRAM_RD,
	output wire [63:0] DDRAM_DIN,
	output wire  [7:0] DDRAM_BE,
	output wire        DDRAM_WE
);

// Scrolls exposed to the video stage (BG/FG/MG from the Seibu CRTC).
// SD Gundam convention: scrollX += 128 in the draw dispatcher (GundamSD.sv side).
assign xscroll_l0     = crtc_scroll_bg_x;
assign yscroll_l0     = crtc_scroll_bg_y;
assign xscroll_l1     = crtc_scroll_fg_x;
assign yscroll_l1     = crtc_scroll_fg_y;
assign xscroll_mg     = crtc_scroll_mg_x;
assign yscroll_mg     = crtc_scroll_mg_y;
// ctrl_l0 exposes layer enable + flip:
//   [0]=BG, [1]=MG, [2]=FG, [3]=Text, [4]=Spr, [5]=flip, [6]=dyn_size
assign ctrl_l0        = {9'd0, crtc_dyn_size, crtc_flip_screen,
                          crtc_layer_en_spr, crtc_layer_en_text,
                          crtc_layer_en_fg, crtc_layer_en_mg, crtc_layer_en_bg};

// ─── Savestate: one index per block of state on the ssbus ────────────────────
// The 68000 through m68k_ss_seq (stack pointer section), the RAMs through adaptors on
// their CPU port (CPU stopped during the transfer), the registers through
// auto_save_adaptor, the sound chips with their own savestate.
localparam SS_IDX_GLOBAL = 0;    // section of the 68000 savestate (m68k_ss_seq, one CPU: 2 words)
localparam SS_IDX_RAM    = 1;    // block M, work RAM (22.5K words)
localparam SS_IDX_A      = 2;    // block A
localparam SS_IDX_B      = 3;    // block B
localparam SS_IDX_C      = 4;    // block C
localparam SS_IDX_D      = 5;    // block D
localparam SS_IDX_PAL    = 6;    // palette RAM
localparam SS_IDX_F      = 7;    // block F (CPU side; the sprite shadow is copied again at every vblank)
localparam SS_IDX_REGS   = 8;    // CRTC registers + GFX bank
localparam SS_IDX_ZRAM   = 9;    // Z80 RAM
localparam SS_IDX_AMISC  = 10;   // sound registers
localparam SS_IDX_Z80    = 11;   // rmZ80 state
localparam SS_IDX_OKI    = 12;   // rmMSM6295 state
localparam SS_IDX_YM     = 13;   // YM2151 state (rmYM2203, MODEL "YM2151")
localparam SS_IDX_S      = 14;   // block S
localparam SS_IDX_OPL    = 15;   // YM3812 state (rmYM2203, MODEL "YM3812")
localparam SS_NSLAVES    = 16;
localparam SS_MS_COUNT   = 32;   // power of 2 >= SS_NSLAVES, as Darius

ssbus_if ssbus();
ssbus_if ssb[SS_NSLAVES]();

wire [511:0] crtc_ss_regs;    // the 32 CRTC registers, to the savestate
wire [512:0] ss_regs_bits;    // restored registers: GFX bank bit [512], CRTC [511:0]
wire         ss_regs_ld;      // one clock: load them

// --- VBlank-synced pause (frame-aligned, Darius2 pattern) ---
// asynchronous raw pause → registered paused_safe that changes ONLY at the rising edge
// of vblank. It aligns the pause boundary on all the modules (CPU cen, audio cen).
// The savestate pause (ss68_pause, from m68k_ss_seq) also rises at a frame boundary
// and is held for the whole savestate, as in Darius.
wire ss68_pause;
reg vblank_in_prev;
reg paused_safe_r;
always @(posedge clk) begin
	if (reset) begin
		vblank_in_prev <= 1'b0;
		paused_safe_r  <= 1'b0;
	end else begin
		vblank_in_prev <= vblank_in;
		if (ss68_pause & paused_safe_r)
			paused_safe_r <= 1'b1;                       // held for the whole savestate
		else if (vblank_in && !vblank_in_prev)
			paused_safe_r <= pause | ss68_pause;         // rise and fall only at a frame boundary
	end
end
wire paused_safe = paused_safe_r;

// end of the savestate pause: one clock, to the clock enables of the sound chips
reg  ss68_pause_d = 1'b0;
always @(posedge clk) ss68_pause_d <= reset ? 1'b0 : ss68_pause;
wire ss_restore_release = ss68_pause_d & ~ss68_pause;

// ─── Real Seibu audio: Z80 + YM2151 + OKI6295 ───────────────────────────────
GundamSD_audio_z80 #(
	.SS_IDX_ZRAM (SS_IDX_ZRAM),
	.SS_IDX_AMISC(SS_IDX_AMISC),
	.SS_IDX_Z80  (SS_IDX_Z80),
	.SS_IDX_OKI  (SS_IDX_OKI),
	.SS_IDX_YM   (SS_IDX_YM),
	.SS_IDX_OPL  (SS_IDX_OPL)
) u_audio (
	.clk(clk), .reset(reset),
	.pause(paused_safe),
	.g_sdg(g_sdg), .g_dcon(g_dcon),
	.ioctl_download(ioctl_download), .ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
	.snd_cs(snd_cs),
	.snd_addr(snd_addr),
	.snd_wr(snd_wr),
	.snd_wdata(snd_wdata),
	.snd_rdata(snd_rdata),
	.coin_input(coin_input),
	.oki_rom_addr(oki_rom_addr),
	.oki_rom_data(oki_rom_data),
	.oki_rom_ok(oki_rom_ok),
	.fm_vol_q44(fm_vol_q44),
	.oki_vol_q44(oki_vol_q44),
	.audio_l(audio_l), .audio_r(audio_r),
	.ss_zram(ssb[SS_IDX_ZRAM]),
	.ss_amisc(ssb[SS_IDX_AMISC]),
	.ss_z80(ssb[SS_IDX_Z80]),
	.ss_oki(ssb[SS_IDX_OKI]),
	.ss_ym(ssb[SS_IDX_YM]),
	.ss_opl(ssb[SS_IDX_OPL]),
	.ss_restore_release(ss_restore_release)
);

// ─── 68000 main ──────────────────────────────────────────────────────────────
// CPU clock: 10 MHz from the 48 MHz clk_sys, num/den = 5/24
wire [6:0] clk_num = 7'd5;
wire [7:0] clk_den = 8'd24;

wire [23:0] cpu_addr;
wire        cpu_asn;
wire        cpu_rnw;
wire [1:0]  cpu_dsn;
wire [15:0] cpu_dout;
wire [15:0] cpu_din;
wire        cpu_cs;
wire        cpu_busy;
wire        cpu_iack;

// VBLANK IRQ4 — MAME dcon.cpp: m_maincpu->set_vblank_int(irq4_line_hold)
// Rising edge of vblank → assert IRQ4 pending; IACK of level 4 → clear.
// IRQ level 4 → ipl_n = ~4 = 3'b011. Only the acknowledge of level 4 clears it (the
// level is on A3..A1 of the IACK cycle: 4 = 100, the savestate's 7 = 111), so the
// IRQ7 of the savestate does not lose a pending IRQ4 (as in Darius).
// Sky Smasher: level 2 (MAME skysmash irq2_line_hold); the acknowledge of that level clears it.
wire [2:0] irq_lvl = g_ss ? 3'd2 : 3'd4;
wire vblank_area = vblank_in;
reg  vblank_prev;
reg  main_irq4_pending;
always @(posedge clk) begin
	if (reset) begin
		vblank_prev       <= 1'b0;
		main_irq4_pending <= 1'b0;
	end else begin
		vblank_prev <= vblank_area;
		if (vblank_area && !vblank_prev)           main_irq4_pending <= 1'b1;
		if (cpu_iack && (cpu_addr[3:1] == irq_lvl)) main_irq4_pending <= 1'b0;
	end
end
wire [2:0] ipl_n = main_irq4_pending ? ~irq_lvl : 3'b111;

// Savestate of the 68000: m68k_ss_seq (below) replaces the read data and the IPL of the
// CPU and drives its pause and reset; here the multiplexers, as in Darius.
wire [2:0]  main_fc;
wire        ss68_exec, ss68_ovr, ss68_ssp, ss68_i7, ss68_hide, ss68_srst;
wire [15:0] ss68_word, ss68_sec_word;
wire        main_cenb;   // phi2 of the CPU after the pause: hidden sample of level 7 of the savestate

GundamSD_cpu_node u_cpu (
	.clk(clk),
	.reset(reset),
	.soft_reset(ss68_srst),
	.halt_n(~(paused_safe & ~ss68_exec)),
	.clk_num(clk_num),
	.clk_den(clk_den),
	.ipl_n(ss68_i7 ? 3'b000 : (ss68_hide ? 3'b111 : ipl_n)),
	.bus_din(ss68_ovr ? (ss68_ssp ? ss68_sec_word : ss68_word) : cpu_din),
	.bus_cs(cpu_cs),
	.bus_busy(cpu_busy),
	.bus_addr(cpu_addr),
	.bus_asn(cpu_asn),
	.bus_rnw(cpu_rnw),
	.bus_dsn(cpu_dsn),
	.bus_dout(cpu_dout),
	.fc(main_fc),
	.iack(cpu_iack),
	.cenb(main_cenb)
);

// ─── Memory map (FSM TXN for BRAM read latency) ─────────────────────────────
// BRAM wires
wire [15:0] ram_rdata, s_rdata, a_rdata, b_rdata, c_rdata, d_rdata, pal_rdata, f_rdata;
wire        ram_we, s_we, a_we, b_we, c_we, d_we, pal_we, f_we;
wire [10:0] map_vram_addr;   // bus_addr[11:1]: every block of the RAM area
wire [15:0] map_vram_wdata;
wire  [1:0] map_vram_be;
wire [14:0] map_ram_addr;
wire [15:0] map_ram_wdata;
wire  [1:0] map_ram_be;

// CRTC
wire        crtc_cs, crtc_wr, crtc_rd;
wire  [6:1] crtc_addr;
wire [15:0] crtc_rdata;
wire        crtc_layer_en_bg, crtc_layer_en_mg, crtc_layer_en_fg, crtc_layer_en_text, crtc_layer_en_spr;
wire [15:0] crtc_scroll_bg_x, crtc_scroll_bg_y;
wire [15:0] crtc_scroll_mg_x, crtc_scroll_mg_y;
wire [15:0] crtc_scroll_fg_x, crtc_scroll_fg_y;
wire        crtc_flip_screen, crtc_dyn_size;

// Sound comm bus: driven by the real audio Z80 (GundamSD_audio_z80).
wire        snd_cs, snd_wr;
wire  [3:1] snd_addr;
wire [15:0] snd_wdata;
wire [15:0] snd_rdata;

// Memory map module
GundamSD_maincpu_map u_map (
	.clk            (clk),
	.reset          (reset),
	.bus_addr       (cpu_addr),
	.bus_asn        (cpu_asn),
	.bus_rnw        (cpu_rnw),
	.bus_dsn        (cpu_dsn),
	.bus_wdata      (cpu_dout),
	.bus_rdata      (cpu_din),
	.bus_cs         (cpu_cs),
	.bus_busy       (cpu_busy),
	.p1_input       (p1_input),
	.p2_input       (p2_input),
	.system_input   (system_input),
	.dsw_input      (dsw_input),
	.main_rom_rdata (main_rom_rdata),
	.main_rom_ready (main_rom_ready),
	.main_rom_addr  (main_rom_addr),
	.main_rom_req   (main_rom_req),
	.has_gfxbank    (~g_alt),
	.ram_rdata      (ram_rdata),
	.ram_we         (ram_we),
	.ram_addr       (map_ram_addr),
	.ram_wdata      (map_ram_wdata),
	.ram_be         (map_ram_be),
	.s_rdata        (s_rdata),
	.s_we           (s_we),
	.a_rdata        (a_rdata),
	.a_we           (a_we),
	.b_rdata        (b_rdata),
	.b_we           (b_we),
	.c_rdata        (c_rdata),
	.c_we           (c_we),
	.d_rdata        (d_rdata),
	.d_we           (d_we),
	.pal_rdata      (pal_rdata),
	.pal_we         (pal_we),
	.f_rdata        (f_rdata),
	.f_we           (f_we),
	.vram_addr      (map_vram_addr),
	.vram_wdata     (map_vram_wdata),
	.vram_be        (map_vram_be),
	.crtc_cs        (crtc_cs),
	.crtc_wr        (crtc_wr),
	.crtc_rd        (crtc_rd),
	.crtc_addr      (crtc_addr),
	.crtc_rdata     (crtc_rdata),
	.gfx_bank       (gfx_bank),
	.ss_gfx_bank_in (ss_regs_bits[512]),
	.ss_regs_ld     (ss_regs_ld),
	.snd_cs         (snd_cs),
	.snd_wr         (snd_wr),
	.snd_addr       (snd_addr),
	.snd_wdata      (snd_wdata),
	.snd_rdata      (snd_rdata)
);

// ─── RAM blocks ──────────────────────────────────────────────────────────────
// Each RAM has a savestate adaptor in front of its CPU port: during the transfer
// (CPU stopped) the adaptor drives address, data and byte writes and reads the data.
// Blocks by address (GundamSD_maincpu_map); the video reads them where the game keeps its layers:
//   BG: A in every game. FG: B (D-Con, SD Gundam) or C (Blood Bros, Sky Smasher). MG: C.
//   Text: D. Sprites: F (D-Con, SD Gundam) or S (Blood Bros, Sky Smasher), through the shadow below.

// Block M, work RAM $080000-$08AFFF: 22528 words; the adaptor covers 32K, its writes above are dropped
wire [14:0] ram_a;
wire [15:0] ram_d;
wire        ram_wl, ram_wh;
ss_ram16_adaptor #(.WIDTHAD(15), .SS_IDX(SS_IDX_RAM)) u_ss_ram (
	.clk(clk), .we_lo_in(ram_we & map_ram_be[0]), .we_hi_in(ram_we & map_ram_be[1]),
	.addr_in(map_ram_addr), .wdata_in(map_ram_wdata),
	.we_lo_out(ram_wl), .we_hi_out(ram_wh), .addr_out(ram_a), .wdata_out(ram_d),
	.q_in(ram_rdata), .ssbus(ssb[SS_IDX_RAM])
);
GundamSD_ram_44k u_main_ram (
	.clk(clk), .addr(ram_a), .din(ram_d), .dout(ram_rdata),
	.we((ram_wl | ram_wh) & (ram_a < 15'd22528)), .be({ram_wh, ram_wl})
);

// Block S, $08B000-$08BFFF, 2K words: video port to the sprite shadow copy (Blood Bros, Sky Smasher)
wire [10:0] s_a;   wire [15:0] s_d;   wire s_wl, s_wh;
wire [10:0] s_vid_addr;   wire [15:0] s_vid_data;
ss_ram16_adaptor #(.WIDTHAD(11), .SS_IDX(SS_IDX_S)) u_ss_s (
	.clk(clk), .we_lo_in(s_we & map_vram_be[0]), .we_hi_in(s_we & map_vram_be[1]),
	.addr_in(map_vram_addr), .wdata_in(map_vram_wdata),
	.we_lo_out(s_wl), .we_hi_out(s_wh), .addr_out(s_a), .wdata_out(s_d),
	.q_in(s_rdata), .ssbus(ssb[SS_IDX_S])
);
GundamSD_vram_dp #(.AW(11)) u_s_ram (
	.clk(clk), .a_we(s_wl | s_wh), .a_be({s_wh, s_wl}),
	.a_addr(s_a), .a_din(s_d), .a_dout(s_rdata),
	.b_addr(s_vid_addr), .b_dout(s_vid_data)
);

// Block A, $08C000-$08C7FF, 1K words: BG
wire [9:0] a_a;   wire [15:0] a_d;   wire a_wl, a_wh;
ss_ram16_adaptor #(.WIDTHAD(10), .SS_IDX(SS_IDX_A)) u_ss_a (
	.clk(clk), .we_lo_in(a_we & map_vram_be[0]), .we_hi_in(a_we & map_vram_be[1]),
	.addr_in(map_vram_addr[9:0]), .wdata_in(map_vram_wdata),
	.we_lo_out(a_wl), .we_hi_out(a_wh), .addr_out(a_a), .wdata_out(a_d),
	.q_in(a_rdata), .ssbus(ssb[SS_IDX_A])
);
GundamSD_vram_dp #(.AW(10)) u_a_ram (
	.clk(clk), .a_we(a_wl | a_wh), .a_be({a_wh, a_wl}),
	.a_addr(a_a), .a_din(a_d), .a_dout(a_rdata),
	.b_addr(bg_vram_addr[9:0]), .b_dout(bg_vram_data)
);

// Block B, $08C800-$08CFFF, 1K words: FG of D-Con and SD Gundam
wire [9:0] b_a;   wire [15:0] b_d;   wire b_wl, b_wh;
wire [15:0] b_vid_data;
ss_ram16_adaptor #(.WIDTHAD(10), .SS_IDX(SS_IDX_B)) u_ss_b (
	.clk(clk), .we_lo_in(b_we & map_vram_be[0]), .we_hi_in(b_we & map_vram_be[1]),
	.addr_in(map_vram_addr[9:0]), .wdata_in(map_vram_wdata),
	.we_lo_out(b_wl), .we_hi_out(b_wh), .addr_out(b_a), .wdata_out(b_d),
	.q_in(b_rdata), .ssbus(ssb[SS_IDX_B])
);
GundamSD_vram_dp #(.AW(10)) u_b_ram (
	.clk(clk), .a_we(b_wl | b_wh), .a_be({b_wh, b_wl}),
	.a_addr(b_a), .a_din(b_d), .a_dout(b_rdata),
	.b_addr(fg_vram_addr[9:0]), .b_dout(b_vid_data)
);

// Block C, $08D000-$08D7FF, 1K words: MG of D-Con and SD Gundam, FG of Blood Bros and Sky Smasher
wire [9:0] c_a;   wire [15:0] c_d;   wire c_wl, c_wh;
wire [15:0] c_vid_data;
ss_ram16_adaptor #(.WIDTHAD(10), .SS_IDX(SS_IDX_C)) u_ss_c (
	.clk(clk), .we_lo_in(c_we & map_vram_be[0]), .we_hi_in(c_we & map_vram_be[1]),
	.addr_in(map_vram_addr[9:0]), .wdata_in(map_vram_wdata),
	.we_lo_out(c_wl), .we_hi_out(c_wh), .addr_out(c_a), .wdata_out(c_d),
	.q_in(c_rdata), .ssbus(ssb[SS_IDX_C])
);
GundamSD_vram_dp #(.AW(10)) u_c_ram (
	.clk(clk), .a_we(c_wl | c_wh), .a_be({c_wh, c_wl}),
	.a_addr(c_a), .a_din(c_d), .a_dout(c_rdata),
	.b_addr(g_alt ? fg_vram_addr[9:0] : mg_vram_addr[9:0]), .b_dout(c_vid_data)
);
assign fg_vram_data = g_alt ? c_vid_data : b_vid_data;
assign mg_vram_data = c_vid_data;

// Block D, $08D800-$08E7FF, 2K words: text. bus_addr[11:1] is $400 at $08D800: XOR $400 so that
// RAM[N] is word N of the text map.
wire [10:0] d_a;   wire [15:0] d_d;   wire d_wl, d_wh;
ss_ram16_adaptor #(.WIDTHAD(11), .SS_IDX(SS_IDX_D)) u_ss_d (
	.clk(clk), .we_lo_in(d_we & map_vram_be[0]), .we_hi_in(d_we & map_vram_be[1]),
	.addr_in(map_vram_addr ^ 11'h400), .wdata_in(map_vram_wdata),
	.we_lo_out(d_wl), .we_hi_out(d_wh), .addr_out(d_a), .wdata_out(d_d),
	.q_in(d_rdata), .ssbus(ssb[SS_IDX_D])
);
GundamSD_vram_dp #(.AW(11)) u_d_ram (
	.clk(clk), .a_we(d_wl | d_wh), .a_be({d_wh, d_wl}),
	.a_addr(d_a), .a_din(d_d), .a_dout(d_rdata),
	.b_addr(text_vram_addr), .b_dout(text_vram_data)
);

// Palette: $08E800-$08F7FF (2K words); XOR $400 on the CPU side as block D, so that RAM[N] is
// MAME palette[N] and the renderers pass the MAME pen index.
wire [10:0] pal_a;
wire [15:0] pal_d;
wire        pal_wl, pal_wh;
ss_ram16_adaptor #(.WIDTHAD(11), .SS_IDX(SS_IDX_PAL)) u_ss_pal (
	.clk(clk), .we_lo_in(pal_we & map_vram_be[0]), .we_hi_in(pal_we & map_vram_be[1]),
	.addr_in(map_vram_addr ^ 11'h400), .wdata_in(map_vram_wdata),
	.we_lo_out(pal_wl), .we_hi_out(pal_wh), .addr_out(pal_a), .wdata_out(pal_d),
	.q_in(pal_rdata), .ssbus(ssb[SS_IDX_PAL])
);
GundamSD_palette u_pal (
	.clk(clk),
	.fmt444(g_alt),
	.a_we(pal_wl | pal_wh), .a_be({pal_wh, pal_wl}),
	.a_addr(pal_a),
	.a_din(pal_d), .a_dout(pal_rdata),
	.b_addr(pal_b_addr),
	.b_r(pal_b_r), .b_g(pal_b_g), .b_b(pal_b_b)
);

// Block F, $08F800-$08FFFF, 1K words: sprite RAM of D-Con and SD Gundam
wire [9:0] f_a;   wire [15:0] f_d;   wire f_wl, f_wh;
wire [9:0] f_vid_addr;   wire [15:0] f_vid_data;
ss_ram16_adaptor #(.WIDTHAD(10), .SS_IDX(SS_IDX_F)) u_ss_f (
	.clk(clk), .we_lo_in(f_we & map_vram_be[0]), .we_hi_in(f_we & map_vram_be[1]),
	.addr_in(map_vram_addr[9:0]), .wdata_in(map_vram_wdata),
	.we_lo_out(f_wl), .we_hi_out(f_wh), .addr_out(f_a), .wdata_out(f_d),
	.q_in(f_rdata), .ssbus(ssb[SS_IDX_F])
);
GundamSD_vram_dp #(.AW(10)) u_f_ram (
	.clk(clk), .a_we(f_wl | f_wh), .a_be({f_wh, f_wl}),
	.a_addr(f_a), .a_din(f_d), .a_dout(f_rdata),
	.b_addr(f_vid_addr), .b_dout(f_vid_data)
);

// ─── Sprite shadow ───────────────────────────────────────────────────────────
// At the rising edge of vblank the sprite RAM of the game (F: 1024 words, or S: 2048 words) is copied
// into the shadow the scanner reads (the DMA of the Seibu sprite chip). The shadow is four RAMs of
// 512 x 16, one per word of an entry: word i goes to RAM i[1:0] at entry i[10:2], so the scanner
// reads a whole entry in one read.
//   cnt = 0..N-1: source address cnt; data one clock later, written to the shadow at cnt-1.
reg  [11:0] spr_copy_cnt = 12'd4095;   // idle: > N
reg         vblank_d = 1'b0;
wire [11:0] spr_copy_n      = g_alt ? 12'd2048 : 12'd1024;
wire        spr_copy_active = (spr_copy_cnt <= spr_copy_n);
wire [10:0] spr_copy_dst    = spr_copy_cnt[10:0] - 11'd1;
wire        spr_copy_we     = spr_copy_active && (spr_copy_cnt != 12'd0);
wire [15:0] spr_copy_data   = g_alt ? s_vid_data : f_vid_data;
assign s_vid_addr = spr_copy_cnt[10:0];
assign f_vid_addr = spr_copy_cnt[9:0];

always @(posedge clk) begin
	vblank_d <= vblank_in;
	if (reset)                         spr_copy_cnt <= 12'd4095;
	else if (vblank_in && !vblank_d)   spr_copy_cnt <= 12'd0;
	else if (spr_copy_active)          spr_copy_cnt <= spr_copy_cnt + 12'd1;
end

(* ramstyle = "M10K,no_rw_check" *) reg [15:0] spr_sh0 [0:511];
(* ramstyle = "M10K,no_rw_check" *) reg [15:0] spr_sh1 [0:511];
(* ramstyle = "M10K,no_rw_check" *) reg [15:0] spr_sh2 [0:511];
(* ramstyle = "M10K,no_rw_check" *) reg [15:0] spr_sh3 [0:511];
reg [15:0] spr_sh0_q, spr_sh1_q, spr_sh2_q, spr_sh3_q;
// synthesis translate_off
integer shadow_init_i;
initial begin
	for (shadow_init_i = 0; shadow_init_i < 512; shadow_init_i = shadow_init_i + 1) begin
		spr_sh0[shadow_init_i] = 16'h0000; spr_sh1[shadow_init_i] = 16'h0000;
		spr_sh2[shadow_init_i] = 16'h0000; spr_sh3[shadow_init_i] = 16'h0000;
	end
end
// synthesis translate_on
always @(posedge clk) if (spr_copy_we && spr_copy_dst[1:0] == 2'd0) spr_sh0[spr_copy_dst[10:2]] <= spr_copy_data;
always @(posedge clk) if (spr_copy_we && spr_copy_dst[1:0] == 2'd1) spr_sh1[spr_copy_dst[10:2]] <= spr_copy_data;
always @(posedge clk) if (spr_copy_we && spr_copy_dst[1:0] == 2'd2) spr_sh2[spr_copy_dst[10:2]] <= spr_copy_data;
always @(posedge clk) if (spr_copy_we && spr_copy_dst[1:0] == 2'd3) spr_sh3[spr_copy_dst[10:2]] <= spr_copy_data;
always @(posedge clk) spr_sh0_q <= spr_sh0[spr_vram_addr];
always @(posedge clk) spr_sh1_q <= spr_sh1[spr_vram_addr];
always @(posedge clk) spr_sh2_q <= spr_sh2[spr_vram_addr];
always @(posedge clk) spr_sh3_q <= spr_sh3[spr_vram_addr];
assign spr_vram_data = {spr_sh3_q, spr_sh2_q, spr_sh1_q, spr_sh0_q};

// ─── Seibu CRTC ──────────────────────────────────────────────────────────────
GundamSD_seibu_crtc u_crtc (
	.clk(clk), .reset(reset),
	.alt_addr(g_ss),
	.cs(crtc_cs), .wr(crtc_wr), .rd(crtc_rd),
	.addr(crtc_addr), .dsn(cpu_dsn), .wdata(cpu_dout),
	.rdata(crtc_rdata),
	.layer_en_bg(crtc_layer_en_bg), .layer_en_mg(crtc_layer_en_mg),
	.layer_en_fg(crtc_layer_en_fg), .layer_en_text(crtc_layer_en_text),
	.layer_en_spr(crtc_layer_en_spr),
	.scroll_bg_x(crtc_scroll_bg_x), .scroll_bg_y(crtc_scroll_bg_y),
	.scroll_mg_x(crtc_scroll_mg_x), .scroll_mg_y(crtc_scroll_mg_y),
	.scroll_fg_x(crtc_scroll_fg_x), .scroll_fg_y(crtc_scroll_fg_y),
	.flip_screen(crtc_flip_screen), .dyn_layer_size(crtc_dyn_size),
	.ss_regs_out(crtc_ss_regs), .ss_regs_in(ss_regs_bits[511:0]), .ss_regs_ld(ss_regs_ld)
);

// ─── Savestate ───────────────────────────────────────────────────────────────
// Registers: GFX bank bit [512], the 32 CRTC registers [511:0]
auto_save_adaptor #(.N_BITS(513), .SS_IDX(SS_IDX_REGS)) u_ss_regs (
	.clk(clk), .ssbus(ssb[SS_IDX_REGS]),
	.bits_in({gfx_bank[12], crtc_ss_regs}),
	.bits_out(ss_regs_bits),
	.bits_wr(ss_regs_ld)
);

// The 68000: m68k_ss_seq (rm68000 docs/external-savestate.md), one CPU. Handler window at
// FF0000 and scratch at FF0040: outside the map of the game, which answers there with DTACK
// and drops the writes.
wire        ss_do_save, ss_do_load;
reg         ss_do_save_q = 1'b0, ss_do_load_q = 1'b0;   // start pulses from a flop (as Darius)
always @(posedge clk) begin
	if (reset) begin ss_do_save_q <= 1'b0; ss_do_load_q <= 1'b0; end
	else begin ss_do_save_q <= ss_do_save; ss_do_load_q <= ss_do_load; end
end
wire        ss_busy;
wire        ss_slot_empty;     // slot never written: m68k_ss_seq does not restart the CPU
wire        ss68_sec_rd, ss68_sec_wr;
wire [15:0] ss68_sec_wdata;

m68k_ss_seq #(.N(1), .WIN_BASE(24'hFF0000), .H_SCR(24'hFF0040)) u_ss68k (
	.clk(clk), .rst(reset),
	.ss_save(ss_save), .ss_load(ss_load), .paused(paused_safe), .ss_busy(ss_busy), .slot_empty(ss_slot_empty),
	.ss_pause(ss68_pause), .ss_mem_write(ss_do_save), .ss_mem_read(ss_do_load),
	.sec_word(ss68_sec_word), .sec_rd(ss68_sec_rd), .sec_wr(ss68_sec_wr), .sec_wdata(ss68_sec_wdata),
	.cpu_as_n(cpu_asn),
	.cpu_rw(cpu_rnw),
	.cpu_fc(main_fc),
	.cpu_dout(cpu_dout),
	.cpu_in_reset(reset),
	.cpu_cenb(main_cenb),
	.cpu_exec(ss68_exec), .cpu_ovr(ss68_ovr), .cpu_sspsel(ss68_ssp),
	.cpu_word(ss68_word), .cpu_ipl7(ss68_i7), .cpu_iplhide(ss68_hide),
	.cpu_soft_reset(ss68_srst),
	.state_o(), .phase_o(), .cpu_sel_o()
);

// section of the 68000 savestate: 2 words (SSP high and low) for one CPU
ss68_sec_slave #(.SS_IDX(SS_IDX_GLOBAL), .N_WORDS(2)) u_ss68k_sec (
	.clk(clk), .ssbus(ssb[SS_IDX_GLOBAL]),
	.word(ss68_sec_word), .rd(ss68_sec_rd), .wr(ss68_sec_wr), .wdata(ss68_sec_wdata)
);

// DDR3: the savestate and, on the game side of the gate, the rotated frame of the HDMI rotation
ddr_if ss_ddr();
wire ss_ddr_grant, ss_ddr_hold;
wire ss_tx_inflight = ss_ddr.read | ss_ddr.write;

ss_ddr_gate #(.AW(29), .DRAIN_TH(3)) u_ss_ddr_gate (
	.clk             (clk),
	.reset           (reset),
	.ss_busy         (ss_busy),
	.ss_tx_inflight  (ss_tx_inflight),
	.game_burstcnt   (8'd1),
	.game_addr       (rot_ddr_addr),
	.game_rd         (1'b0),
	.game_din        (rot_ddr_din),
	.game_be         (rot_ddr_be),
	.game_we         (rot_ddr_we),
	.ss_burstcnt     (ss_ddr.burstcnt),
	.ss_addr         (ss_ddr.addr[31:3]),
	.ss_rd           (ss_ddr.read),
	.ss_din          (ss_ddr.wdata),
	.ss_be           (ss_ddr.byteenable),
	.ss_we           (ss_ddr.write),
	.DDRAM_BUSY      (DDRAM_BUSY),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY),
	.DDRAM_BURSTCNT  (DDRAM_BURSTCNT),
	.DDRAM_ADDR      (DDRAM_ADDR),
	.DDRAM_RD        (DDRAM_RD),
	.DDRAM_DIN       (DDRAM_DIN),
	.DDRAM_BE        (DDRAM_BE),
	.DDRAM_WE        (DDRAM_WE),
	.ss_hold         (ss_ddr_hold),
	.ss_ddr_grant    (ss_ddr_grant)
);
assign rot_ddr_hold = ss_ddr_hold | ss_ddr_grant;
assign cam_ram_we    = ram_we;
assign cam_ram_addr  = map_ram_addr;
assign cam_ram_be    = map_ram_be;
assign cam_ram_wdata = map_ram_wdata;
assign rot_ddr_busy = DDRAM_BUSY | rot_ddr_hold;

assign ss_ddr.rdata       = DDRAM_DOUT;
assign ss_ddr.rdata_ready = ss_ddr_grant & DDRAM_DOUT_READY;
assign ss_ddr.busy        = ~ss_ddr_grant | DDRAM_BUSY;

// the slaves on one bus, the master streams them to and from the DDR3
ssbus_mux #(.COUNT(SS_NSLAVES)) ss_mux (
	.clk     (clk),
	.slave   (ssbus),
	.masters (ssb)
);

save_state_data #(.COUNT(SS_MS_COUNT)) u_save_state (
	.clk        (clk),
	.reset      (reset),
	.ddr        (ss_ddr),
	.read_start (ss_do_load_q),
	.write_start(ss_do_save_q),
	.index      (ss_slot),
	.busy       (ss_busy),
	.slot_empty (ss_slot_empty),
	.ssbus      (ssbus)
);

endmodule


// ─── BRAM helper: 44KB work RAM (22.5Kw × 16, byte-enable) ───────────────────
// Darius2 pattern: initial begin clears the BRAM at power-on to avoid garbage
// after a core switch (state left by the previous core in the physical M10Ks).
module GundamSD_ram_44k (
	input  wire        clk,
	input  wire [14:0] addr,
	input  wire [15:0] din,
	output reg  [15:0] dout,
	input  wire        we,
	input  wire  [1:0] be     // be[1]=high byte, be[0]=low byte
);
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_hi [0:22527];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_lo [0:22527];
	// synthesis translate_off
	integer i;
	initial begin
		for (i = 0; i < 22528; i = i + 1) begin
			mem_hi[i] = 8'h00;
			mem_lo[i] = 8'h00;
		end
	end
	// synthesis translate_on
	always @(posedge clk) begin
		if (we & be[1]) mem_hi[addr] <= din[15:8];
		if (we & be[0]) mem_lo[addr] <= din[7:0];
		dout <= {mem_hi[addr], mem_lo[addr]};
	end
endmodule


// ─── BRAM helper: video word RAM true dual-port (CPU + renderer) ─────────────
module GundamSD_vram_dp #(parameter AW = 11) (
	input  wire           clk,
	// Port A (CPU): RW byte-enabled
	input  wire           a_we,
	input  wire     [1:0] a_be,
	input  wire [AW-1:0]  a_addr,
	input  wire    [15:0] a_din,
	output reg     [15:0] a_dout,
	// Port B (renderer): RO
	input  wire [AW-1:0]  b_addr,
	output reg     [15:0] b_dout
);
	localparam DEPTH = 1 << AW;
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_hi [0:DEPTH-1];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] mem_lo [0:DEPTH-1];
	// synthesis translate_off
	integer i;
	initial begin
		for (i = 0; i < DEPTH; i = i + 1) begin
			mem_hi[i] = 8'h00;
			mem_lo[i] = 8'h00;
		end
	end
	// synthesis translate_on
	always @(posedge clk) begin
		// Port A
		if (a_we & a_be[1]) mem_hi[a_addr] <= a_din[15:8];
		if (a_we & a_be[0]) mem_lo[a_addr] <= a_din[7:0];
		a_dout <= {mem_hi[a_addr], mem_lo[a_addr]};
		// Port B
		b_dout <= {mem_hi[b_addr], mem_lo[b_addr]};
	end
endmodule
