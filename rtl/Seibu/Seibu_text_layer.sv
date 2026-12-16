// SPDX-License-Identifier: GPL-3.0-or-later
/*  This file is part of SeibuBloodBros_MiSTer.

    SeibuBloodBros_MiSTer is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    SeibuBloodBros_MiSTer is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with SeibuBloodBros_MiSTer.  If not, see <http://www.gnu.org/licenses/>.

    Author: Umberto Parisi (rmonic79)
    Date: 2026

*/

/*  Seibu text layer, 8x8 characters, 4 bits per pixel, palette 0x700 + color * 16 + pen, pen 15
    transparent. The character format is the same in every game (MAME dcon_charlayout = bloodbro
    textlayout): planes 0,1 in the first half of the ROM, planes 2,3 in the second half, 16 bytes per
    character in each half, one 16-bit word per row.

    The ROM is read from the SDRAM. The bridge writes the two halves side by side while the ROM is
    downloaded (word 2*w from the first half, word 2*w+1 from the second), so one 32-bit read gives a
    whole row of a character: {word of the first half, word of the second half}. The byte address of
    row r of character c is {c, r, 2'b00} from the base of the region.

    Map per game: 64x32 characters (D-Con, SD Gundam) or 32x32 (Blood Bros, Sky Smasher), input map_w32.

    Work for a line: during line N, the 41 characters of line N+1 (320 pixels plus the partial one)
    are fetched and decoded into the half of the line buffer not shown; the halves swap at the start
    of each visible line. Line 0 is fetched during the last line of the vertical blank (vpos = -1),
    after the game has written the text RAM in the blank, as the per-pixel renderer of SD Gundam read
    it. Line buffer: one array of 1024 x 9 bits {color, transparent, pen}, written and read in two
    always blocks (M10K). Same output timing as Seibu_tile_layer.
*/

