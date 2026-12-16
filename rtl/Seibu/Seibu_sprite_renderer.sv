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

/*  Seibu sprite renderer: SEI0211 (D-Con, SD Gundam) and SEI0210 in its "alt" format (Blood Bros,
    Sky Smasher). The two chips draw the same way (MAME sei021x_sei0220_spr.cpp): tiles 16x16 at 4
    bits per pixel in the tile format of the layers, numbered column by column (code + x * height + y),
    pen 15 transparent, entry 0 drawn last so that it wins. Only the fields of an entry differ:

      field          SEI0211                    SEI0210 alt
      enable         w0[15] = 1                 w0[15] = 0
      flip X / Y     w0[14] / w0[13]            w0[13] / w0[14]
      width-1 / h-1  w0[12:10] / w0[9:7]        w0[9:7] / w0[6:4]
      color          w0[5:0]                    w0[3:0]
      priority       w1[15:14]                  w0[11] (to pri_code[0])
      tile           w1[13:0]                   w1[12:0]
      X, Y           w2[8:0], w3[8:0], 0x180..0x1FF negative; Y is 16 lines up (as measured on the board)

    Entries: 256 (SEI0211, 2 KB of RAM) or 512 (alt, 4 KB). The sprite RAM is read one entry per read,
    the four words together (spr_data = {w3, w2, w1, w0}), and scanned one entry per clock: the scan
    of 512 entries takes about 512 of the 3072 clocks of a line at 48 MHz, the rest goes to the tiles.

    Work for a line, as in the SD Gundam renderer: scan from the last entry down to 0 for the entries on
    the next line; for each, two 32-bit reads per tile (left and right 8 pixels) on the sprite graphics
    port, a queue of two reads, the draw of 8 pixels per read. Two line buffers of 512 x 14 bits
    {color, priority, 0, pen}, each with its own write port (draw into the hidden one, clear of the shown
    one as it is read) and its own registered read: M10K. The read mux is after the registered reads.
*/

