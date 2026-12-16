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

/*  CRT Rotate for the vertical game of the core (Sky Smasher, MAME ROT270): the game comes out already
    turned by 90 degrees on a horizontal 15 kHz CRT, with no frame in memory. Every line of the tube is
    made of columns of the game, computed here by columns instead of by lines (MiSTer_Discovery_Docs 22;
    the version with the graphics in the SDRAM, by strips, is the one of rmPowerSpikes, from which the
    frame, the cut, the camera, the fusion and the ring are taken).

    THE NATIVE PICTURE. Seibu_tile_layer, Seibu_text_layer and Seibu_sprite_renderer stay as they are and
    are the reference: here the same sums are made per pixel. N(X, Y), X 0..255 and Y 0..223, is the
    pixel of the normal screen of the "alt" games (Blood Bros, Sky Smasher: 256 wide, map of 32x16 tiles,
    text of 32x32 characters, SEI0210 sprites):
      line-buffer position  bx = X, or 255 - X with the flip of the board
      tile row              Y, or with the flip 0 for Y = 0, 224 - Y for Y = 1..222 and 2 for Y = 223 (as the native)
      text row              Y, or 223 - Y with the flip
      sprite row            Y
    The bench compares the turned picture with the native one pixel by pixel.

    THE OUTPUT RASTER. The same line as the game (384 x 8 = 3072 clocks), pixel at 48 / 6 = 8 MHz, 512
    per line: ohcnt returns to zero in the same clock as the line of the game. The same lines per frame,
    so the same 15.625 kHz and the same frame rate; the syncs stay those of the game. Visible lines
    N = lines of the frame - 23 (240 at 59.4 Hz), from line 16 after the start of the vertical sync.

    THE FUSION. The 256 columns go into the N lines: each line covers 256/N columns and takes the two or
    three columns it falls on, each weighted by how much of it the line covers, mixed in light (squares,
    weighted sum, root). No column is lost.

    THE CUT (a choice of the OSD, in place of the fusion). Each line is one column, 1:1: N columns of the
    256 are seen, through a window that sits where the menu puts it (one column per step, zero = centred)
    or follows the player planes (camera). In the cut the texts of the text layer move with the window:
    those near an edge of the picture keep their distance from the edge of the window, those in the
    middle stay in the middle.

    THE WORK. The columns are computed by strips of 16 (a word of the ROM holds 8 pixels side by side,
    so one read serves several columns): background, foreground, text and sprites in parallel, each on
    its own graphics port of the SDRAM, into four strip buffers; then the mixer of the game writes the
    palette index into a ring of 64 columns. The output reads the ring: the computation may run up to
    4 strips ahead of the output, so a place full of sprites spreads over the strips nearby. A column
    that is not ready comes out black (the bench counts them).

    THE GAME stays on its own vertical blank: only the video is switched, at the end of a frame.
*/

