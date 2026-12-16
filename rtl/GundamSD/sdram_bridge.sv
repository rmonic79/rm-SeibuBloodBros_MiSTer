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

// sdram_bridge -- GundamSD clients on the four toggle ports of sdrc_mister.
//   Port 0: ROM download (writes)
//   Port 1: main CPU ROM
//   Port 2: Z80 sound ROM (copy 2)
//   Port 3: OKI ADPCM ROM
// The graphics ROM is read on the graphics ports of sdrc_mister, not here.
//
// Toggle protocol of the controller: a request is pending while req != ack;
// ack follows req when the access is done, with the read word in dout.
// The CPU and OKI sides use a level request and get a one-cycle ready.
//
// Every downloaded word is written in four copies, addr[24:23] = 0..3:
// the graphics read copy 0, the main CPU copy 1, the OKI copy 3.
// Word addresses inside a copy:
//   $000000 main CPU ROM   (512 KB)
//   $040000 text tiles     (128 KB), the two halves side by side (see the download below)
//   $050000 BG tiles       (512 KB)
//   $090000 FG tiles       (512 KB)
//   $0D0000 MG tiles       (1 MB)
//   $150000 sprites        (2 MB)
//   $250000 OKI samples    (256 KB)

module sdram_bridge (
	input         clk,       // system clock (48+ MHz)
	input         reset,
	input         sdram_ready, // high when SDRAM controller init complete

	// ==================== Download from HPS ====================
	input         ioctl_download,
	input         ioctl_wr,
	input  [26:0] ioctl_addr,
	input  [15:0] ioctl_dout,    // 16-bit: WIDE=1
	input  [15:0] ioctl_index,
	output        ioctl_wait,

	// ==================== Main CPU ROM (port 1) ====================
	input  [23:0] main_byte_addr,  // byte address from maincpu_map
	input         main_req,        // level: HIGH while data needed
	output [15:0] main_data,       // 16-bit read data
	output reg    main_ready,      // pulse HIGH for 1 cycle when ready

	// ==================== Z80 sound ROM (port 2) ====================
	// Byte address in the 64 KB of the file, with z80_req while the Z80 has a ROM address on the bus;
	// z80_ok = z80_data is the byte of the current address (combinational on the address).
	input  [15:0] z80_byte_addr,
	input         z80_req,
	output reg [7:0] z80_data,
	output        z80_ok,

	// ==================== OKI ADPCM ROM (port 3) ====================
	// OKI (rmMSM6295) byte-level read polling: oki_byte_addr 18-bit (256KB),
	// oki_data 8-bit, oki_ok=1 when data matches the last addr requested.
	input  [17:0] oki_byte_addr,
	output reg [7:0] oki_data,
	output reg    oki_ok,

	// ==================== Genesis SDRAM controller ports ====================
	// Port 0 (download)
	output     [24:1] sdram_addr0,
	output     [15:0] sdram_din0,
	output            sdram_wrl0,
	output            sdram_wrh0,
	output            sdram_req0,
	input             sdram_ack0,

	// Port 1 (main CPU)
	output reg [24:1] sdram_addr1,
	output     [15:0] sdram_din1,
	output             sdram_wrl1,
	output             sdram_wrh1,
	output reg        sdram_req1,
	input             sdram_ack1,
	input      [15:0] sdram_dout1,

	// Port 2: Z80 sound ROM
	output reg [24:1] sdram_addr2,
	output     [15:0] sdram_din2,
	output             sdram_wrl2,
	output             sdram_wrh2,
	output reg        sdram_req2,
	input             sdram_ack2,
	input      [15:0] sdram_dout2,

	// Port 3: OKI ADPCM ROM (rmMSM6295)
	output reg  [24:1] sdram_addr3,
	output wire [15:0] sdram_din3,
	output wire        sdram_wrl3,
	output wire        sdram_wrh3,
	output reg         sdram_req3,
	input              sdram_ack3,
	input       [15:0] sdram_dout3
);

// CPU/Audio ROM ports are read-only
assign sdram_din1 = 16'd0;
assign sdram_wrl1 = 1'b0;
assign sdram_wrh1 = 1'b0;
assign sdram_din2 = 16'd0;
assign sdram_wrl2 = 1'b0;
assign sdram_wrh2 = 1'b0;
assign sdram_din3 = 16'd0;
assign sdram_wrl3 = 1'b0;
assign sdram_wrh3 = 1'b0;

// SDRAM base offset of the main CPU ROM (word address)
localparam [23:0] MAIN_BASE   = 24'h000000;

// ================================================================
// PORT 0: Download writes
// ================================================================

// --- Download byte-pair assembler ---
// MRA sends word-pair interleaved: HI byte (even addr), LO byte (odd addr)
// We assemble into 16-bit words and write to SDRAM
reg  [7:0] dl_hi_byte;    // registered first byte
reg  [7:0] dl_lo_byte;    // registered second byte
reg [26:0] dl_addr_save;  // address of first byte (word addr = [26:1])
reg        dl_toggle;      // toggle for SDRAM request
reg        dl_wait_r;      // waiting for SDRAM to complete write
reg  [1:0] dl_bank_idx;   // current bank being written (0, 1, 2, 3) — quadruplication

