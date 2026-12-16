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

// pause_overlay.sv — pause overlay (256x240, 8-bit RGB).
// Standalone module, layout identical to ChinaGate.
//
// Raster coords: render_x 9-bit (0..511), render_y 9-bit (0..511).
//               Visible area assumed as in ChinaGate: 4..255 H × 8..246 V (256x240).
//
// Layout:
//   - Logo 48x48 source, scale 2x = 96x96 on the screen, centred
//   - SUPPORTERS header at the top, centred (10 chars × 1 row)
//   - PATRONS vertical scroll, centred (30 chars × 24 visible rows, MSG_ROWS=65)
//
// pause=1 ⇒ dim video + overlay. clean=1 (OSD bypass) leaves only dim+raw.

module pause_overlay (
	input  wire        clk,
	input  wire        pause,
	input  wire        clean,    // OSD bypass overlay (no logo, no text)
	input  wire        vblank,   // external vblank pulse for the scroll tick
	// 1 = the visible picture is 224 pixels wide (vertical game), centred on the 320 layout: x 48..271. The patron
	//     block, 240 wide, would lose its first and its last column; it is moved 8 pixels to the right, so that its
	//     first column sits on the left edge of the picture and 28 of its 30 columns are seen.
	input  wire        narrow,

	input  wire [8:0]  render_x,
	input  wire [8:0]  render_y,

	input  wire [7:0]  rgb_r_in,
	input  wire [7:0]  rgb_g_in,
	input  wire [7:0]  rgb_b_in,

	output wire [7:0]  rgb_r_out,
	output wire [7:0]  rgb_g_out,
	output wire [7:0]  rgb_b_out
);

// Effective overlay: pause active but clean off.
wire overlay_on = pause & ~clean;

// VBlank pulse: rising edge of the external vblank signal (frame boundary).
reg vblank_d;
always @(posedge clk) vblank_d <= vblank;
wire vblank_pulse = vblank & ~vblank_d;

// =====================================================================
// Logo placement: 48x48 source, SCALE 2x → 96x96.
// Screen 256x240 (render_x 4..255, render_y 8..246).
// Centre X = (4+255)/2 = 129, top-left X = 129-48 = 81
// Centre Y = (8+246)/2 = 127, top-left Y = 127-48 = 79
// =====================================================================
// GundamSD: render_x 0..319, render_y 0..223. Logo 96x96 centred.
localparam [8:0] LOGO_X    = 9'd112;  // (320-96)/2 = 112
localparam [8:0] LOGO_Y    = 9'd64;   // (224-96)/2 = 64
localparam [8:0] LOGO_XEND = LOGO_X + 9'd96;
localparam [8:0] LOGO_YEND = LOGO_Y + 9'd96;

// Read-ahead 1 ck for the BRAM
wire [8:0] x_ahead   = render_x + 9'd1;
wire [8:0] dx_screen = x_ahead - LOGO_X;
wire [8:0] dy_screen = render_y - LOGO_Y;

wire in_logo_ahead = overlay_on &&
	(x_ahead   >= LOGO_X) && (x_ahead   < LOGO_XEND) &&
	(render_y  >= LOGO_Y) && (render_y  < LOGO_YEND);

