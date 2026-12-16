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

/*  CRT Rotate, cut with the camera: what depends on the program of the game.

    Seibu_rot_cam watches the writes of the 68000 to the work RAM (0x80000-0x8AFFF) and tells the column
    renderer where the player planes are. Addresses from the static analysis of the program of Sky Smasher
    (skysmash, the only vertical game of the core); with the other games the outputs stay at zero.

    PLANES. The player objects are at 0x80478 (player 1) and 0x804F8 (player 2), 0x80 bytes each, in the
    object table that starts at 0x80078 (code at 01402 / 0145C). The movement (01626) keeps the position
    in 8.8 at +0x10 (up increases it, limits 0x0800..0xD7FF) and +0x0C, and writes the integer part to
    +0x3C and +0x3A. The sprite list (1F33C) is built from them: sprite X = (+0x3C) + offset of the
    frame, sprite Y = (+0x3A) + offset; the frames of the plane are four 16x16 pieces with offsets -16,
    -16, so the plane is 32x32 and +0x3A / +0x3C are its centre.
      column of the centre:  word 0x804B4 (player 1), word 0x80534 (player 2), 8..215
      in play:               bit 15 of word 0x804BE (player 1), 0x8053E (player 2); the code skips the
                             player when it is 0 (01408: bpl)
    The words are kept byte by byte, as the CPU writes them. Columns without flip; the renderer uses
    255 - column with the flip.
*/
module Seibu_rot_cam (
	input  wire        clk,
	input  wire        rst,
	input  wire        en,           // Sky Smasher
	// writes of the 68000 to the work RAM: word address from 0x80000, byte enables {high, low}
	input  wire        ram_we,
	input  wire [14:0] ram_addr,
	input  wire  [1:0] ram_be,
	input  wire [15:0] ram_wdata,
	// planes
	output reg  [15:0] cam_x0, cam_x1,   // column of the centre of the planes
	output reg   [1:0] cam_on            // planes in play
);
	localparam [14:0] A_X0 = 15'h025A,   // 0x804B4
	                  A_X1 = 15'h029A,   // 0x80534
	                  A_S0 = 15'h025F,   // 0x804BE
	                  A_S1 = 15'h029F;   // 0x8053E
	reg [15:0] x0w, x1w, s0w, s1w;

	always @(posedge clk) begin
		if (rst) begin
			x0w <= 16'd0;  x1w <= 16'd0;  s0w <= 16'd0;  s1w <= 16'd0;
		end else if (ram_we) begin
			if (ram_addr == A_X0) begin if (ram_be[1]) x0w[15:8] <= ram_wdata[15:8];  if (ram_be[0]) x0w[7:0] <= ram_wdata[7:0]; end
			if (ram_addr == A_X1) begin if (ram_be[1]) x1w[15:8] <= ram_wdata[15:8];  if (ram_be[0]) x1w[7:0] <= ram_wdata[7:0]; end
			if (ram_addr == A_S0) begin if (ram_be[1]) s0w[15:8] <= ram_wdata[15:8];  if (ram_be[0]) s0w[7:0] <= ram_wdata[7:0]; end
			if (ram_addr == A_S1) begin if (ram_be[1]) s1w[15:8] <= ram_wdata[15:8];  if (ram_be[0]) s1w[7:0] <= ram_wdata[7:0]; end
		end
		cam_x0 <= x0w;
		cam_x1 <= x1w;
		cam_on <= en ? {s1w[15], s0w[15]} : 2'b00;
	end
endmodule
