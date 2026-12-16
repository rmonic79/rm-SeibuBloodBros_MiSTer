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

/*  Seibu tile layer, 16x16 tiles, 4 bits per pixel: BG, MG and FG of all the games of the core.

    The tile format is the same in every game (MAME dcon_tilelayout = bloodbro spritelayout: planes
    {8,12,0,4}, 128 bytes per tile, a row of 16 pixels in two 32-bit reads). What changes per game
    comes in as inputs, constant while a game runs:
      color_base  palette base of the layer (BG 0x400; FG 0x600 or 0x500; MG 0x500)
      transp      pen 15 transparent (FG, MG) or opaque (BG)
      map_h16     map of 32x16 tiles (Blood Bros, Sky Smasher) instead of 32x32
      gfx_bank    ORed into the tile number (the MG of D-Con and SD Gundam), 0 otherwise

    Work for a line: during line N the tiles of line N+1 are fetched (21 tiles: 320 pixels plus the
    partial one) and decoded into the half of the line buffer that is not shown; at new_line the two
    halves swap. The line buffer is ONE array of 1024 x 12 bits addressed {half, x}, written and read
    in two always blocks of their own, so that it is inferred in M10K.

    Output: the pixel at line-buffer position hpos two ce_pix after hpos is presented, as in the
    SD Gundam renderer this replaces (read registered on ce_pix, then the output register).
*/