module Seibu_text_layer (
	input  wire        clk,
	input  wire        reset,
	input  wire        ce_pix,
	input  wire  [9:0] hpos,          // line-buffer position read for this pixel
	input  wire  [8:0] vpos,          // line on the screen, 0..223; 511 = the line before line 0
	input  wire        flip,          // flip screen: line L shows row 223-L of the layer
	input  wire        de,
	input  wire        layer_en,
	input  wire        new_line,
	// per game
	input  wire        map_w32,       // 1: 32x32 map, 0: 64x32
	input  wire [15:0] scroll_x,
	input  wire [15:0] scroll_y,
	// text RAM (video port, one clock of latency)
	output reg  [10:0] vram_addr,
	input  wire [15:0] vram_data,
	// character ROM: req held until valid, valid one cycle with {first half, second half}
	output reg         rom_req,
	output reg  [23:0] rom_addr,
	input  wire [31:0] rom_data,
	input  wire        rom_valid,
	// pixel
	output reg         opaque,
	output reg  [10:0] pen_index
);

	// ─── Line buffer: {half, x}, entry {color[3:0], transparent, pen[3:0]} ──────────────────────────
	(* ramstyle = "M10K" *) reg [8:0] linebuf [0:1023];
	reg        lb_we    = 1'b0;
	reg  [9:0] lb_waddr = 10'd0;
	reg  [8:0] lb_wdata = 9'd0;
	reg  [8:0] lb_q     = 9'd0;
	reg        active_buf = 1'b0;

	always @(posedge clk) if (lb_we) linebuf[lb_waddr] <= lb_wdata;
	always @(posedge clk) lb_q <= linebuf[{active_buf, hpos[8:0]}];

	// ─── Prefetcher ─────────────────────────────────────────────────────────────────────────────────
	localparam [2:0] T_IDLE = 3'd0, T_VRAM_R = 3'd1, T_VRAM_W = 3'd2, T_VRAM_W2 = 3'd3,
	                 T_ROM_REQ = 3'd4, T_ROM_W = 3'd5, T_DECODE = 3'd6, T_DONE = 3'd7;
	reg  [2:0] st = T_IDLE;
	reg  [5:0] col_pf = 6'd0;         // character 0..40 of the line
	reg [11:0] ch_idx = 12'd0;
	reg  [3:0] ch_clr = 4'd0;
	reg [31:0] ch_data = 32'd0;
	reg  [2:0] step = 3'd0;
	reg signed [10:0] dx_base = 11'sd0;

	// Swap at the start of every visible line; fetch for the next line at the start of lines -1..222
	localparam [8:0] V_VISIBLE = 9'd224;
	wire        line_swap  = new_line & (vpos < V_VISIBLE);
	wire        line_fetch = new_line & ((vpos < V_VISIBLE - 9'd1) || (vpos == 9'h1FF));
	wire  [8:0] target_ln  = (vpos == 9'h1FF) ? 9'd0 : (vpos + 9'd1);
	wire  [8:0] target_row = flip ? (9'd223 - target_ln) : target_ln;
	wire [15:0] target_y   = {7'd0, target_row};

	reg [15:0] scroll_x_l = 16'd0, scroll_y_l = 16'd0;
	always @(posedge clk) if (reset) begin
		scroll_x_l <= 16'd0; scroll_y_l <= 16'd0;
	end else if (((st == T_IDLE) || (st == T_DONE)) && line_fetch) begin
		scroll_x_l <= scroll_x;
		scroll_y_l <= scroll_y;
	end

	wire [15:0] eff_y   = target_y + scroll_y_l;
	wire  [4:0] tile_y  = eff_y[7:3];
	wire  [2:0] row     = eff_y[2:0];
	wire  [5:0] tile_x  = scroll_x_l[8:3] + col_pf;          // wraps at 64; the 32 map uses [4:0]
	wire  [2:0] x_off   = scroll_x_l[2:0];

	// Decode: pixel c of the row; byte c[2] of each word, bit c[1:0] (planes 0,2) and 4+c[1:0] (1,3)
	wire [15:0] w_lo   = ch_data[31:16];                     // first half of the ROM
	wire [15:0] w_hi   = ch_data[15:0];                      // second half
	wire  [7:0] b_lo   = step[2] ? w_lo[15:8] : w_lo[7:0];
	wire  [7:0] b_hi   = step[2] ? w_hi[15:8] : w_hi[7:0];
	wire  [2:0] c_lo   = {1'b0, step[1:0]};                  // bit of planes 0 and 2
	wire  [2:0] c_hi   = {1'b1, step[1:0]};                  // bit of planes 1 and 3
	wire  [3:0] pen    = {b_hi[c_hi], b_hi[c_lo], b_lo[c_hi], b_lo[c_lo]};
	wire signed [10:0] dx = dx_base + {8'd0, step};

	always @(posedge clk) begin
		if (reset) begin
			st         <= T_IDLE;
			rom_req    <= 1'b0;
			vram_addr  <= 11'd0;
			active_buf <= 1'b0;
			lb_we      <= 1'b0;
		end else begin
			lb_we <= 1'b0;
			case (st)
				T_IDLE, T_DONE: begin
					if (line_swap) active_buf <= ~active_buf;
					if (line_fetch) begin
						col_pf <= 6'd0;
						st     <= T_VRAM_R;
					end
				end
				T_VRAM_R: begin
					vram_addr <= map_w32 ? {1'b0, tile_y, tile_x[4:0]} : {tile_y, tile_x};
					dx_base   <= {2'b00, col_pf, 3'd0} - {8'd0, x_off};
					st        <= T_VRAM_W;
				end
				T_VRAM_W: st <= T_VRAM_W2;
				T_VRAM_W2: begin
					ch_idx <= vram_data[11:0];
					ch_clr <= vram_data[15:12];
					st     <= T_ROM_REQ;
				end
				T_ROM_REQ: begin
					rom_addr <= {7'd0, ch_idx, row, 2'b00};
					rom_req  <= 1'b1;
					st       <= T_ROM_W;
				end
				T_ROM_W: begin
					if (rom_valid) begin
						ch_data <= rom_data;
						rom_req <= 1'b0;
						step    <= 3'd0;
						st      <= T_DECODE;
					end
				end
				T_DECODE: begin
					lb_we    <= (dx >= 0) && (dx < 11'sd320);
					lb_waddr <= {~active_buf, dx[8:0]};
					lb_wdata <= {ch_clr, (pen == 4'd15), pen};
					if (step == 3'd7) begin
						if (col_pf == 6'd40) st <= T_DONE;
						else begin
							col_pf <= col_pf + 6'd1;
							st     <= T_VRAM_R;
						end
					end else step <= step + 3'd1;
				end
				default: st <= T_IDLE;
			endcase
		end
	end

	// ─── Read side (as Seibu_tile_layer) ────────────────────────────────────────────────────────────
	reg [8:0] read_data = 9'd0;
	reg       de_d      = 1'b0;
	reg       valid_d   = 1'b0;
	always @(posedge clk) if (ce_pix) begin
		read_data <= lb_q;
		de_d      <= de;
		valid_d   <= layer_en & (hpos < 10'd320);
	end

	always @(posedge clk) begin
		if (reset) begin
			opaque    <= 1'b0;
			pen_index <= 11'd0;
		end else if (ce_pix) begin
			if (de_d & valid_d & ~read_data[4]) begin
				opaque    <= 1'b1;
				pen_index <= 11'h700 + {3'd0, read_data[8:5], read_data[3:0]};
			end else begin
				opaque    <= 1'b0;
				pen_index <= 11'd0;
			end
		end
	end

endmodule
