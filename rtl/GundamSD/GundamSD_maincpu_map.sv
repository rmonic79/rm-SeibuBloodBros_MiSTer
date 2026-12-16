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

/*  Main CPU memory map of the Seibu games of the core (MAME dcon.cpp, bloodbro.cpp).

    The address space is the same in every game; the RAM in $080000-$08FFFF is split here into
    blocks by address, each one RAM of its own, the same in every game. What a block holds depends on
    the game, and the video reads each block where the game keeps a layer:

      block  address            size   D-Con, SD Gundam        Blood Bros, Sky Smasher
      M      $080000-$08AFFF    44 KB  work RAM                work RAM
      S      $08B000-$08BFFF     4 KB  work RAM                sprite RAM (512 entries)
      A      $08C000-$08C7FF     2 KB  BG tiles                BG tiles (first 1 KB) + RAM
      B      $08C800-$08CFFF     2 KB  FG tiles                RAM
      C      $08D000-$08D7FF     2 KB  MG tiles                FG tiles (first 1 KB) + RAM
      D      $08D800-$08E7FF     4 KB  text tiles              text tiles (first 2 KB) + RAM
      P      $08E800-$08F7FF     4 KB  palette                 palette
      F      $08F800-$08FFFF     2 KB  sprite RAM (256 ent.)   RAM

      $000000-$07FFFF  ROM (SDRAM, through the cache)
      $09D000-$09D7FF  GFX bank select (D-Con, SD Gundam only)
      $0A0000-$0A000D  Seibu sound system
      $0C0000-$0C004F  Seibu CRTC
      $0E0000          DIP switches, $0E0002 players, $0E0004 system

    Every RAM access goes IDLE -> WAIT (one clock of RAM latency) -> DONE; ROM: busy until ready.
*/
module GundamSD_maincpu_map (
	input  wire        clk,
	input  wire        reset,
	// CPU bus (from the cpu_node)
	input  wire [23:0] bus_addr,
	input  wire        bus_asn,
	input  wire        bus_rnw,
	input  wire  [1:0] bus_dsn,
	input  wire [15:0] bus_wdata,
	output reg  [15:0] bus_rdata,
	output reg         bus_cs,
	output reg         bus_busy,
	// Inputs
	input  wire  [7:0] p1_input,
	input  wire  [7:0] p2_input,
	input  wire [15:0] system_input,
	input  wire [15:0] dsw_input,
	// Main ROM (SDRAM bridge)
	input  wire [15:0] main_rom_rdata,
	input  wire        main_rom_ready,
	output wire [23:0] main_rom_addr,
	output wire        main_rom_req,
	// per game
	input  wire        has_gfxbank,  // D-Con, SD Gundam
	// Block M: work RAM
	input  wire [15:0] ram_rdata,
	output wire        ram_we,
	output wire [14:0] ram_addr,
	output wire [15:0] ram_wdata,
	output wire  [1:0] ram_be,
	// Blocks S, A, B, C, D, P, F (CPU side); address bus_addr[11:1] for all of them
	input  wire [15:0] s_rdata,
	output wire        s_we,
	input  wire [15:0] a_rdata,
	output wire        a_we,
	input  wire [15:0] b_rdata,
	output wire        b_we,
	input  wire [15:0] c_rdata,
	output wire        c_we,
	input  wire [15:0] d_rdata,
	output wire        d_we,
	input  wire [15:0] pal_rdata,
	output wire        pal_we,
	input  wire [15:0] f_rdata,
	output wire        f_we,
	output wire [10:0] vram_addr,
	output wire [15:0] vram_wdata,
	output wire  [1:0] vram_be,
	// Seibu CRTC (external module)
	output wire        crtc_cs,
	output wire        crtc_wr,
	output wire        crtc_rd,
	output wire  [6:1] crtc_addr,
	input  wire [15:0] crtc_rdata,
	// GFX bank register
	output reg  [15:0] gfx_bank,
	input  wire        ss_gfx_bank_in,   // savestate: the bank bit, loaded on ss_regs_ld
	input  wire        ss_regs_ld,
	// Sound comm (Seibu COP)
	output wire        snd_cs,
	output wire        snd_wr,
	output wire  [3:1] snd_addr,
	output wire [15:0] snd_wdata,
	input  wire [15:0] snd_rdata
);

	// ─── Region detect ───────────────────────────────────────────────────────
	wire bus_active = ~bus_asn;
	wire is_rom     = bus_active && (bus_addr <  24'h080000);
	wire is_ram     = bus_active && (bus_addr >= 24'h080000) && (bus_addr < 24'h08B000);
	wire is_s       = bus_active && (bus_addr >= 24'h08B000) && (bus_addr < 24'h08C000);
	wire is_a       = bus_active && (bus_addr >= 24'h08C000) && (bus_addr < 24'h08C800);
	wire is_b       = bus_active && (bus_addr >= 24'h08C800) && (bus_addr < 24'h08D000);
	wire is_c       = bus_active && (bus_addr >= 24'h08D000) && (bus_addr < 24'h08D800);
	wire is_d       = bus_active && (bus_addr >= 24'h08D800) && (bus_addr < 24'h08E800);
	wire is_pal     = bus_active && (bus_addr >= 24'h08E800) && (bus_addr < 24'h08F800);
	wire is_f       = bus_active && (bus_addr >= 24'h08F800) && (bus_addr < 24'h090000);
	wire is_gfxbank = bus_active && has_gfxbank && (bus_addr >= 24'h09D000) && (bus_addr < 24'h09D800);
	wire is_snd     = bus_active && (bus_addr >= 24'h0A0000) && (bus_addr < 24'h0A0010);
	wire is_crtc    = bus_active && (bus_addr >= 24'h0C0000) && (bus_addr < 24'h0C0050);
	wire is_dip     = bus_active && (bus_addr >= 24'h0E0000) && (bus_addr < 24'h0E0002);
	wire is_pin     = bus_active && (bus_addr >= 24'h0E0002) && (bus_addr < 24'h0E0004);
	wire is_sin     = bus_active && (bus_addr >= 24'h0E0004) && (bus_addr < 24'h0E0006);

	wire is_bram    = is_ram | is_s | is_a | is_b | is_c | is_d | is_pal | is_f;

	// ─── ROM access (SDRAM bridge) ───────────────────────────────────────────
	assign main_rom_addr = {1'b0, bus_addr[22:1], 1'b0};
	assign main_rom_req  = is_rom & bus_rnw;

	// ─── BRAM common write/byte-enable ──────────────────────────────────────
	wire write = bus_active & ~bus_rnw & (|(~bus_dsn));
	assign vram_addr  = bus_addr[11:1];
	assign vram_wdata = bus_wdata;
	assign vram_be    = ~bus_dsn;
	assign ram_addr   = bus_addr[15:1];
	assign ram_wdata  = bus_wdata;
	assign ram_be     = ~bus_dsn;
	assign ram_we     = is_ram & write;
	assign s_we       = is_s   & write;
	assign a_we       = is_a   & write;
	assign b_we       = is_b   & write;
	assign c_we       = is_c   & write;
	assign d_we       = is_d   & write;
	assign pal_we     = is_pal & write;
	assign f_we       = is_f   & write;

	// ─── CRTC ────────────────────────────────────────────────────────────────
	assign crtc_cs    = is_crtc;
	assign crtc_wr    = is_crtc & write;
	assign crtc_rd    = is_crtc & bus_rnw;
	assign crtc_addr  = bus_addr[6:1];

	// ─── Sound comm (Seibu COP) ──────────────────────────────────────────────
	assign snd_cs    = is_snd;
	assign snd_wr    = is_snd & write;
	assign snd_addr  = bus_addr[3:1];
	assign snd_wdata = bus_wdata;

	// ─── GFX bank register ───────────────────────────────────────────────────
	// MAME dcon.cpp gfxbank_w: ONLY bit0 → m_gfx_bank_select = 0x1000 or 0.
	// The exposed value is a 13-bit mask (bit 12 active) that the MG ORs into the tile_idx.
	always @(posedge clk) begin
		if (reset)                   gfx_bank <= 16'd0;
		else if (ss_regs_ld)         gfx_bank <= ss_gfx_bank_in ? 16'h1000 : 16'h0000;
		else if (is_gfxbank & write) gfx_bank <= bus_wdata[0] ? 16'h1000 : 16'h0000;
	end

	// ─── FSM TXN to handle BRAM latency ─────────────────────────────────────
	// Darius pattern: every BRAM access goes through IDLE → WAIT1 → DONE
	// so that bus_busy stays high for 1 cycle after address valid, giving
	// the BRAM time to return the data.
	// For ROM/CRTC/IO/regs: no wait (cs at once).
	localparam S_IDLE = 2'd0;
	localparam S_WAIT = 2'd1;
	localparam S_DONE = 2'd2;

	reg [1:0] state;

	always @(posedge clk) begin
		if (reset) begin
			state <= S_IDLE;
		end else begin
			case (state)
				S_IDLE: if (is_bram) state <= S_WAIT;
				S_WAIT:              state <= S_DONE;
				// When the bus is released (asn=1), go back to IDLE and wait for a new access
				S_DONE: if (~bus_active) state <= S_IDLE;
				default: state <= S_IDLE;
			endcase
		end
	end

	// ─── Read mux + bus_cs / bus_busy ───────────────────────────────────────
	always @(*) begin
		bus_rdata = 16'hFFFF;
		bus_cs    = 1'b0;
		bus_busy  = 1'b0;

		if (is_rom) begin
			bus_rdata = main_rom_rdata;
			bus_cs    = 1'b1;
			bus_busy  = ~main_rom_ready;
		end
		else if (is_bram) begin
			// BRAM: cs=1 and busy=0 ONLY when state=DONE (data ready).
			// During S_IDLE/S_WAIT, busy=1 to keep the CPU stalled.
			if (state == S_DONE) begin
				bus_cs = 1'b1;
				if (is_ram)        bus_rdata = ram_rdata;
				else if (is_s)     bus_rdata = s_rdata;
				else if (is_a)     bus_rdata = a_rdata;
				else if (is_b)     bus_rdata = b_rdata;
				else if (is_c)     bus_rdata = c_rdata;
				else if (is_d)     bus_rdata = d_rdata;
				else if (is_pal)   bus_rdata = pal_rdata;
				else /* is_f */    bus_rdata = f_rdata;
			end else begin
				bus_busy = 1'b1;
			end
		end
		else if (is_gfxbank) begin
			bus_rdata = gfx_bank;
			bus_cs    = 1'b1;
		end
		else if (is_snd) begin
			bus_rdata = snd_rdata;
			bus_cs    = 1'b1;
		end
		else if (is_crtc) begin
			bus_rdata = crtc_rdata;
			bus_cs    = 1'b1;
		end
		else if (is_dip) begin
			bus_rdata = dsw_input;
			bus_cs    = 1'b1;
		end
		else if (is_pin) begin
			bus_rdata = {p2_input, p1_input};
			bus_cs    = 1'b1;
		end
		else if (is_sin) begin
			bus_rdata = system_input;   // full 16-bit (bit 12 = SERVICE, it was truncated)
			bus_cs    = 1'b1;
		end
		else if (bus_active) begin
			// Out-of-map: open bus, ack at once to avoid a deadlock
			bus_rdata = 16'hFFFF;
			bus_cs    = 1'b1;
		end
	end

endmodule
