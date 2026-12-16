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

/*  Video timing single-screen Seibu D-Con.

    SD Gundam Psycho Salamander runs on the Seibu D-Con (PB91008), same family
    as Blood Bros (1990). Blood Bros PCB measurement: VSync 59.4094 Hz,
    HSync 15.6246 kHz, master XTAL 20 MHz.

    Deduced pixel clock: 20MHz / 4? does not fit the HVisible=320 of SD Gundam
    (HTotal would be < 320). The actual pixel clock that matches HSync
    15.625 kHz with HTotal=384 (320 active + 64 blank ≈ 80% duty) is:
        pix_clk = HTotal × HSync = 384 × 15625 = 6.0 MHz
    Frame rate: 6e6 / (384 × 263) = 59.40 Hz ✓ (PCB target 59.4094)

    Active area from MAME (sdgndmps_map): visarea 0..40*8-1, 2*8..30*8-1
    hence 320×224, V offset = 16 (top blank).

    Modes selectable from the OSD:
      mode_60hz=0 : Original 59.40 Hz (VTotal=263)
      mode_60hz=1 : 60.10 Hz          (VTotal=260) — smoother on 60Hz LCDs
*/

module GundamSD_video_timing
(
	input  wire        clk,            // 48 MHz core
	input  wire        reset,
	input  wire        mode_60hz,      // 0=59.4Hz, 1=60.1Hz
	input  wire        narrow,         // per game: 1 = 256 visible pixels (Blood Bros, Sky Smasher), 0 = 320
	output reg         ce_pix,         // pixel clock enable (clk/8 → 6 MHz)
	output reg [9:0]   hpos,           // 0..HTotal-1
	output reg [9:0]   vpos,           // 0..VTotal-1
	output wire [9:0]  active_x,       // 0..319 during the active area
	output wire [8:0]  active_y,       // 0..223 during the active area
	output wire        hblank,
	output wire        vblank,
	output wire        hsync,
	output wire        vsync,
	output wire        de              // active display enable
);

	// ── Pixel clock enable: 48 MHz / 8 = 6 MHz ───────────────────────────────
	reg [2:0] cediv;
	always @(posedge clk) begin
		if (reset) begin
			cediv  <= 3'd0;
			ce_pix <= 1'b0;
		end else begin
			cediv  <= cediv + 3'd1;
			ce_pix <= (cediv == 3'd0);
		end
	end

	// ── Constants timing ─────────────────────────────────────────────────────
	// Layout SYNC → BP → VISIBLE → FP (arcade CRT standard).
	// HBP=16 cycles before VISIBLE absorb the pipeline latency (palette 1
	// ce_pix + mux transition) → active pixel 0 is already stable.
	localparam [9:0] H_TOTAL    = 10'd384;
	localparam [9:0] H_SYNC     = 10'd32;     // 0..31
	// Visible part per game, same line of 384 pixels and same sync:
	//   320 wide: back porch 16 (32..47), visible 48..367, front porch 16 (368..383)
	//   256 wide: back porch 64 (32..95), visible 96..351, front porch 32 (352..383), as the Blood Bros core
	wire [9:0] H_VIS_START = narrow ? 10'd96  : 10'd48;
	wire [9:0] H_VIS_END   = narrow ? 10'd352 : 10'd368;

	localparam [9:0] V_SYNC     = 10'd3;      // 0..2
	localparam [9:0] V_BP       = 10'd27;     // 3..29 (= V_TOTAL-V_VISIBLE-V_SYNC-V_FP)
	localparam [9:0] V_VISIBLE  = 10'd224;    // 30..253
	localparam [9:0] V_FP       = 10'd9;      // 254..262 (59Hz) or 254..259 (60Hz, V_FP=6)

	localparam [9:0] V_VIS_START = V_SYNC + V_BP;          // 30
	localparam [9:0] V_VIS_END_59 = V_VIS_START + V_VISIBLE; // 254
	localparam [9:0] V_TOTAL_59  = 10'd263;    // → 6e6/(384*263)=59.40 Hz
	localparam [9:0] V_TOTAL_60  = 10'd260;    // → 6e6/(384*260)=60.10 Hz

	wire [9:0] V_TOTAL = mode_60hz ? V_TOTAL_60 : V_TOTAL_59;

	// ── HV counter ───────────────────────────────────────────────────────────
	always @(posedge clk) begin
		if (reset) begin
			hpos <= 10'd0;
			vpos <= 10'd0;
		end else if (ce_pix) begin
			if (hpos == H_TOTAL - 10'd1) begin
				hpos <= 10'd0;
				if (vpos == V_TOTAL - 10'd1) vpos <= 10'd0;
				else                         vpos <= vpos + 10'd1;
			end else begin
				hpos <= hpos + 10'd1;
			end
		end
	end

	// ── Sync, blanking, DE ───────────────────────────────────────────────────
	assign hsync  = (hpos < H_SYNC);
	assign vsync  = (vpos < V_SYNC);
	assign hblank = (hpos < H_VIS_START) || (hpos >= H_VIS_END);
	assign vblank = (vpos < V_VIS_START) || (vpos >= V_VIS_END_59);
	assign de     = ~hblank & ~vblank;

	// ── Active coordinates for renderer (0..319, 0..223) ─────────────────────
	assign active_x = de ? (hpos - H_VIS_START)        : 10'd0;
	assign active_y = de ? (vpos[8:0] - V_VIS_START[8:0]) : 9'd0;

endmodule