`timescale 1ns / 1ps

// =========================================================================
// Simple dual-port RAM (one write, one registered read)
// =========================================================================
module Seibu_rot_ram #(parameter DW = 8, AW = 12)(
	input               clk,
	input               we,
	input      [AW-1:0] waddr,
	input      [DW-1:0] wdata,
	input      [AW-1:0] raddr,
	output reg [DW-1:0] q
);
	(* ramstyle = "M10K,no_rw_check" *) reg [DW-1:0] mem [0:(1<<AW)-1];
	always @(posedge clk) begin
		if (we) mem[waddr] <= wdata;
		q <= mem[raddr];
	end
endmodule

// =========================================================================
// Tile layer (background or foreground) for a strip of 16 columns.
//
// Column c of the strip is the screen column X = x0 + c; its line-buffer position is bx = X, or 255 - X
// with the flip. The 16 positions are b0 .. b0+15 (b0 = x0, or 240 - x0 with the flip) and map position
// wx = b0 + j + scroll_x (9 bits): they fall on two or three halves of a tile (8 pixels, one 32-bit
// read each). For every line Y of the screen: tile row, then the halves in order; a new tile reads the
// map word (code [11:0], color [15:12]), every half reads the ROM at code*128 + 64*side + 4*row and
// writes its 8 pixels {color, pen} at {c, Y}. All the pixels are written, pen 15 included: the mixer
// decides the transparency.
// =========================================================================
module Seibu_rot_tile(
	input             rst,
	input             clk,
	input             start,
	output reg        busy,
	input      [ 8:0] x0,           // first screen column of the strip (multiple of 16)
	input             flip,
	input      [ 8:0] scroll_x,
	input      [ 7:0] scroll_y,
	// tile RAM (video port: data two clocks after the address register)
	output reg [10:0] vram_addr,
	input      [15:0] vram_data,
	// graphics ROM: req held until valid, valid one clock with 32 bits
	output reg        rom_req,
	output reg [23:0] rom_addr,
	input      [31:0] rom_data,
	input             rom_valid,
	// strip buffer
	output reg        we,
	output reg [11:0] waddr,        // {column 0..15, line}
	output reg [ 7:0] wdata         // {color, pen}
);

localparam [2:0] S_IDLE = 3'd0, S_ROW = 3'd1, S_MAP = 3'd2, S_MAP2 = 3'd3, S_MAP3 = 3'd4,
                 S_REQ = 3'd5, S_WAIT = 3'd6, S_DEC = 3'd7;
reg  [ 2:0] st;
reg  [ 7:0] y;                      // line of the screen
reg  [ 1:0] hk;                     // half 0..2 of the strip
reg  [ 8:0] w0;                     // map position of line-buffer position b0
reg  [ 7:0] ey;                     // map line
reg  [11:0] code;
reg  [ 3:0] color;
reg  [31:0] d;
reg  [ 2:0] p;                      // pixel of the half

wire [ 8:0] b0    = flip ? (9'd240 - x0) : x0;
// with the flip the native layer shows row 0 on line 0, rows 223..2 on lines 1..222 and row 2 again on line 223
// (its prefetch runs one line ahead and does not swap on the last line): the same rows here
wire [ 7:0] trow  = !flip ? y : (y == 8'd0) ? 8'd0 : (y == 8'd223) ? 8'd2 : (8'd224 - y);
wire [ 5:0] h     = w0[8:3] + {4'd0, hk};         // half of a tile: {tile_x, side}
wire        last  = (hk == 2'd2) || ((hk == 2'd1) && (w0[2:0] == 3'd0));

// pixel p of the 32-bit read: planes {8, 12, 0, 4}, MSB first (as Seibu_tile_layer)
wire [ 7:0] byte_lo = p[2] ? d[15:8] : d[31:24];
wire [ 7:0] byte_hi = p[2] ? d[7:0]  : d[23:16];
// (Seibu_tile_layer: bits 7 - sub and 3 - sub with sub = 3 - p[1:0], that is 4 + p[1:0] and p[1:0])
wire [ 3:0] pen     = {byte_lo[{1'b1, p[1:0]}], byte_lo[{1'b0, p[1:0]}], byte_hi[{1'b1, p[1:0]}], byte_hi[{1'b0, p[1:0]}]};
// position inside the strip: j = 8*hk + p - w0[2:0]
wire [ 5:0] j       = {1'b0, hk, p} - {3'd0, w0[2:0]};
wire        j_ok    = ({1'b0, hk, p} >= {3'd0, w0[2:0]}) && (j < 6'd16);
wire [ 3:0] c       = flip ? (4'd15 - j[3:0]) : j[3:0];

always @(posedge clk) begin
	we <= 1'b0;
	if (rst) begin
		st      <= S_IDLE;
		busy    <= 1'b0;
		rom_req <= 1'b0;
	end else case (st)
	S_IDLE: if (start) begin
		busy <= 1'b1;
		y    <= 8'd0;
		w0   <= b0 + scroll_x;
		st   <= S_ROW;
	end
	S_ROW: begin
		ey <= trow + scroll_y;
		hk <= 2'd0;
		st <= S_MAP;
	end
	// map word of the tile of this half (a half with side 1 that is not the first uses the tile already read)
	S_MAP: begin
		if ((hk == 2'd0) || !h[0]) begin
			vram_addr <= {2'b00, ey[7:4], h[5:1]};
			st        <= S_MAP2;
		end else st <= S_REQ;
	end
	S_MAP2: st <= S_MAP3;
	S_MAP3: begin
		code  <= vram_data[11:0];
		color <= vram_data[15:12];
		st    <= S_REQ;
	end
	S_REQ: begin
		rom_addr <= {5'd0, code, 7'd0} + (h[0] ? 24'd64 : 24'd0) + {18'd0, ey[3:0], 2'b00};
		rom_req  <= 1'b1;
		st       <= S_WAIT;
	end
	S_WAIT: if (rom_valid) begin
		d       <= rom_data;
		rom_req <= 1'b0;
		p       <= 3'd0;
		st      <= S_DEC;
	end
	S_DEC: begin
		we    <= j_ok;
		waddr <= {c, y};
		wdata <= {color, pen};
		p     <= p + 3'd1;
		if (p == 3'd7) begin
			if (!last) begin
				hk <= hk + 2'd1;
				st <= S_MAP;
			end else if (y == 8'd223) begin
				busy <= 1'b0;
				st   <= S_IDLE;
			end else begin
				y  <= y + 8'd1;
				st <= S_ROW;
			end
		end
	end
	default: st <= S_IDLE;
	endcase
end

endmodule

// =========================================================================
// Text layer for a strip of 16 columns, with the texts that follow the window of the cut.
//
// A character of the layer at screen column Xt is shown at X = Xt + d, where d depends on the zone of
// Xt: below zlo (first edge) d_lo, from zhi up (second edge) d_hi, in between d_mid. Outside the cut the
// three d are zero. The strip is done in three passes, middle, first edge, second edge, so that the
// texts of the edges go over those of the middle where the zones meet; a pass whose columns cannot be
// in its zone is skipped. Only the pixels that are not transparent are written: the buffer is cleared
// behind the mixer.
//
// In a pass the 16 columns of the strip come from Xt = x0 - d + c: line-buffer positions bb + j, with
// bb = x0 - d, or 240 - (x0 - d) with the flip (and c = 15 - j). They fall on two or three characters:
// map word {0, row[7:3], column}, ROM at {code, row[2:0], 00}, one read per character row.
// =========================================================================
module Seibu_rot_text(
	input             rst,
	input             clk,
	input             start,
	output reg        busy,
	input      [ 8:0] x0,
	input             flip,
	input      [ 7:0] scroll_y,
	input signed [9:0] d_lo, d_mid, d_hi,
	input      [ 8:0] zlo, zhi,
	// text RAM
	output reg [10:0] vram_addr,
	input      [15:0] vram_data,
	// character ROM
	output reg        rom_req,
	output reg [23:0] rom_addr,
	input      [31:0] rom_data,
	input             rom_valid,
	// strip buffer
	output reg        we,
	output reg [11:0] waddr,
	output reg [ 7:0] wdata
);

localparam [3:0] S_IDLE = 4'd0, S_PASS = 4'd1, S_ROW = 4'd2, S_CHR = 4'd3, S_MAP2 = 4'd4, S_MAP3 = 4'd5,
                 S_REQ = 4'd6, S_WAIT = 4'd7, S_DEC = 4'd8, S_NEXT = 4'd9;
reg  [ 3:0] st;
reg  [ 1:0] ps;                     // pass: 0 middle, 1 first edge, 2 second edge
reg  [ 7:0] y;
reg  [ 1:0] hk;
reg  signed [10:0] bb;              // line-buffer position of j = 0
reg  [ 7:0] ey;
reg  [11:0] code;
reg  [ 3:0] color;
reg  [31:0] d;
reg  [ 2:0] p;

wire signed [9:0]  dz   = (ps == 2'd0) ? d_mid : (ps == 2'd1) ? d_lo : d_hi;
wire signed [10:0] xs   = $signed({2'b00, x0}) - $signed({dz[9], dz});          // Xt of column 0 of the strip
wire signed [10:0] xe   = xs + 11'sd15;                                          // Xt of column 15
wire signed [10:0] zl   = $signed({2'b00, zlo});
wire signed [10:0] zh   = $signed({2'b00, zhi});
// the pass has work if [xs, xe] meets its zone, inside the screen
wire               p_on = (ps == 2'd0) ? ((xe >= zl) && (xs < zh)) :
                          (ps == 2'd1) ? ((xe >= 11'sd0) && (xs < zl)) :
                                         ((xe >= zh) && (xs < 11'sd256));
wire [ 7:0] trow = flip ? (8'd223 - y) : y;
// character column of the half hk: floor(bb / 8) + hk
wire signed [8:0]  tcol = $signed(bb[10:3]) + $signed({7'd0, hk});
wire               t_ok = (tcol >= 9'sd0) && (tcol < 9'sd32);
wire               last = (hk == 2'd2) || ((hk == 2'd1) && (bb[2:0] == 3'd0));

// pixel p of the character row (as Seibu_text_layer)
wire [15:0] w_lo = d[31:16];
wire [15:0] w_hi = d[15:0];
wire [ 7:0] b_lo = p[2] ? w_lo[15:8] : w_lo[7:0];
wire [ 7:0] b_hi = p[2] ? w_hi[15:8] : w_hi[7:0];
wire [ 3:0] pen  = {b_hi[{1'b1, p[1:0]}], b_hi[{1'b0, p[1:0]}], b_lo[{1'b1, p[1:0]}], b_lo[{1'b0, p[1:0]}]};
wire [ 5:0] j    = {1'b0, hk, p} - {3'd0, bb[2:0]};
wire        j_ok = ({1'b0, hk, p} >= {3'd0, bb[2:0]}) && (j < 6'd16);
wire [ 3:0] c    = flip ? (4'd15 - j[3:0]) : j[3:0];
// screen column of the source pixel, for the zone
wire signed [10:0] xt   = xs + $signed({7'd0, c});
wire               z_ok = (ps == 2'd0) ? ((xt >= zl) && (xt < zh)) :
                          (ps == 2'd1) ? (xt < zl) : (xt >= zh);

always @(posedge clk) begin
	we <= 1'b0;
	if (rst) begin
		st      <= S_IDLE;
		busy    <= 1'b0;
		rom_req <= 1'b0;
	end else case (st)
	S_IDLE: if (start) begin
		busy <= 1'b1;
		ps   <= 2'd0;
		st   <= S_PASS;
	end
	S_PASS: begin
		y  <= 8'd0;
		bb <= flip ? (11'sd240 - xs) : xs;
		st <= p_on ? S_ROW : S_NEXT;
	end
	S_ROW: begin
		ey <= trow + scroll_y;
		hk <= 2'd0;
		st <= S_CHR;
	end
	S_CHR: begin
		if (t_ok) begin
			vram_addr <= {1'b0, ey[7:3], tcol[4:0]};
			st        <= S_MAP2;
		end else if (!last) hk <= hk + 2'd1;
		else if (y == 8'd223) st <= S_NEXT;
		else begin
			y  <= y + 8'd1;
			st <= S_ROW;
		end
	end
	S_MAP2: st <= S_MAP3;
	S_MAP3: begin
		code  <= vram_data[11:0];
		color <= vram_data[15:12];
		st    <= S_REQ;
	end
	S_REQ: begin
		rom_addr <= {7'd0, code, ey[2:0], 2'b00};
		rom_req  <= 1'b1;
		st       <= S_WAIT;
	end
	S_WAIT: if (rom_valid) begin
		d       <= rom_data;
		rom_req <= 1'b0;
		p       <= 3'd0;
		st      <= S_DEC;
	end
	S_DEC: begin
		we    <= j_ok && z_ok && (pen != 4'd15);
		waddr <= {c, y};
		wdata <= {color, pen};
		p     <= p + 3'd1;
		if (p == 3'd7) begin
			if (!last) begin
				hk <= hk + 2'd1;
				st <= S_CHR;
			end else if (y == 8'd223) st <= S_NEXT;
			else begin
				y  <= y + 8'd1;
				st <= S_ROW;
			end
		end
	end
	S_NEXT: begin
		if (ps == 2'd2) begin
			busy <= 1'b0;
			st   <= S_IDLE;
		end else begin
			ps <= ps + 2'd1;
			st <= S_PASS;
		end
	end
	default: st <= S_IDLE;
	endcase
end

endmodule

// =========================================================================
// Sprites (SEI0210, "alt" format) for a strip of 16 columns.
//
// The 512 entries are scanned from the last down to 0, so that entry 0 is written last and wins, as in
// Seibu_sprite_renderer. An entry that is enabled and touches the 16 line-buffer positions of the
// strip (b0 .. b0+15) is drawn: of its tiles (16 pixels each, numbered column by column) only the
// halves that fall on the strip, for all the lines of the entry that are on the screen, one 32-bit
// read per half and line. The read in flight and the draw of the one before overlap: the next read
// is asked when the holding register is free.
// Entry: w0 [15] disabled, [14] flip Y, [13] flip X, [11] priority, [9:7] width-1, [6:4] height-1,
// [3:0] color; w1[12:0] tile; w2[8:0] x, w3[8:0] y (from 0x180 negative), y 16 lines up.
// =========================================================================
module Seibu_rot_spr(
	input             rst,
	input             clk,
	input             start,
	output reg        busy,
	input      [ 8:0] x0,
	input             flip,
	// sprite RAM, the four words of an entry together (data two clocks after the address register)
	output reg [ 8:0] spr_addr,
	input      [63:0] spr_data,
	// graphics ROM
	output reg        rom_req,
	output reg [23:0] rom_addr,
	input      [31:0] rom_data,
	input             rom_valid,
	// strip buffer
	output reg        we,
	output reg [11:0] waddr,
	output reg [ 8:0] wdata,        // {priority, color, pen}
	output reg [15:0] cnt_spr       // entries drawn in the strip (bench)
);

localparam [3:0] S_IDLE = 4'd0, S_RD = 4'd1, S_RD2 = 4'd2, S_TEST = 4'd3, S_TILE = 4'd4, S_HALF = 4'd5,
                 S_LINE = 4'd6, S_REQ = 4'd7, S_WAIT = 4'd8, S_NLINE = 4'd9, S_NHALF = 4'd10, S_NEXT = 4'd11,
                 S_FLUSH = 4'd12;
reg  [ 3:0] st;
reg  [ 8:0] idx;
reg  [15:0] w0r, w1r;
reg  signed [10:0] sx, sy;
reg  [ 3:0] t, t_hi;                // tile (column of tiles) of the entry, last one on the strip
reg         side;
reg  [ 7:0] y, y_hi;                // line of the screen, last line of the entry on the screen

wire [ 8:0] b0  = flip ? (9'd240 - x0) : x0;
wire signed [10:0] b0s = $signed({2'b00, b0});

// entry on spr_data
wire [15:0] e_w0   = spr_data[15:0];
wire [ 8:0] e_xr   = spr_data[40:32];
wire [ 8:0] e_yr   = spr_data[56:48];
wire signed [10:0] e_x = (e_xr >= 9'h180) ? ($signed({2'b00, e_xr}) - 11'sd512) : $signed({2'b00, e_xr});
wire signed [10:0] e_y = ((e_yr >= 9'h180) ? ($signed({2'b00, e_yr}) - 11'sd512) : $signed({2'b00, e_yr})) - 11'sd16;
wire [ 3:0] e_w    = {1'b0, e_w0[9:7]} + 4'd1;
wire [ 3:0] e_h    = {1'b0, e_w0[6:4]} + 4'd1;
wire signed [10:0] e_xe = e_x + $signed({3'd0, e_w, 4'd0}) - 11'sd1;    // last column of the entry
wire signed [10:0] e_ye = e_y + $signed({3'd0, e_h, 4'd0}) - 11'sd1;    // last line
wire        e_hit  = ~e_w0[15] && (e_x <= b0s + 11'sd15) && (e_xe >= b0s) && (e_y <= 11'sd223) && (e_ye >= 11'sd0);

// entry being drawn
wire        flipx = w0r[13];
wire        flipy = w0r[14];
wire [ 3:0] sw    = {1'b0, w0r[9:7]} + 4'd1;
wire [ 3:0] sh    = {1'b0, w0r[6:4]} + 4'd1;
wire [ 3:0] color = w0r[3:0];
wire        pri   = w0r[11];
wire [12:0] tcode = w1r[12:0];
// tiles of the entry on the strip: floor((b0 - sx) / 16) .. floor((b0 + 15 - sx) / 16), inside 0..w-1
wire signed [10:0] dl   = b0s - sx;
wire signed [10:0] dh   = b0s + 11'sd15 - sx;
wire signed [6:0]  tl_s = dl[10:4];
wire signed [6:0]  th_s = dh[10:4];
wire [ 3:0] t_lo_w = (tl_s < 7'sd0) ? 4'd0 : tl_s[3:0];
wire [ 3:0] t_hi_w = (th_s > $signed({3'd0, sw}) - 7'sd1) ? (sw - 4'd1) : th_s[3:0];
// first and last line of the entry on the screen
wire signed [10:0] sye   = sy + $signed({3'd0, sh, 4'd0}) - 11'sd1;
wire [ 7:0] y_lo_w = (sy < 11'sd0) ? 8'd0 : sy[7:0];
wire [ 7:0] y_hi_w = (sye > 11'sd223) ? 8'd223 : sye[7:0];
// the half "side" of tile t covers the columns sx + 16 t + 8 hs .. + 7, hs = side or the other one with flip X
wire        hs     = flipx ? ~side : side;
wire signed [10:0] hx0 = sx + $signed({3'd0, t, 4'd0}) + (hs ? 11'sd8 : 11'sd0);
wire        h_on   = (hx0 <= b0s + 11'sd15) && (hx0 + 11'sd7 >= b0s);
// tile and row of line y
wire signed [10:0] dy    = $signed({3'd0, y}) - sy;
wire [ 3:0] ty_in  = dy[7:4];
wire [ 3:0] row_in = dy[3:0];
wire [ 3:0] ty_e   = flipy ? (sh - 4'd1 - ty_in) : ty_in;
wire [ 3:0] row_e  = flipy ? (4'd15 - row_in)    : row_in;
wire [ 3:0] tx_e   = flipx ? (sw - 4'd1 - t)     : t;
wire [13:0] tile   = {1'b0, tcode} + ({10'd0, tx_e} * {10'd0, sh}) + {10'd0, ty_e};

// holding register between the read and the draw: {data, line, x of the half on the strip, flip X, priority, color}
reg         hv;
reg  [31:0] hd;
reg  [ 7:0] hy;
reg  signed [10:0] hx;
reg         hfx, hpri;
reg  [ 3:0] hcol;
// draw
reg         dv;
reg  [31:0] dd;
reg  [ 7:0] dyl;
reg  signed [10:0] dxb;
reg         dfx, dpri;
reg  [ 3:0] dcol;
reg  [ 2:0] p;
wire        d_take = hv && (!dv || (p == 3'd7));

wire [ 7:0] byte_lo = p[2] ? dd[15:8] : dd[31:24];
wire [ 7:0] byte_hi = p[2] ? dd[7:0]  : dd[23:16];
// (Seibu_tile_layer: bits 7 - sub and 3 - sub with sub = 3 - p[1:0], that is 4 + p[1:0] and p[1:0])
wire [ 3:0] pen     = {byte_lo[{1'b1, p[1:0]}], byte_lo[{1'b0, p[1:0]}], byte_hi[{1'b1, p[1:0]}], byte_hi[{1'b0, p[1:0]}]};
// dxb = line-buffer position of column 0 of the half, less b0; pixel p is at dxb + p, or dxb + 7 - p with flip X
wire signed [10:0] jx   = dxb + (dfx ? (11'sd7 - $signed({8'd0, p})) : $signed({8'd0, p}));
wire        j_ok   = (jx >= 11'sd0) && (jx < 11'sd16);
wire [ 3:0] c      = flip ? (4'd15 - jx[3:0]) : jx[3:0];

always @(posedge clk) begin
	we <= 1'b0;
	if (rst) begin
		st      <= S_IDLE;
		busy    <= 1'b0;
		rom_req <= 1'b0;
		hv      <= 1'b0;
		dv      <= 1'b0;
	end else begin
		// draw: 8 pixels per read
		if (d_take) begin
			dv   <= 1'b1;
			dd   <= hd;  dyl <= hy;  dxb <= hx;  dfx <= hfx;  dpri <= hpri;  dcol <= hcol;
			p    <= 3'd0;
			hv   <= 1'b0;
		end else if (dv) begin
			if (p == 3'd7) dv <= 1'b0;
			else           p  <= p + 3'd1;
		end
		if (dv) begin
			we    <= j_ok && (pen != 4'd15);
			waddr <= {c, dyl};
			wdata <= {dpri, dcol, pen};
		end

		case (st)
		S_IDLE: if (start) begin
			busy    <= 1'b1;
			idx     <= 9'd511;
			cnt_spr <= 16'd0;
			st      <= S_RD;
		end
		S_RD: begin
			spr_addr <= idx;
			st       <= S_RD2;
		end
		S_RD2: st <= S_TEST;
		S_TEST: begin
			w0r <= spr_data[15:0];
			w1r <= spr_data[31:16];
			sx  <= e_x;
			sy  <= e_y;
			if (e_hit) begin
				cnt_spr <= cnt_spr + 16'd1;
				st      <= S_TILE;
			end else st <= S_NEXT;
		end
		S_TILE: begin
			t    <= t_lo_w;
			t_hi <= t_hi_w;
			y_hi <= y_hi_w;
			side <= 1'b0;
			st   <= S_HALF;
		end
		S_HALF: begin
			y  <= y_lo_w;
			st <= h_on ? S_LINE : S_NHALF;
		end
		S_LINE: st <= S_REQ;
		// one read in flight: asked when the holding register is free
		S_REQ: if (!hv) begin
			rom_addr <= {3'd0, tile, 7'd0} + (side ? 24'd64 : 24'd0) + {18'd0, row_e, 2'b00};
			rom_req  <= 1'b1;
			st       <= S_WAIT;
		end
		S_WAIT: if (rom_valid) begin
			rom_req <= 1'b0;
			hv   <= 1'b1;
			hd   <= rom_data;
			hy   <= y;
			hx   <= hx0 - b0s;
			hfx  <= flipx;
			hpri <= pri;
			hcol <= color;
			st   <= S_NLINE;
		end
		S_NLINE: begin
			if (y == y_hi) st <= S_NHALF;
			else begin
				y  <= y + 8'd1;
				st <= S_LINE;
			end
		end
		S_NHALF: begin
			if (!side) begin
				side <= 1'b1;
				st   <= S_HALF;
			end else if (t == t_hi) st <= S_NEXT;
			else begin
				t    <= t + 4'd1;
				side <= 1'b0;
				st   <= S_HALF;
			end
		end
		S_NEXT: begin
			if (idx == 9'd0) st <= S_FLUSH;
			else begin
				idx <= idx - 9'd1;
				st  <= S_RD;
			end
		end
		// the last reads are still to be drawn
		S_FLUSH: if (!hv && !dv) begin
			busy <= 1'b0;
			st   <= S_IDLE;
		end
		default: st <= S_IDLE;
		endcase
	end
end

endmodule

// =========================================================================
// The column renderer: frame, output raster, cut and camera, strips, ring, output
// =========================================================================
module Seibu_video_rot(
	input             rst,
	input             clk,
	input             pxl_cen,        // pixel of the game (clk / 8)

	input             rot_req,        // CRT Rotate on
	input             rot_ccw_req,    // 1 = counterclockwise
	input             rot_cut_req,    // 0 = fusion (all the columns), 1 = cut (one column per line)
	input      [ 4:0] rot_pos_req,    // cut: position of the window, in columns, signed (-8..+8), zero = centred
	input             rot_follow_req, // cut: the window follows the planes (camera)
	input      [15:0] cam_x0, cam_x1, // line-buffer columns of the centre of the planes (Seibu_rot_cam)
	input      [ 1:0] cam_on,         // planes in play
	output reg        rot_act,        // rotation active: the ports pass here

	// registers of the game
	input             flip,
	input      [ 8:0] bg_scroll_x, fg_scroll_x,
	input      [ 7:0] bg_scroll_y, fg_scroll_y, tx_scroll_y,
	input             en_bg, en_fg, en_txt, en_spr,

	// raster of the game
	input      [ 9:0] H,              // pixel counter of the line
	input      [ 9:0] h_last,         // its last value
	input      [ 8:0] vdump,          // line counter: 0 = first line of the vertical sync

	// video ports of the RAMs
	output     [10:0] bg_vaddr,   input [15:0] bg_vdata,
	output     [10:0] fg_vaddr,   input [15:0] fg_vdata,
	output     [10:0] tx_vaddr,   input [15:0] tx_vdata,
	output     [ 8:0] spr_addr,   input [63:0] spr_data,
	// palette (video port: one clock of latency), 4 bits per channel
	output reg [10:0] mix_addr,   input [ 3:0] pal_r, pal_g, pal_b,

	// graphics ROM, one port per layer
	output            bg_req,  output [23:0] bg_addr,  input [31:0] bg_data,  input bg_valid,
	output            fg_req,  output [23:0] fg_addr,  input [31:0] fg_data,  input fg_valid,
	output            tx_req,  output [23:0] tx_addr,  input [31:0] tx_data,  input tx_valid,
	output            sp_req,  output [23:0] sp_addr,  input [31:0] sp_data,  input sp_valid,

	// turned output
	output reg [ 7:0] rot_r, rot_g, rot_b,
	output reg        rot_ce,
	output reg        rot_hb, rot_vb,
	output     [ 9:0] out_x,          // pixel of the turned picture on the output (0..223 in the window)
	output     [ 8:0] out_y           // its line (0..N-1)
);

localparam [8:0] W  = 9'd256;      // columns of the game
localparam [7:0] Hr = 8'd224;      // lines of the game
// Horizontal window, centred where the one of the game is: the game shows 256 pixels of 8 clocks from pixel 96
// of its line, centre at (96 + 128) * 8 = 1792 clocks; here 224 pixels of 6 clocks: (1792 - 224 * 3) / 6 = 186.7
localparam [9:0] O_START = 10'd187;
localparam [9:0] O_END   = O_START + 10'd224;

// =====================================================================
// Frame: lines of the frame, start of the computation, change of mode
// =====================================================================
reg  [8:0] vdump_l;
reg  [8:0] v_last = 9'd262;
reg        fpar;
reg        ccw;
reg        flp;                    // flip of the board, for the whole frame
reg  [8:0] N;                      // visible lines of the output
reg        cut;
reg  [4:0] cpos;
reg        follow;

wire vchg   = (vdump != vdump_l);
wire fstart = vchg && (vdump == v_last);   // start of line v_last

always @(posedge clk) begin
	vdump_l <= vdump;
	if (vchg && (vdump == 9'd0)) v_last <= vdump_l;
	if (rst) begin
		rot_act <= 1'b0;
		fpar    <= 1'b0;
		follow  <= 1'b0;
	end else if (fstart) begin
		rot_act <= rot_req;
		ccw     <= rot_ccw_req;
		cut     <= rot_cut_req;
		cpos    <= rot_pos_req;
		follow  <= rot_follow_req;
		flp     <= flip;
		N       <= v_last + 9'd1 - 9'd23;
		fpar    <= ~fpar;
	end
end

// =====================================================================
// Output raster: 512 pixels of 6 clocks, aligned to the line of the game
// =====================================================================
wire line_start = pxl_cen && (H == h_last);    // in the clock after it H = 0
reg  [2:0] s6;
reg  [9:0] ohcnt;
always @(posedge clk) begin
	if (line_start) begin
		s6    <= 3'd0;
		ohcnt <= 10'd0;
	end else if (s6 == 3'd5) begin
		s6    <= 3'd0;
		ohcnt <= ohcnt + 10'd1;
	end else s6 <= s6 + 3'd1;
	rot_ce <= (s6 == 3'd4) && !line_start;    // high in the last clock of the pixel
end

// CUT: the N lines show the columns u = ustart .. ustart+N-1, one per line. The columns in excess are
// E = W - N (16 at 59.4 Hz); the window starts centred (E/2) and the menu moves it one column per step.
// Outside [0, E] it stops.
wire [ 9:0] cut_e  = (W > N) ? ({1'b0, W} - {1'b0, N}) : 10'd0;
wire [11:0] cut_s  = {3'b000, cut_e[9:1]} + {{7{cpos[4]}}, cpos};   // two's complement
reg  [ 8:0] ufix;                  // window at rest, from the position of the menu
reg  [ 8:0] cam;                   // window of the camera
reg  [ 8:0] ustart;
always @(posedge clk) begin
	ufix   <= cut_s[11] ? 9'd0 : (cut_s[9:0] > cut_e) ? cut_e[8:0] : cut_s[8:0];
	ustart <= !follow ? ufix : ({1'b0, cam} > cut_e) ? cut_e[8:0] : cam;
end

// CAMERA (Follow), as rmPowerSpikes: target = centre between the first and the last plane in play, wanted
// window = target - N/2 held in [0, E]; every frame the camera goes towards it by 4 / 2 / 1 columns if
// more than 64 / 16 / 4 are missing, otherwise it stays. No plane in play: towards the centre. It moves
// only at the start of a frame. Output column u = column in CW, W-1-column in CCW; with the flip the
// column is W-1-column.
wire [ 8:0] wm1  = W - 9'd1;
wire        cmir = flp ^ ccw;
reg  [ 8:0] cu0, cu1, cmin, cmax, cdes, cstp;
reg  [ 1:0] con;
reg         cany, cany3, cneg;
reg  [ 9:0] csum;
reg  [10:0] cerr;

function [8:0] cam_col(input [15:0] x, input [8:0] lim);
	cam_col = x[15] ? 9'd0 : (x > {7'd0, lim}) ? lim : x[8:0];
endfunction

wire [ 8:0] cc0  = cam_col(cam_x0, wm1);
wire [ 8:0] cc1  = cam_col(cam_x1, wm1);
wire [ 8:0] lo0  = con[0] ? cu0 : 9'h1ff, lo1 = con[1] ? cu1 : 9'h1ff;
wire [ 8:0] hi0  = con[0] ? cu0 : 9'd0,   hi1 = con[1] ? cu1 : 9'd0;
wire [10:0] cdraw = {2'b00, csum[9:1]} - {3'b000, N[8:1]};       // target - N/2, signed
wire [10:0] cabs  = cerr[10] ? (~cerr + 11'd1) : cerr;

always @(posedge clk) begin
	cu0   <= cmir ? (wm1 - cc0) : cc0;
	cu1   <= cmir ? (wm1 - cc1) : cc1;
	con   <= cam_on;
	cmin  <= (lo0 < lo1) ? lo0 : lo1;
	cmax  <= (hi0 > hi1) ? hi0 : hi1;
	cany  <= |con;
	csum  <= {1'b0, cmin} + {1'b0, cmax};
	cany3 <= cany;
	cdes  <= !cany3 ? cut_e[9:1] : cdraw[10] ? 9'd0 : (cdraw[9:0] > cut_e) ? cut_e[8:0] : cdraw[8:0];
	cerr  <= {2'b00, cdes} - {2'b00, cam};
	cneg  <= cerr[10];
	cstp  <= (cabs >= 11'd64) ? 9'd4 : (cabs >= 11'd16) ? 9'd2 : (cabs > 11'd4) ? 9'd1 : 9'd0;
	if (rst)
		cam <= 9'd0;
	else if (fstart)
		cam <= (rot_act && cut && follow) ? (cneg ? (cam - cstp) : (cam + cstp)) : ufix;
end

// output line: vdump in [16, 16+N)
wire [8:0] lrow   = vdump - 9'd16;
wire       lvis   = (vdump >= 9'd16) && (lrow < N) && rot_act;

// =====================================================================
// Weights of the line (integer DDA): line l covers [l*W, (l+1)*W) in units of 1/N of a column.
// c0 = first column, f = l*W - c0*N.
// =====================================================================
localparam [2:0] PR_IDLE = 3'd0, PR_CLR = 3'd1, PR_GO = 3'd2, PR_REND = 3'd3, PR_WAIT = 3'd4, PR_COMP = 3'd5;
reg  [2:0] pr;
reg  [8:0] c0;            // first column (output order u)
reg  [8:0] f;
reg  [8:0] wt0, wt1, wt2;
reg  [8:0] cons_c0;       // for the producer: the columns below c0 are free

wire [9:0] N10   = {1'b0, N};
wire [9:0] N2    = {N, 1'b0};
wire [9:0] f_w   = {1'b0, f} + {1'b0, W};
wire [9:0] f_nx  = (f_w >= N2) ? (f_w - N2) : (f_w >= N10) ? (f_w - N10) : f_w;
wire [8:0] c_inc = (f_w >= N2) ? 9'd2 : (f_w >= N10) ? 9'd1 : 9'd0;
wire       lvis_next = (vdump >= 9'd16) && ((vdump - 9'd16) < N);

// weights of the line that starts at f: e = f + W
//   w0 = min(e, N) - f,  w1 = min(e, 2N) - N if e > N,  w2 = e - 2N if e > 2N
task set_w(input [9:0] ff);
	reg [9:0] e, w1e, w2e;
	begin
		e   = ff + {1'b0, W};
		wt0 <= ((e < N10) ? e[8:0] : N) - ff[8:0];
		w1e  = (e > N10) ? (((e < N2) ? e : N2) - N10) : 10'd0;
		w2e  = (e > N2)  ? (e - N2) : 10'd0;
		wt1 <= w1e[8:0];
		wt2 <= w2e[8:0];
	end
endtask

always @(posedge clk) begin
	if (fstart) begin
		c0 <= 9'd0;
		f  <= 9'd0;
	end else if (vchg && lvis_next) begin
		if (cut) begin
			// cut: one whole column per line (weight W = all)
			c0  <= (vdump == 9'd16) ? ustart : (c0 + 9'd1);
			wt0 <= W;
			wt1 <= 9'd0;
			wt2 <= 9'd0;
		end else if (vdump == 9'd16) begin
			c0 <= 9'd0;
			f  <= 9'd0;
			set_w(10'd0);
		end else begin
			c0 <= c0 + c_inc;
			f  <= f_nx[8:0];
			set_w(f_nx);
		end
	end
	if (fstart)            cons_c0 <= 9'd0;
	else if (lvis)         cons_c0 <= c0;
	else if (pr == PR_CLR) cons_c0 <= cut ? ustart : 9'd0;
end

// =====================================================================
// Producer: strips of 16 columns in output order
// =====================================================================
reg  [ 4:0] sn;               // strip (0..15)
reg  [ 8:0] x0;               // first screen column of the strip
reg  [12:0] clr;
reg         eng_go;
reg  [ 8:0] cols_done;
reg  [12:0] cp;               // mixing: {column, line}
reg         cp_run;
reg  [11:0] cp_a1;            // mixing: address of the data present
reg         cp_v1;
reg  [11:0] cl_a;             // clearing behind the mixing
reg         cl_we;
wire        cp_tail = cp_v1 | cl_we;

// scroll of the strip, taken when it starts
reg  [ 8:0] bg_sx, fg_sx;
reg  [ 7:0] bg_sy, fg_sy, tx_sy;

wire eng_rst = rst | fstart;
wire bg_busy, fg_busy, tx_busy, sp_busy;
wire eng_busy = bg_busy | fg_busy | tx_busy | sp_busy;
// last strip: all of them in the fusion, up to column ustart+N-1 in the cut
wire [9:0] cut_last = {1'b0, ustart} + {1'b0, N} - 10'd1;
wire [4:0] s_last   = cut ? cut_last[8:4] : 5'd15;

always @(posedge clk) begin
	eng_go <= 1'b0;
	if (rst) begin
		pr <= PR_IDLE;
	end else if (fstart) begin
		cols_done <= 9'd0;
		if (rot_req) begin
			sn  <= 5'd0;
			clr <= 13'd0;
			pr  <= PR_CLR;
		end else pr <= PR_IDLE;
	end else case (pr)
	PR_IDLE: ;
	// text and sprite buffers transparent at the start of the frame; meanwhile N and ustart are ready
	PR_CLR: begin
		clr <= clr + 13'd1;
		if (clr == 13'd4095) begin
			sn <= cut ? ustart[8:4] : 5'd0;
			pr <= PR_GO;
		end
	end
	PR_GO: begin
		x0     <= ccw ? (9'd240 - {sn[3:0], 4'd0}) : {1'b0, sn[3:0], 4'd0};
		bg_sx  <= bg_scroll_x;  bg_sy <= bg_scroll_y;
		fg_sx  <= fg_scroll_x;  fg_sy <= fg_scroll_y;
		tx_sy  <= tx_scroll_y;
		eng_go <= 1'b1;
		pr     <= PR_REND;
	end
	PR_REND: if (!eng_go && !eng_busy) pr <= PR_WAIT;
	// the ring has room: the columns of this strip replace those 64 before, which the output has passed
	PR_WAIT: if ({1'b0, sn, 4'd0} + 10'd16 <= {1'b0, cons_c0} + 10'd64) begin
		cp     <= 13'd0;
		cp_run <= 1'b1;
		pr     <= PR_COMP;
	end
	PR_COMP: if (!cp_run && !cp_tail) begin
		cols_done <= cols_done + 9'd16;
		if (sn == s_last) pr <= PR_IDLE;
		else begin
			sn <= sn + 5'd1;
			pr <= PR_GO;
		end
	end
	default: pr <= PR_IDLE;
	endcase
	// mixing: lines 0..Hr-1 of each column
	if (pr == PR_COMP && cp_run) begin
		if (cp[7:0] == Hr - 8'd1) begin
			if (cp[11:8] == 4'd15) cp_run <= 1'b0;
			cp <= {1'b0, cp[11:8] + 4'd1, 8'd0};
		end else cp <= cp + 13'd1;
	end
end

// TEXTS in the cut: the text layer moves with the window, with Fixed and with Follow. Window in screen
// columns: [h_sn, h_sn + N), h_sn = ustart in CW, E - ustart in CCW. A character near the first edge of the
// picture (column below W/4) keeps its distance from the first edge of the window (shift h_sn), one near
// the second edge (from W - W/4 up) from the second (h_sn - E), one in the middle stays in the middle
// (h_sn - E/2). Still for the whole frame, as ustart; outside the cut zero.
reg  signed [9:0] h_sn, d_lo, d_mid, d_hi;
wire cutting = rot_act && cut;
always @(posedge clk) begin
	h_sn  <= ccw ? ($signed({1'b0, cut_e[8:0]}) - $signed({1'b0, ustart})) : $signed({1'b0, ustart});
	d_lo  <= cutting ? h_sn : 10'sd0;
	d_hi  <= cutting ? (h_sn - $signed({1'b0, cut_e[8:0]})) : 10'sd0;
	d_mid <= cutting ? (h_sn - $signed({2'b00, cut_e[8:1]})) : 10'sd0;
end

// ---------------- engines ----------------
wire        bg_we, fg_we, tx_we, sp_we;
wire [11:0] bg_wa, fg_wa, tx_wa, sp_wa;
wire [ 7:0] bg_wd, fg_wd, tx_wd;
wire [ 8:0] sp_wd;
wire [15:0] sp_cnt;

Seibu_rot_tile u_bg(
	.rst(eng_rst), .clk(clk), .start(eng_go), .busy(bg_busy),
	.x0(x0), .flip(flp), .scroll_x(bg_sx), .scroll_y(bg_sy),
	.vram_addr(bg_vaddr), .vram_data(bg_vdata),
	.rom_req(bg_req), .rom_addr(bg_addr), .rom_data(bg_data), .rom_valid(bg_valid),
	.we(bg_we), .waddr(bg_wa), .wdata(bg_wd)
);
Seibu_rot_tile u_fg(
	.rst(eng_rst), .clk(clk), .start(eng_go), .busy(fg_busy),
	.x0(x0), .flip(flp), .scroll_x(fg_sx), .scroll_y(fg_sy),
	.vram_addr(fg_vaddr), .vram_data(fg_vdata),
	.rom_req(fg_req), .rom_addr(fg_addr), .rom_data(fg_data), .rom_valid(fg_valid),
	.we(fg_we), .waddr(fg_wa), .wdata(fg_wd)
);
Seibu_rot_text u_tx(
	.rst(eng_rst), .clk(clk), .start(eng_go), .busy(tx_busy),
	.x0(x0), .flip(flp), .scroll_y(tx_sy),
	.d_lo(d_lo), .d_mid(d_mid), .d_hi(d_hi), .zlo(9'd64), .zhi(9'd192),
	.vram_addr(tx_vaddr), .vram_data(tx_vdata),
	.rom_req(tx_req), .rom_addr(tx_addr), .rom_data(tx_data), .rom_valid(tx_valid),
	.we(tx_we), .waddr(tx_wa), .wdata(tx_wd)
);
Seibu_rot_spr u_sp(
	.rst(eng_rst), .clk(clk), .start(eng_go), .busy(sp_busy),
	.x0(x0), .flip(flp),
	.spr_addr(spr_addr), .spr_data(spr_data),
	.rom_req(sp_req), .rom_addr(sp_addr), .rom_data(sp_data), .rom_valid(sp_valid),
	.we(sp_we), .waddr(sp_wa), .wdata(sp_wd), .cnt_spr(sp_cnt)
);

// ---------------- strip buffers ----------------
wire [ 7:0] bg_q, fg_q, tx_q;
wire [ 8:0] sp_q;
wire [11:0] cp_ra = cp[11:0];

// text and sprites: the engine writes, or the clearing (start of the frame and behind the mixing, one
// clock after the read)
wire        o_clr_frame = (pr == PR_CLR);
wire        tx_bwe = o_clr_frame | cl_we | tx_we;
wire        sp_bwe = o_clr_frame | cl_we | sp_we;
wire [11:0] tx_bwa = o_clr_frame ? clr[11:0] : cl_we ? cl_a : tx_wa;
wire [11:0] sp_bwa = o_clr_frame ? clr[11:0] : cl_we ? cl_a : sp_wa;
wire [ 7:0] tx_bwd = (o_clr_frame | cl_we) ? 8'h0f  : tx_wd;
wire [ 8:0] sp_bwd = (o_clr_frame | cl_we) ? 9'h00f : sp_wd;

Seibu_rot_ram #(.DW(8), .AW(12)) u_bbg(.clk(clk), .we(bg_we),  .waddr(bg_wa),  .wdata(bg_wd),  .raddr(cp_ra), .q(bg_q));
Seibu_rot_ram #(.DW(8), .AW(12)) u_bfg(.clk(clk), .we(fg_we),  .waddr(fg_wa),  .wdata(fg_wd),  .raddr(cp_ra), .q(fg_q));
Seibu_rot_ram #(.DW(8), .AW(12)) u_btx(.clk(clk), .we(tx_bwe), .waddr(tx_bwa), .wdata(tx_bwd), .raddr(cp_ra), .q(tx_q));
Seibu_rot_ram #(.DW(9), .AW(12)) u_bsp(.clk(clk), .we(sp_bwe), .waddr(sp_bwa), .wdata(sp_bwd), .raddr(cp_ra), .q(sp_q));

// ---------------- mixing ----------------
// cp is a register and goes straight to the address of the strip RAMs: the data of address cp is there in
// the next clock, together with cp_a1. Mixer of the alt games (rmSeibuBloodBros.sv, mix_alt):
//   text > sprite of priority 0 > foreground > sprite > background > backdrop 0x00F
// Palette index: text 0x700, foreground 0x500, background 0x400 + {color, pen}; sprites {color, pen}.
always @(posedge clk) begin
	cp_v1 <= (pr == PR_COMP) && cp_run;
	cp_a1 <= cp[11:0];
	cl_we <= cp_v1;                // clears what it has just read
	cl_a  <= cp_a1;
end

wire        fg_op = (fg_q[3:0] != 4'hf);
wire        tx_op = (tx_q[3:0] != 4'hf);
wire        sp_op = (sp_q[3:0] != 4'hf);
wire [10:0] mix_idx = (en_txt & tx_op)            ? {3'b111, tx_q}      :
                      (en_spr & sp_op & ~sp_q[8]) ? {3'b000, sp_q[7:0]} :
                      (en_fg  & fg_op)            ? {3'b101, fg_q}      :
                      (en_spr & sp_op)            ? {3'b000, sp_q[7:0]} :
                       en_bg                      ? {3'b100, bg_q}      :
                                                    11'h00f;

// output column of column c of the strip: CW u = x, CCW u = W-1-x
wire [3:0]  cpc   = cp_a1[11:8];
wire [8:0]  u_cp  = ccw ? ({sn[3:0], 4'd0} + 9'd15 - {5'd0, cpc}) : ({sn[3:0], 4'd0} + {5'd0, cpc});

// ---------------- ring: 64 columns x 256 lines ----------------
reg  [13:0] ring_ra;
wire [10:0] ring_q;
Seibu_rot_ram #(.DW(11), .AW(14)) u_ring(
	.clk(clk), .we(cp_v1), .waddr({u_cp[5:0], cp_a1[7:0]}), .wdata(mix_idx),
	.raddr(ring_ra), .q(ring_q)
);

// labels: which column (and of which frame) is in every place of the ring
reg  [9:0] tag [0:63];
always @(posedge clk) if (cp_v1) tag[u_cp[5:0]] <= {fpar, u_cp};

// =====================================================================
// Consumer: for every output pixel 3 columns, palette, fusion in light
// =====================================================================
// Pixel q is prepared in slot q-2: ring addresses at phases 0..2 (data at phases 2..4), palette addresses
// at 2..4 (colors at 4, 5 and 0 of the next slot), sums at phases 4, 5, 0; in slot q-1: normalization (1, 2),
// root ready at phase 4, output at the CE at the end of slot q-1, shown in slot q.
wire [ 9:0] q_px   = ohcnt + 10'd2;
wire [ 9:0] p_px   = q_px - O_START;
wire [ 7:0] y_px   = ccw ? p_px[7:0] : (Hr - 8'd1 - p_px[7:0]);
wire [ 8:0] u0 = c0, u1 = c0 + 9'd1, u2 = c0 + 9'd2;

reg  [8:0]  wa, wb, wc;          // weights of the three reads in flight
reg         va, vb, vc;
reg  [17:0] acc_r, acc_g, acc_b;
reg  [17:0] np_r, np_g, np_b;
reg  [ 7:0] la_r, la_g, la_b;
wire [ 7:0] lq_r, lq_g, lq_b;
reg  [23:0] fin;

function tag_ok(input [8:0] u);
	tag_ok = (tag[u[5:0]] == {fpar, u}) && (u < W);
endfunction

wire [7:0]  sr  = pal_r * pal_r;
wire [7:0]  sg  = pal_g * pal_g;
wire [7:0]  sb  = pal_b * pal_b;

reg  [8:0]  wcur;
reg         vcur;
always @* begin
	case (s6)
		3'd4:    begin wcur = wa; vcur = va; end
		3'd5:    begin wcur = wb; vcur = vb; end
		default: begin wcur = wc; vcur = vc; end
	endcase
end
wire [17:0] pr_r = vcur ? ({10'd0, sr} * {9'd0, wcur}) : 18'd0;
wire [17:0] pr_g = vcur ? ({10'd0, sg} * {9'd0, wcur}) : 18'd0;
wire [17:0] pr_b = vcur ? ({10'd0, sb} * {9'd0, wcur}) : 18'd0;

// the weights of a pixel add up to W = 256: mean = sum / 256, rounded
function [7:0] nclamp(input [17:0] a);
	reg [10:0] m;
	begin
		m = {1'b0, a[17:8]} + {10'd0, a[7]};
		nclamp = (m > 11'd255) ? 8'd255 : m[7:0];
	end
endfunction

always @(posedge clk) begin
	case (s6)
	3'd0: begin
		ring_ra <= {u0[5:0], y_px};
		wa <= wt0;  va <= tag_ok(u0) && (wt0 != 9'd0);
		// third sum of the pixel before
		acc_r <= acc_r + pr_r;  acc_g <= acc_g + pr_g;  acc_b <= acc_b + pr_b;
	end
	3'd1: begin
		ring_ra <= {u1[5:0], y_px};
		wb <= wt1;  vb <= tag_ok(u1) && (wt1 != 9'd0);
		np_r <= acc_r;  np_g <= acc_g;  np_b <= acc_b;
	end
	3'd2: begin
		ring_ra  <= {u2[5:0], y_px};
		wc <= wt2;  vc <= tag_ok(u2) && (wt2 != 9'd0);
		mix_addr <= ring_q;
		la_r <= nclamp(np_r);  la_g <= nclamp(np_g);  la_b <= nclamp(np_b);
	end
	3'd3: begin
		mix_addr <= ring_q;
	end
	3'd4: begin
		mix_addr <= ring_q;
		acc_r <= pr_r;  acc_g <= pr_g;  acc_b <= pr_b;
		fin   <= {lq_r, lq_g, lq_b};
	end
	3'd5: begin
		acc_r <= acc_r + pr_r;  acc_g <= acc_g + pr_g;  acc_b <= acc_b + pr_b;
	end
	default: ;
	endcase
end

// root in light: lq = round(255 * sqrt(m) / 15); for an exact square c^2 it gives {c, c}, the 8 bits of the game
Seibu_rot_sqrt u_sq_r(.clk(clk), .a(la_r), .q(lq_r));
Seibu_rot_sqrt u_sq_g(.clk(clk), .a(la_g), .q(lq_g));
Seibu_rot_sqrt u_sq_b(.clk(clk), .a(la_b), .q(lq_b));

// ---------------- output ----------------
wire       hnext = (ohcnt + 10'd1 >= O_START) && (ohcnt + 10'd1 < O_END);
always @(posedge clk) begin
	if (line_start) begin
		rot_hb <= 1'b1;
		{rot_r, rot_g, rot_b} <= 24'd0;
	end else if (s6 == 3'd5) begin
		rot_hb <= ~hnext;
		rot_vb <= ~lvis;
		{rot_r, rot_g, rot_b} <= (hnext && lvis) ? fin : 24'd0;
	end
end

assign out_x = ohcnt - O_START;
assign out_y = lrow;

// ---------------- bench ----------------
`ifdef SIMULATION
// columns shown before they were ready (black)
integer late_px = 0;
always @(posedge clk) if (s6 == 3'd0 && lvis && (q_px >= O_START) && (q_px < O_END)) begin
	if ((wt0 != 0 && !tag_ok(u0)) || (wt1 != 0 && !tag_ok(u1)) || (wt2 != 0 && !tag_ok(u2)))
		late_px <= late_px + 1;
end
`endif

endmodule

// =========================================================================
// Root: 256 x 8 bits, lut[m] = round(255 * sqrt(m) / 15), 255 from m = 225 up; for m = c^2 exact {c, c}.
// The path starts from the folder of the project, as the other .hex files.
// =========================================================================
module Seibu_rot_sqrt(
	input            clk,
	input      [7:0] a,
	output reg [7:0] q
);
	reg [7:0] lut [0:255];
	initial $readmemh("rtl/Seibu/rot_sqrt.hex", lut);
	always @(posedge clk) q <= lut[a];
endmodule