module Seibu_tile_layer (
	input  wire        clk,
	input  wire        reset,
	input  wire        ce_pix,
	input  wire  [9:0] hpos,          // line-buffer position read for this pixel
	input  wire  [8:0] vpos,          // line on the screen, 0..223 (the prefetch works for vpos+1)
	input  wire        de,
	input  wire        layer_en,
	input  wire        new_line,
	// per game
	input  wire        fetch_en,      // 0: the layer does not exist in this game (MG of Blood Bros): no fetch
	input  wire [10:0] color_base,
	input  wire        transp,
	input  wire        map_h16,
	// scroll and bank, latched at the start of each line
	input  wire [15:0] scroll_x,
	input  wire [15:0] scroll_y,
	input  wire [15:0] gfx_bank,
	// tile RAM (video port of a dual-port RAM, one clock of latency)
	output reg  [10:0] vram_addr,
	input  wire [15:0] vram_data,
	// graphics ROM: req held until valid, valid one cycle with {word a, word a+1}
	output reg         rom_req,
	output reg  [23:0] rom_addr,
	input  wire [31:0] rom_data,
	input  wire        rom_valid,
	// pixel
	output reg         opaque,
	output reg  [10:0] pen_index
);

	// ─── Line buffer: {half, x}, entry {color[3:0], transparent, 3'b000, pen[3:0]} ───────────────────
	(* ramstyle = "M10K" *) reg [11:0] linebuf [0:1023];
	reg        lb_we    = 1'b0;
	reg  [9:0] lb_waddr = 10'd0;
	reg [11:0] lb_wdata = 12'd0;
	reg [11:0] lb_q     = 12'd0;
	reg        active_buf = 1'b0;     // half shown; the other one is being filled

	always @(posedge clk) if (lb_we) linebuf[lb_waddr] <= lb_wdata;
	always @(posedge clk) lb_q <= linebuf[{active_buf, hpos[8:0]}];

	// ─── Prefetcher ─────────────────────────────────────────────────────────────────────────────────
	reg  [4:0] tile_col_pf;
	reg  [3:0] pf_state;
	reg [11:0] pf_tile_idx;
	reg  [3:0] pf_tile_clr;
	reg        pf_side;
	reg [31:0] pf_rom_data;
	reg  [3:0] decode_step;

	localparam PF_IDLE     = 4'd0;
	localparam PF_VRAM_R   = 4'd1;
	localparam PF_VRAM_W   = 4'd2;
	localparam PF_VRAM_W2  = 4'd3;   // tile RAM data valid
	localparam PF_ROM_REQ  = 4'd4;
	localparam PF_ROM_W    = 4'd5;
	localparam PF_DECODE   = 4'd6;
	localparam PF_NEXT     = 4'd7;
	localparam PF_DONE     = 4'd8;
	localparam PF_ROM_ADDR = 4'd9;   // tile number and x of the tile registered (short paths)

	// The line fetched is the next one; during the last visible line, line 0 of the next frame.
	// During the vertical blank nothing is fetched, so the line 0 fetched during line 223 stays.
	localparam [8:0] V_VISIBLE = 9'd224;
	wire [15:0] target_y = (vpos == V_VISIBLE - 9'd1) ? 16'd0 : ({7'd0, vpos} + 16'd1);
	wire vpos_visible   = (vpos < V_VISIBLE);
	wire gated_new_line = new_line & vpos_visible & fetch_en;

	// Scroll and bank latched at the start of the line: the CPU may write them while the line is fetched
	reg [15:0] scroll_x_l, scroll_y_l, gfx_bank_l;
	wire pf_line_start = (pf_state == PF_IDLE || pf_state == PF_DONE) && gated_new_line;
	always @(posedge clk) if (reset) begin
		scroll_x_l <= 16'd0; scroll_y_l <= 16'd0; gfx_bank_l <= 16'd0;
	end else if (pf_line_start) begin
		scroll_x_l <= scroll_x;
		scroll_y_l <= scroll_y;
		gfx_bank_l <= gfx_bank;
	end

	wire [15:0] eff_y_pf  = target_y + scroll_y_l;
	wire  [4:0] tile_y_pf = eff_y_pf[8:4];
	wire  [3:0] row_pf    = eff_y_pf[3:0];

	wire [4:0] first_tile_x    = scroll_x_l[8:4];
	wire [3:0] first_pixel_off = scroll_x_l[3:0];
	wire [4:0] cur_tile_x      = first_tile_x + tile_col_pf;
	wire signed [10:0] dst_x_signed = ({1'b0, tile_col_pf, 4'd0}) - {7'd0, first_pixel_off};

	wire [12:0] effective_tile_idx = {1'b0, pf_tile_idx} | gfx_bank_l[12:0];
	reg  [12:0] eff_tile_idx_r;
	reg signed [10:0] dst_x_base_r;

	// Decode of the 8 pixels of a 32-bit read (MAME readbit, MSB first; planes {8,12,0,4})
	wire [7:0] dec_byte_lo = (decode_step[2] == 1'b0) ? pf_rom_data[31:24] : pf_rom_data[15:8];
	wire [7:0] dec_byte_hi = (decode_step[2] == 1'b0) ? pf_rom_data[23:16] : pf_rom_data[7:0];
	wire [1:0] dec_sub     = 2'd3 - decode_step[1:0];
	wire [3:0] dec_pen     = {dec_byte_lo[7 - {1'b0, dec_sub}], dec_byte_lo[3 - {1'b0, dec_sub}],
	                          dec_byte_hi[7 - {1'b0, dec_sub}], dec_byte_hi[3 - {1'b0, dec_sub}]};
	wire       dec_transp  = transp && (dec_pen == 4'd15);
	wire signed [10:0] dec_dx = dst_x_base_r + (pf_side ? 11'sd8 : 11'sd0) + {8'd0, decode_step[2:0]};

	always @(posedge clk) begin
		if (reset) begin
			pf_state    <= PF_IDLE;
			tile_col_pf <= 5'd0;
			rom_req     <= 1'b0;
			vram_addr   <= 11'd0;
			active_buf  <= 1'b0;
			decode_step <= 4'd0;
			pf_side     <= 1'b0;
			lb_we       <= 1'b0;
		end else begin
			lb_we <= 1'b0;
			case (pf_state)
				PF_IDLE, PF_DONE: begin
					if (gated_new_line) begin
						active_buf  <= ~active_buf;
						tile_col_pf <= 5'd0;
						pf_side     <= 1'b0;
						pf_state    <= PF_VRAM_R;
					end
				end

				PF_VRAM_R: begin
					vram_addr <= map_h16 ? {2'b00, tile_y_pf[3:0], cur_tile_x}
					                     : {1'b0,  tile_y_pf,      cur_tile_x};
					pf_state  <= PF_VRAM_W;
				end

				PF_VRAM_W: pf_state <= PF_VRAM_W2;

				PF_VRAM_W2: begin
					pf_tile_idx <= vram_data[11:0];
					pf_tile_clr <= vram_data[15:12];
					pf_state    <= PF_ROM_ADDR;
				end

				PF_ROM_ADDR: begin
					eff_tile_idx_r <= effective_tile_idx;
					dst_x_base_r   <= dst_x_signed;
					pf_state       <= PF_ROM_REQ;
				end

				PF_ROM_REQ: begin
					// tile*128 + 64 for the right half + row*4
					rom_addr <= ({4'd0, eff_tile_idx_r, 7'd0})
					          + (pf_side ? 24'd64 : 24'd0)
					          + ({18'd0, row_pf, 2'd0});
					rom_req  <= 1'b1;
					pf_state <= PF_ROM_W;
				end

				PF_ROM_W: begin
					if (rom_valid) begin
						pf_rom_data <= rom_data;
						rom_req     <= 1'b0;
						decode_step <= 4'd0;
						pf_state    <= PF_DECODE;
					end
				end

				PF_DECODE: begin
					lb_we    <= (dec_dx >= 0) && (dec_dx < 11'sd320);
					lb_waddr <= {~active_buf, dec_dx[8:0]};
					lb_wdata <= {pf_tile_clr, dec_transp, 3'd0, dec_pen};
					if (decode_step == 4'd7) pf_state <= PF_NEXT;
					else                     decode_step <= decode_step + 4'd1;
				end

				PF_NEXT: begin
					if (pf_side == 1'b0) begin
						pf_side  <= 1'b1;
						pf_state <= PF_ROM_REQ;
					end else begin
						pf_side <= 1'b0;
						if (tile_col_pf == 5'd20) begin
							pf_state <= PF_DONE;
						end else begin
							tile_col_pf <= tile_col_pf + 5'd1;
							pf_state    <= PF_VRAM_R;
						end
					end
				end

				default: pf_state <= PF_IDLE;
			endcase
		end
	end

	// ─── Read side ──────────────────────────────────────────────────────────────────────────────────
	// lb_q follows {active_buf, hpos} one clock later; hpos is stable between two ce_pix, so at ce_pix
	// lb_q holds the entry of the current hpos, as the registered read it replaces.
	reg [11:0] read_data = 12'd0;
	reg        de_d      = 1'b0;
	reg        valid_d   = 1'b0;
	always @(posedge clk) if (ce_pix) begin
		read_data <= lb_q;
		de_d      <= de;
		valid_d   <= layer_en & (hpos < 10'd320);
	end
	wire [3:0] read_color  = read_data[11:8];
	wire       read_transp = read_data[7];
	wire [3:0] read_pen    = read_data[3:0];

	always @(posedge clk) begin
		if (reset) begin
			opaque    <= 1'b0;
			pen_index <= 11'd0;
		end else if (ce_pix) begin
			if (de_d & valid_d & ~read_transp) begin
				opaque    <= 1'b1;
				pen_index <= color_base + {3'd0, read_color, read_pen};
			end else begin
				opaque    <= 1'b0;
				pen_index <= 11'd0;
			end
		end
	end

endmodule