wire dl_idle = (sdram_ack0 == dl_toggle);  // no pending request

always @(posedge clk) begin
	if (reset) begin
		dl_toggle     <= 0;
		dl_wait_r     <= 0;
		dl_bank_idx   <= 2'd0;
	end else begin
		if (~ioctl_download) dl_wait_r <= 0;

		// WIDE=1: Genesis-style — latch word, then write to banks 0, 1, 2
		if (ioctl_download && ioctl_wr && ioctl_index == 16'd0) begin
			dl_hi_byte   <= ioctl_dout[15:8];
			dl_lo_byte   <= ioctl_dout[7:0];
			dl_addr_save <= ioctl_addr;
			dl_wait_r    <= 1;
			dl_bank_idx  <= 2'd0;   // start with bank 0
			dl_toggle    <= ~dl_toggle;
		end
		else if (dl_wait_r && dl_idle) begin
			if (dl_bank_idx < 2'd3) begin
				// Write same word to next bank
				dl_bank_idx <= dl_bank_idx + 2'd1;
				dl_toggle   <= ~dl_toggle;
			end else begin
				// All 4 banks written — done
				dl_wait_r <= 0;
			end
		end
	end
end

assign ioctl_wait = dl_wait_r | (ioctl_download & ~sdram_ready);

// Port 0 carries only the download writes: copy number in [24:23].
// Text ROM ($080000-$09FFFF of the download, words $040000-$04FFFF): the two 64 KB halves go side
// by side, word w of half h (h = 0 for the first 64 KB) to $040000 + 2*w + h, so that the text layer
// reads a whole row of a character with one 32-bit read. The file is not changed: only where its
// words are written.
wire [21:0] dl_word = dl_addr_save[22:1];
wire        dl_txt  = (dl_word[21:16] == 6'h04);
wire [21:0] dl_dst  = dl_txt ? {dl_word[21:16], dl_word[14:0], dl_word[15]} : dl_word;
assign sdram_addr0 = {dl_bank_idx, dl_dst};
assign sdram_din0  = {dl_hi_byte, dl_lo_byte};
assign sdram_wrl0  = 1'b1;
assign sdram_wrh0  = 1'b1;
assign sdram_req0  = dl_toggle;

// ================================================================
// PORT 1: Main CPU ROM — level req → toggle bridge
// ================================================================
// Edge-detect on main_req rising, send one toggle, wait for ack,
// then pulse main_ready for 1 cycle. Hold DTACK by not pulsing
// ready until SDRAM responds.

reg        main_req_prev;
reg        main_pending;
reg [15:0] main_data_reg;

always @(posedge clk) begin
	if (reset) begin
		sdram_req1    <= 0;
		main_pending  <= 0;
		main_ready    <= 0;
		main_req_prev <= 0;
		main_data_reg <= 16'd0;
	end else begin
		main_ready    <= 0;
		main_req_prev <= main_req;

		// Rising edge of main_req AND not already pending → new request
		if (main_req && !main_req_prev && !main_pending) begin
			sdram_req1   <= ~sdram_req1;
			main_pending <= 1;
		end

		// SDRAM responded → latch data + pulse ready
		if (main_pending && (sdram_ack1 == sdram_req1)) begin
			main_data_reg <= sdram_dout1;
			main_ready    <= 1;
			main_pending  <= 0;
		end
	end
end

assign main_data = main_data_reg;

// Word address = byte_addr >> 1, plus MAIN_BASE offset, forced to bank 1
always @(*) begin
	reg [23:0] main_word;
	main_word = {1'b0, main_byte_addr[23:1]} + MAIN_BASE;
	sdram_addr1 = {2'b01, main_word[21:0]};  // force bank 1
end

// ================================================================
// PORT 2: Z80 sound ROM (64 KB), copy 2
// ================================================================
// SDRAM base = byte 0x4E0000 / 2 = word 0x270000. Two words are kept: the one the Z80 asks for and
// the next one, fetched ahead (one toggle read at a time). Sequential code finds its bytes there;
// a jump asks for its word at once. z80_req is up from the moment the address is on the bus (the
// audio module raises it with the address, not with RD), so a word missing at a jump has the rest
// of T1 and T2 to arrive before the Z80 samples WAIT. z80_ok: the byte of the current address is
// held (combinational on the address).
localparam [23:0] Z80_BASE = 24'h270000;

reg  [14:0] z80_tag [0:1];     // word address in the file of each slot
reg  [15:0] z80_wd  [0:1];
reg   [1:0] z80_v = 2'b00;
reg  [14:0] z80_cur = 15'd0;   // last word asked for (the prefetch works ahead of it)
reg         z80_pending = 1'b0;
reg  [14:0] z80_ftag = 15'd0;  // word being fetched

wire [14:0] z80_wa   = z80_byte_addr[15:1];
wire        z80_hit0 = z80_v[0] && (z80_tag[0] == z80_wa);
wire        z80_hit1 = z80_v[1] && (z80_tag[1] == z80_wa);
assign      z80_ok   = z80_req && (z80_hit0 || z80_hit1);
always @(*) begin
	reg [15:0] w;
	w = z80_hit1 ? z80_wd[1] : z80_wd[0];
	z80_data = z80_byte_addr[0] ? w[15:8] : w[7:0];
end

// what to fetch next: the word asked for if missing, else the one after the last word asked for
wire [14:0] z80_base_w = z80_req ? z80_wa : z80_cur;
wire [14:0] z80_next_w = z80_base_w + 15'd1;
wire        z80_has_b  = (z80_v[0] && z80_tag[0] == z80_base_w) || (z80_v[1] && z80_tag[1] == z80_base_w);
wire        z80_has_n  = (z80_v[0] && z80_tag[0] == z80_next_w) || (z80_v[1] && z80_tag[1] == z80_next_w);
wire        z80_need_b = z80_req && !z80_has_b;
wire        z80_need_n = !z80_has_n;
// the slot a new word goes to: the one not holding the word asked for
wire        z80_keep1  = z80_v[1] && (z80_tag[1] == z80_base_w);

always @(posedge clk) begin
	if (reset) begin
		sdram_req2  <= 1'b0;
		sdram_addr2 <= 24'd0;
		z80_v       <= 2'b00;
		z80_pending <= 1'b0;
		z80_cur     <= 15'd0;
	end else begin
		if (z80_req) z80_cur <= z80_wa;
		if (!z80_pending && !ioctl_download && (z80_need_b || z80_need_n)) begin
			begin : z80_rd
				reg [14:0] wsel;
				reg [23:0] w;
				wsel = z80_need_b ? z80_base_w : z80_next_w;
				w = Z80_BASE + {9'd0, wsel};
				sdram_addr2 <= {2'b10, w[21:0]};
				z80_ftag    <= wsel;
			end
			sdram_req2  <= ~sdram_req2;
			z80_pending <= 1'b1;
		end
		if (z80_pending && (sdram_ack2 == sdram_req2)) begin
			if (z80_keep1) begin z80_tag[0] <= z80_ftag; z80_wd[0] <= sdram_dout2; z80_v[0] <= 1'b1; end
			else           begin z80_tag[1] <= z80_ftag; z80_wd[1] <= sdram_dout2; z80_v[1] <= 1'b1; end
			z80_pending <= 1'b0;
		end
		// A download rewrites the SDRAM: the words held are no longer the ROM. This bridge is reset only
		// with the PLL, and on the MiSTer the game runs (on an empty SDRAM) before the ROMs arrive, so the
		// words are dropped at every download (written last: it wins over a read that ends meanwhile).
		if (ioctl_download) z80_v <= 2'b00;
	end
end

// ================================================================
// PORT 3: OKI ADPCM ROM (256KB byte-stream)
// ================================================================
// MRA: <interleave output=16><part map="21"/></interleave> puts every byte
// of the file in 1 SDRAM byte (NO duplication). 2 consecutive file bytes
// form 1 SDRAM word (low=even_byte, high=odd_byte? — I check it
// by looking at the tile pattern that works).
//
// The tile arbiter uses word_addr = byte_addr >> 1 without caring about the byte
// LSB because it reads whole words (32-bit assembly). The OKI needs the exact
// byte: word_offset = byte_addr[17:1], byte_lsb = byte_addr[0]
// selects the LO or HI byte of the SDRAM word.
//
// SDRAM base = byte 0x4A0000 / 2 = word 0x250000.
localparam [23:0] OKI_BASE = 24'h250000;

reg [17:0] oki_addr_prev;
reg        oki_pending;
reg        oki_byte_lsb_d;   // bit0 of the current addr (latched at the request)

wire oki_addr_changed = (oki_byte_addr != oki_addr_prev);

always @(posedge clk) begin
	if (reset) begin
		sdram_req3     <= 1'b0;
		oki_addr_prev  <= 18'h3FFFF;
		oki_pending    <= 1'b0;
		oki_byte_lsb_d <= 1'b0;
		oki_data       <= 8'd0;
		oki_ok         <= 1'b0;
	end else begin
		if (oki_addr_changed && !oki_pending && !ioctl_download) begin
			sdram_req3     <= ~sdram_req3;
			oki_addr_prev  <= oki_byte_addr;
			oki_byte_lsb_d <= oki_byte_addr[0];
			oki_pending    <= 1'b1;
			oki_ok         <= 1'b0;
		end
		if (oki_pending && (sdram_ack3 == sdram_req3)) begin
			oki_data       <= oki_byte_lsb_d ? sdram_dout3[15:8] : sdram_dout3[7:0];
			oki_ok         <= 1'b1;
			oki_pending    <= 1'b0;
		end
		// as port 2: the byte held is dropped at every download, and asked again after it
		if (ioctl_download) begin
			oki_ok        <= 1'b0;
			oki_addr_prev <= 18'h3FFFF;
		end
	end
end

// Word offset = byte_addr[17:1] + OKI_BASE
always @(*) begin
	reg [23:0] oki_word;
	oki_word = OKI_BASE + {7'd0, oki_byte_addr[17:1]};
	sdram_addr3 = {2'b11, oki_word[21:0]};
end

endmodule
