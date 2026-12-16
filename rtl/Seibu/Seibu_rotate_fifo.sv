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

/*  Queue between screen_rotate (sys/arcade_video.v) and the DDR3, for the HDMI rotation of the
    vertical games.

    screen_rotate writes one pixel of its rotated frame per pixel of the game, with a strobe of one
    clock and no handshake: it does not look at the busy of the memory. Here its writes wait their
    turn: 1024 entries in M10K, one write to the DDR3 per clock when the memory takes it.

    The DDR3 is shared with the savestate through ss_ddr_gate, whose game side this queue drives.
    While a savestate is in progress (hold) nothing is emitted, so that the gate sees the bus at rest
    and gives it to the savestate, and the pixels that arrive are dropped: the rotated picture
    stands still for those frames, the analog output is not involved. A pixel is dropped also when
    the queue is full. What is already in the queue is written when the savestate ends.

    One entry: {address[28:0], upper half, pixel[31:0]}. screen_rotate writes a 32-bit pixel in
    one half of a 64-bit word: byte enables F0 (upper half) or 0F, the pixel on both halves.
*/
module Seibu_rotate_fifo (
	input  wire        clk,
	input  wire        reset,
	// from screen_rotate
	input  wire [28:0] rot_addr,
	input  wire [63:0] rot_din,
	input  wire  [7:0] rot_be,
	input  wire        rot_we,
	// to the DDR3 (game side of ss_ddr_gate): single-word writes
	output wire [28:0] ddr_addr,
	output wire [63:0] ddr_din,
	output wire  [7:0] ddr_be,
	output wire        ddr_we,
	input  wire        ddr_busy,
	input  wire        hold
);
	(* ramstyle = "M10K,no_rw_check" *) reg [61:0] mem [0:1023];
	reg   [9:0] wp   = 10'd0;      // next entry to write
	reg   [9:0] rp   = 10'd0;      // entry on the output
	reg  [61:0] q    = 62'd0;
	reg         q_ok = 1'b0;       // q holds the entry rp

	wire        full  = (wp + 10'd1 == rp);
	wire        push  = rot_we & ~full & ~hold & ~reset;
	wire        acc   = ddr_we & ~ddr_busy;            // the memory takes the write in this clock
	wire  [9:0] rp_nx = rp + {9'd0, acc};

	// the entry rp_nx is in the memory when it was written at an earlier edge: rp_nx != wp
	always @(posedge clk) begin
		if (push) mem[wp] <= {rot_addr, rot_be[7], rot_din[31:0]};
		q <= mem[rp_nx];
	end
	always @(posedge clk) begin
		if (reset) begin
			wp   <= 10'd0;
			rp   <= 10'd0;
			q_ok <= 1'b0;
		end else begin
			if (push) wp <= wp + 10'd1;
			rp   <= rp_nx;
			q_ok <= (rp_nx != wp);
		end
	end

	assign ddr_we   = q_ok & ~hold;
	assign ddr_addr = q[61:33];
	assign ddr_be   = q[32] ? 8'hF0 : 8'h0F;
	assign ddr_din  = {q[31:0], q[31:0]};
endmodule