module Seibu_sprite_renderer (
	input  wire        clk,
	input  wire        reset,
	input  wire        ce_pix,

	input  wire  [9:0] hpos,        // line-buffer position read for this pixel
	input  wire  [8:0] vpos,        // line on the screen, 0..223
	input  wire        de,
	input  wire        layer_en,
	input  wire        new_line,
	input  wire        alt,         // 1: SEI0210 alt format, 512 entries; 0: SEI0211, 256 entries
	// origin of the sprites per game: y16 = the sprites are 16 lines up (the games whose visible area starts at
	// line 16: SD Gundam, Blood Bros, Sky Smasher; D-Con starts at line 0); x1 = one pixel to the right (D-Con)
	input  wire        y16,
	input  wire        x1,

	// Sprite RAM read port: registered, data two clocks after spr_addr is set
	output reg   [8:0] spr_addr,
	input  wire [63:0] spr_data,    // {w3, w2, w1, w0}

	// Sprite graphics ROM: req held until valid, one-cycle valid with the data
	output reg         rom_req,
	output reg  [23:0] rom_addr,
	input  wire [31:0] rom_data,
	input  wire        rom_valid,

	// Pixel
	output reg         opaque,
	output reg  [10:0] pen_index,   // sprite palette base 0
	output reg   [1:0] pri_code
);

	// ─── Line buffers ───────────────────────────────────────────────────────────────────────────────
	// Word: [13:8] color, [7:6] priority code, [5:4] 0, [3:0] pen. Pen 15 = empty.
	localparam [13:0] LB_EMPTY = 14'h003F;
	(* ramstyle = "M10K" *) reg [13:0] linebuf0 [0:511];
	(* ramstyle = "M10K" *) reg [13:0] linebuf1 [0:511];
	reg        active_buf = 1'b0;   // buffer shown; sprites are drawn into the other one

	// ─── Entry under test in the scan (spr_data), only what the test needs ──────────────────────────
	wire [15:0] e_w0 = spr_data[15:0];
	wire [15:0] e_w3 = spr_data[63:48];
	wire        e_enable = alt ? ~e_w0[15] : e_w0[15];
	wire  [2:0] e_sizey  = alt ? e_w0[6:4] : e_w0[9:7];
	wire  [8:0] e_yraw   = e_w3[8:0];
	wire signed [10:0] y_org = y16 ? 11'sd16 : 11'sd0;
	wire signed [10:0] e_y = ((e_yraw >= 9'h180) ? ({2'b00, e_yraw} - 11'h200) : {2'b00, e_yraw}) - y_org;
	wire  [3:0] e_h      = {1'b0, e_sizey} + 4'd1;

	// Line being drawn: the next one (223 -> 0)
	wire  [8:0] target_y = (vpos == 9'd223) ? 9'd0 : (vpos + 9'd1);
	wire signed [10:0] e_dy = {2'b00, target_y} - e_y;
	wire        e_hit    = e_enable && (e_dy >= 0) && (e_dy < {3'd0, e_h, 4'd0}) && layer_en;

	// Entry being drawn, latched at the hit
	reg [15:0] sp_w0 = 16'd0, sp_w1 = 16'd0, sp_w2 = 16'd0, sp_w3 = 16'd0;
	wire        sp_flipx = alt ? sp_w0[13]  : sp_w0[14];
	wire        sp_flipy = alt ? sp_w0[14]  : sp_w0[13];
	wire  [2:0] sp_sizex = alt ? sp_w0[9:7] : sp_w0[12:10];
	wire  [2:0] sp_sizey = alt ? sp_w0[6:4] : sp_w0[9:7];
	wire  [5:0] sp_color = alt ? {2'b00, sp_w0[3:0]} : sp_w0[5:0];
	wire  [1:0] sp_pri   = alt ? {1'b0, sp_w0[11]}   : sp_w1[15:14];
	wire [13:0] sp_code  = alt ? {1'b0, sp_w1[12:0]} : sp_w1[13:0];
	wire  [8:0] sp_xraw  = sp_w2[8:0];
	wire  [8:0] sp_yraw  = sp_w3[8:0];
	wire signed [10:0] sp_x = ((sp_xraw >= 9'h180) ? ({2'b00, sp_xraw} - 11'h200) : {2'b00, sp_xraw}) + (x1 ? 11'sd1 : 11'sd0);
	wire signed [10:0] sp_y = ((sp_yraw >= 9'h180) ? ({2'b00, sp_yraw} - 11'h200) : {2'b00, sp_yraw}) - y_org;
	wire  [3:0] sp_w = {1'b0, sp_sizex} + 4'd1;    // 1..8 tiles
	wire  [3:0] sp_h = {1'b0, sp_sizey} + 4'd1;

	wire signed [10:0] dy_top  = {2'b00, target_y} - sp_y;
	wire  [3:0] tile_y_in  = dy_top[7:4];
	wire  [3:0] row_in     = dy_top[3:0];
	wire  [3:0] eff_tile_y = sp_flipy ? (sp_h - 4'd1 - tile_y_in) : tile_y_in;
	wire  [3:0] eff_row    = sp_flipy ? (4'd15 - row_in)          : row_in;

	reg   [3:0] tile_x_pf = 4'd0;   // tile of the entry being fetched
	reg         pf_side   = 1'b0;   // 0 = left 8 pixels, 1 = right 8 pixels
	wire  [3:0] eff_tile_x = sp_flipx ? (sp_w - 4'd1 - tile_x_pf) : tile_x_pf;
	wire [13:0] cur_tile   = sp_code + ({10'd0, eff_tile_x} * {10'd0, sp_h}) + {10'd0, eff_tile_y};

	reg  [13:0] cur_tile_r = 14'd0;
	reg   [3:0] eff_row_r  = 4'd0;
	reg signed [10:0] dx_base_r = 11'sd0;   // x of the tile on the line

	// ─── Queue between fetch and draw: {data, color, pri, flip X, side, x of the tile} ──────────────
	localparam int QW = 32 + 6 + 2 + 1 + 1 + 11;
	reg  [QW-1:0] q0 = '0, q1 = '0;
	reg     [1:0] q_count = 2'd0;
	wire [QW-1:0] q_in = {rom_data, sp_color, sp_pri, sp_flipx, pf_side, dx_base_r};

	// ─── Draw ───────────────────────────────────────────────────────────────────────────────────────
	reg  [QW-1:0] dec_q    = '0;
	reg           dec_busy = 1'b0;
	reg     [2:0] dec_step = 3'd0;
	wire          dec_load = (q_count != 2'd0) && (!dec_busy || (dec_step == 3'd7));

	wire   [31:0] d_data  = dec_q[QW-1 -: 32];
	wire    [5:0] d_color = dec_q[20:15];
	wire    [1:0] d_pri   = dec_q[14:13];
	wire          d_flipx = dec_q[12];
	wire          d_side  = dec_q[11];
	wire signed [10:0] d_dx = dec_q[10:0];

	// Pixel order: bytes 3, 2 for columns 0..3, bytes 1, 0 for columns 4..7; planes {8, 12, 0, 4}, MSB first
	wire    [7:0] byte_lo = dec_step[2] ? d_data[15:8] : d_data[31:24];
	wire    [7:0] byte_hi = dec_step[2] ? d_data[7:0]  : d_data[23:16];
	wire    [1:0] sub     = 2'd3 - dec_step[1:0];
	wire    [3:0] pen     = {byte_lo[7 - {1'b0, sub}], byte_lo[3 - {1'b0, sub}],
	                         byte_hi[7 - {1'b0, sub}], byte_hi[3 - {1'b0, sub}]};
	wire    [4:0] eff_col = d_flipx ? (5'd15 - {1'b0, d_side, dec_step}) : {1'b0, d_side, dec_step};
	wire signed [10:0] dx = d_dx + {6'd0, eff_col};
	wire          dec_we  = dec_busy && (pen != 4'd15) && (dx >= 0) && (dx < 11'sd320);
	wire   [13:0] dec_data = {d_color, d_pri, 2'b00, pen};

	// ─── Scan and fetch ─────────────────────────────────────────────────────────────────────────────
	localparam [2:0]
		S_IDLE  = 3'd0,    // waiting for the first line
		S_SCAN  = 3'd1,    // one entry per clock: issue the next read, test the entry whose data is in
		S_TADDR = 3'd2,    // tile number, row and x of the tile, registered
		S_REQ   = 3'd3,    // read address, request up (when the queue has room)
		S_WAIT  = 3'd4,    // waiting for the data
		S_DONE  = 3'd5;    // all entries done
	reg   [2:0] st = S_IDLE;

	// Scan pipeline: spr_addr set at clock t, RAM output at t+1, entry tested at t+2
	reg   [8:0] iss_idx  = 9'd0;    // next entry to read
	reg         iss_more = 1'b0;    // entries left to read
	reg   [8:0] idx_a = 9'd0;  reg v_a = 1'b0;   // entry on spr_addr now
	reg   [8:0] idx_b = 9'd0;  reg v_b = 1'b0;   // entry on spr_data now
	reg   [8:0] res_idx  = 9'd0;    // where the scan resumes after a hit
	reg         res_more = 1'b0;

	wire vpos_visible   = (vpos < 9'd224);
	wire gated_new_line = new_line & vpos_visible;
	wire line_idle      = ((st == S_IDLE) || (st == S_DONE)) && (q_count == 2'd0) && !dec_busy;
	wire q_push         = (st == S_WAIT) && rom_valid;
	wire last_tile      = (tile_x_pf == sp_w - 4'd1);

	always @(posedge clk) begin
		if (reset) begin
			st         <= S_IDLE;
			spr_addr   <= 9'd0;
			rom_req    <= 1'b0;
			rom_addr   <= 24'd0;
			tile_x_pf  <= 4'd0;
			pf_side    <= 1'b0;
			active_buf <= 1'b0;
			sp_w0 <= 16'd0; sp_w1 <= 16'd0; sp_w2 <= 16'd0; sp_w3 <= 16'd0;
			cur_tile_r <= 14'd0;
			eff_row_r  <= 4'd0;
			dx_base_r  <= 11'sd0;
			iss_more   <= 1'b0;
			v_a        <= 1'b0;
			v_b        <= 1'b0;
		end else if (gated_new_line && line_idle) begin
			// New line: swap and scan from the last entry
			active_buf <= ~active_buf;
			iss_idx    <= alt ? 9'd511 : 9'd255;
			iss_more   <= 1'b1;
			v_a        <= 1'b0;
			v_b        <= 1'b0;
			st         <= S_SCAN;
		end else begin
			case (st)
				S_SCAN: begin
					if (v_b && e_hit) begin
						sp_w0     <= spr_data[15:0];
						sp_w1     <= spr_data[31:16];
						sp_w2     <= spr_data[47:32];
						sp_w3     <= spr_data[63:48];
						res_idx   <= idx_b - 9'd1;
						res_more  <= (idx_b != 9'd0);
						v_a       <= 1'b0;
						v_b       <= 1'b0;
						tile_x_pf <= 4'd0;
						pf_side   <= 1'b0;
						st        <= S_TADDR;
					end else if (v_b && (idx_b == 9'd0)) begin
						st <= S_DONE;
					end else begin
						idx_b <= idx_a;
						v_b   <= v_a;
						if (iss_more) begin
							spr_addr <= iss_idx;
							idx_a    <= iss_idx;
							v_a      <= 1'b1;
							iss_idx  <= iss_idx - 9'd1;
							iss_more <= (iss_idx != 9'd0);
						end else begin
							v_a <= 1'b0;
						end
					end
				end
				S_TADDR: begin
					cur_tile_r <= cur_tile;
					eff_row_r  <= eff_row;
					dx_base_r  <= sp_x + {3'd0, tile_x_pf, 4'd0};
					st         <= S_REQ;
				end
				S_REQ: begin
					// One read in flight and at most two in the queue: ask only with room for the answer
					if (q_count != 2'd2) begin
						rom_addr <= {3'd0, cur_tile_r, 7'd0} + (pf_side ? 24'd64 : 24'd0) + {18'd0, eff_row_r, 2'd0};
						rom_req  <= 1'b1;
						st       <= S_WAIT;
					end
				end
				S_WAIT: begin
					if (rom_valid) begin
						rom_req <= 1'b0;      // low at least one cycle before the next request
						if (!pf_side) begin
							pf_side <= 1'b1;
							st      <= S_REQ;
						end else begin
							pf_side <= 1'b0;
							if (!last_tile) begin
								tile_x_pf <= tile_x_pf + 4'd1;
								st        <= S_TADDR;
							end else if (res_more) begin
								iss_idx  <= res_idx;
								iss_more <= 1'b1;
								st       <= S_SCAN;
							end else begin
								st <= S_DONE;
							end
						end
					end
				end
				default: ;   // S_IDLE, S_DONE: wait for the next line
			endcase
		end
	end

	// Queue: push the read when it arrives, pop when the draw takes it
	always @(posedge clk) begin
		if (reset) begin
			q_count <= 2'd0;
			q0      <= '0;
			q1      <= '0;
		end else begin
			case ({q_push, dec_load})
				2'b10: begin
					if (q_count == 2'd0) q0 <= q_in;
					else                 q1 <= q_in;
					q_count <= q_count + 2'd1;
				end
				2'b01: begin
					q0      <= q1;
					q_count <= q_count - 2'd1;
				end
				2'b11: begin
					if (q_count == 2'd1) q0 <= q_in;
					else begin
						q0 <= q1;
						q1 <= q_in;
					end
				end
				default: ;
			endcase
		end
	end

	// Draw: 8 pixels per read, the next read starts right after the 8th
	always @(posedge clk) begin
		if (reset) begin
			dec_busy <= 1'b0;
			dec_step <= 3'd0;
			dec_q    <= '0;
		end else if (dec_load) begin
			dec_q    <= q0;
			dec_busy <= 1'b1;
			dec_step <= 3'd0;
		end else if (dec_busy) begin
			if (dec_step == 3'd7) dec_busy <= 1'b0;
			else                  dec_step <= dec_step + 3'd1;
		end
	end

	// ─── Clear as read ──────────────────────────────────────────────────────────────────────────────
	// The pixel read at ce_pix is cleared the next cycle, in the buffer it was read from. During reset
	// both buffers are cleared. These registers run during reset by design.
	reg  [8:0] clr_addr = 9'd0;
	reg        clr_we   = 1'b0;
	reg        clr_buf  = 1'b0;
	reg        clr_both = 1'b0;
	always @(posedge clk) begin
		clr_we   <= ce_pix && (hpos < 10'd320);
		clr_addr <= hpos[8:0];
		clr_buf  <= active_buf;
		clr_both <= reset;
	end

	// Write port of each buffer: the draw writes the buffer not shown, the clear the buffer shown.
	// They never meet: the swap comes at hpos 0 of the timing, after the last read of the line.
	wire dec_to0 = dec_we && active_buf;
	wire dec_to1 = dec_we && !active_buf;
	wire clr_to0 = clr_we && (clr_both || !clr_buf);
	wire clr_to1 = clr_we && (clr_both ||  clr_buf);

	always @(posedge clk) begin
		if (dec_to0)      linebuf0[dx[8:0]]  <= dec_data;
		else if (clr_to0) linebuf0[clr_addr] <= LB_EMPTY;
	end
	always @(posedge clk) begin
		if (dec_to1)      linebuf1[dx[8:0]]  <= dec_data;
		else if (clr_to1) linebuf1[clr_addr] <= LB_EMPTY;
	end

	// ─── Read side ──────────────────────────────────────────────────────────────────────────────────
	// Each buffer read registered on its own every clock; the mux and the ce_pix register after them.
	reg [13:0] rq0 = 14'd0, rq1 = 14'd0;
	always @(posedge clk) rq0 <= linebuf0[hpos[8:0]];
	always @(posedge clk) rq1 <= linebuf1[hpos[8:0]];

	reg [13:0] read_data = 14'd0;
	reg        de_d      = 1'b0;
	reg        valid_d   = 1'b0;
	always @(posedge clk) if (ce_pix) begin
		read_data <= active_buf ? rq1 : rq0;
		de_d      <= de;
		valid_d   <= layer_en & (hpos < 10'd320);
	end
	wire [3:0] read_pen   = read_data[3:0];
	wire [1:0] read_pri   = read_data[7:6];
	wire [5:0] read_color = read_data[13:8];

	always @(posedge clk) begin
		if (reset) begin
			opaque    <= 1'b0;
			pen_index <= 11'd0;
			pri_code  <= 2'd0;
		end else if (ce_pix) begin
			if (de_d & valid_d & (read_pen != 4'd15)) begin
				opaque    <= 1'b1;
				pen_index <= {1'b0, read_color, read_pen};
				pri_code  <= read_pri;
			end else begin
				opaque    <= 1'b0;
				pen_index <= 11'd0;
				pri_code  <= 2'd0;
			end
		end
	end

endmodule