// SCALE 2x: dx/2, dy/2
wire [5:0] dx = dx_screen[6:1];
wire [5:0] dy = dy_screen[6:1];
// addr = dy*48 + dx = (dy<<5) + (dy<<4) + dx, max=2303
wire [11:0] logo_addr = {1'b0, dy, 5'd0} + {2'b0, dy, 4'd0} + {6'd0, dx};

// =====================================================================
// Logo BRAM 2304x2 initialised from logo/logo.mem
// =====================================================================
reg [1:0] logo_rom [0:2303] /* synthesis ramstyle = "M10K" */;
initial $readmemb("logo/logo.mem", logo_rom);
reg [1:0] logo_pix;
reg       in_logo_now;
always @(posedge clk) begin
	logo_pix    <= logo_rom[logo_addr];
	in_logo_now <= in_logo_ahead;
end

// Logo palette: pal0=black (transparent), pal1=magenta, pal2=cyan, pal3=white
reg [7:0] lr, lg, lb;
always @(*) case (logo_pix)
	2'd0: {lr, lg, lb} = 24'h000000;
	2'd1: {lr, lg, lb} = 24'hFF00FF;
	2'd2: {lr, lg, lb} = 24'h00E6E4;
	2'd3: {lr, lg, lb} = 24'hFFFFFF;
endcase

// Logo always opaque (pal0=black included).
wire logo_opaque = 1'b1;

// =====================================================================
// Header "SUPPORTERS" — top, centred.
// 10 chars × 8 = 80 px. Centre X = 129, ORIGIN_X = 129-40 = 89.
// =====================================================================
wire       header_on;
pause_text #(
	.W_CHARS      (10),
	.H_CHARS      (1),
	.MSG_ROWS     (1),
	.ORIGIN_X     (10'd120),   // (320-80)/2 = 120
	.ORIGIN_Y     (9'd16),     // top + 16 px margin
	.SCROLL_EN    (0),
	.FONT_FILE    ("logo/font.hex"),
	.MSG_FILE     ("logo/header.mem")
) u_header (
	.clk          (clk),
	.active       (overlay_on),
	.vblank_pulse (vblank_pulse),
	.render_x     ({1'b0, render_x}),
	.render_y     (render_y),
	.pixel_on     (header_on),
	.pixel_tier   ()
);

// =====================================================================
// Patron scroll — central quadrant.
// 30 chars × 8 = 240 px. Screen 252 visible → ORIGIN_X = 4 + (252-240)/2 = 10.
// 24 rows × 8 = 192 px visible. MSG_ROWS=65 (scroll loop).
// ORIGIN_Y = 32 (below SUPPORTERS).
// =====================================================================
wire       patron_on;
wire [1:0] patron_tier;
pause_text #(
	.W_CHARS       (30),
	.H_CHARS       (24),
	.MSG_ROWS      (65),    // = rows of logo/patrons.txt, 4 blank at the end before it starts again
	.ORIGIN_X      (10'd40),    // (320-240)/2 = 40
	.ORIGIN_Y      (9'd32),     // below the header
	.SCROLL_EN     (1),
	.SCROLL_PERIOD (3),
	.FONT_FILE     ("logo/font.hex"),
	.MSG_FILE      ("logo/patrons.mem")
) u_patron (
	.clk          (clk),
	.active       (overlay_on),
	.vblank_pulse (vblank_pulse),
	.render_x     ({1'b0, render_x} - (narrow ? 10'd8 : 10'd0)),
	.render_y     (render_y),
	.pixel_on     (patron_on),
	.pixel_tier   (patron_tier)
);

// =====================================================================
// Tier palette:
//   tier 0 = white
//   tier 1 = cyan (link headings)
//   tier 2 = magenta (silver)
//   tier 3 = gold (gold)
// =====================================================================
function [23:0] tier_color;
	input [1:0] tier;
	begin
		case (tier)
			2'd0: tier_color = 24'hFFFFFF;
			2'd1: tier_color = 24'h00E6E4;
			2'd2: tier_color = 24'hFF00FF;
			2'd3: tier_color = 24'hFFD700;
		endcase
	end
endfunction

wire [23:0] header_rgb = 24'hFFD700;             // yellow/gold
wire [23:0] patron_rgb = tier_color(patron_tier);

// Priority: header > patron > logo > dim > raw
wire        text_on  = header_on | patron_on;
wire [23:0] text_rgb = header_on ? header_rgb : patron_rgb;

// =====================================================================
// Output mux
// =====================================================================
wire [7:0] dim_r = {1'b0, rgb_r_in[7:1]};
wire [7:0] dim_g = {1'b0, rgb_g_in[7:1]};
wire [7:0] dim_b = {1'b0, rgb_b_in[7:1]};

assign rgb_r_out = !overlay_on              ? rgb_r_in :
                   text_on                  ? text_rgb[23:16] :
                   in_logo_now & logo_opaque ? lr        :
                                              dim_r;
assign rgb_g_out = !overlay_on              ? rgb_g_in :
                   text_on                  ? text_rgb[15:8]  :
                   in_logo_now & logo_opaque ? lg        :
                                              dim_g;
assign rgb_b_out = !overlay_on              ? rgb_b_in :
                   text_on                  ? text_rgb[7:0]   :
                   in_logo_now & logo_opaque ? lb        :
                                              dim_b;

endmodule
