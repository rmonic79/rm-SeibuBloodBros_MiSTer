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
    Version: 1.0
    Date: 2026

*/

// rmSeibuBloodBros - MiSTer core for the Seibu hardware of Blood Bros (MAME bloodbro.cpp, dcon.cpp):
// SD Gundam Psycho Salamander no Kyoui, Blood Bros, Sky Smasher, D-Con
// Porting base: Darius MiSTer core. MiSTer Template by Sorgelig.

module emu
(
	input         CLK_50M,
	input         RESET,
	inout  [45:0] HPS_BUS,
	output        CLK_VIDEO,
	output        CE_PIXEL,
	output [12:0] VIDEO_ARX,
	output [12:0] VIDEO_ARY,
	output  [7:0] VGA_R,
	output  [7:0] VGA_G,
	output  [7:0] VGA_B,
	output        VGA_HS,
	output        VGA_VS,
	output        VGA_DE,
	output        VGA_F1,
	output [1:0]  VGA_SL,
	output        VGA_SCALER,
	output        VGA_DISABLE,
	input  [11:0] HDMI_WIDTH,
	input  [11:0] HDMI_HEIGHT,
	output        HDMI_FREEZE,
	output        HDMI_BLACKOUT,
	output        HDMI_BOB_DEINT,

`ifdef MISTER_FB
	output        FB_EN,
	output  [4:0] FB_FORMAT,
	output [11:0] FB_WIDTH,
	output [11:0] FB_HEIGHT,
	output [31:0] FB_BASE,
	output [13:0] FB_STRIDE,
	input         FB_VBL,
	input         FB_LL,
	output        FB_FORCE_BLANK,
`ifdef MISTER_FB_PALETTE
	output        FB_PAL_CLK,
	output  [7:0] FB_PAL_ADDR,
	output [23:0] FB_PAL_DOUT,
	input  [23:0] FB_PAL_DIN,
	output        FB_PAL_WR,
`endif
`endif

	output        LED_USER,
	output  [1:0] LED_POWER,
	output  [1:0] LED_DISK,
	output  [1:0] BUTTONS,

	input         CLK_AUDIO,
	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R,
	output        AUDIO_S,
	output  [1:0] AUDIO_MIX,

	inout   [3:0] ADC_BUS,

	output        SD_SCK,
	output        SD_MOSI,
	input         SD_MISO,
	output        SD_CS,
	input         SD_CD,

	output        DDRAM_CLK,
	input         DDRAM_BUSY,
	output  [7:0] DDRAM_BURSTCNT,
	output [28:0] DDRAM_ADDR,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output        DDRAM_RD,
	output [63:0] DDRAM_DIN,
	output  [7:0] DDRAM_BE,
	output        DDRAM_WE,

	output        SDRAM_CLK,
	output        SDRAM_CKE,
	output [12:0] SDRAM_A,
	output  [1:0] SDRAM_BA,
	inout  [15:0] SDRAM_DQ,
	output        SDRAM_DQML,
	output        SDRAM_DQMH,
	output        SDRAM_nCS,
	output        SDRAM_nCAS,
	output        SDRAM_nRAS,
	output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
	input         SDRAM2_EN,
	output        SDRAM2_CLK,
	output [12:0] SDRAM2_A,
	output  [1:0] SDRAM2_BA,
	inout  [15:0] SDRAM2_DQ,
	output        SDRAM2_nCS,
	output        SDRAM2_nCAS,
	output        SDRAM2_nRAS,
	output        SDRAM2_nWE,
`endif

	input         UART_CTS,
	output        UART_RTS,
	input         UART_RXD,
	output        UART_TXD,
	output        UART_DTR,
	input         UART_DSR,

	input   [6:0] USER_IN,
	output  [6:0] USER_OUT,

	input         OSD_STATUS,

	// CRT Adjust sys-side: values from the OSD of the core + TRUE native VBlank
	output              CRT_ON,
	output signed [4:0] CRT_HSIZE,
	output signed [8:0] CRT_HPOS,
	output signed [5:0] CRT_VSHIFT,
	output signed [5:0] CRT_VSIZE,
	output              CRT_VSMODE,
	output              CRT_VBL,
	output        [8:0] CRT_RD_BASE   // base of the read CE in eighths of a clock: 64 = pixel of 8 clocks, 48 with the CRT Rotate
);

///////// Unused ports /////////
assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign DDRAM_CLK = clk_sys;   // DDR3: savestate slots and the frame of the HDMI rotation (driven by the game top)
`ifdef MISTER_FB
assign FB_FORCE_BLANK = 0;    // the other FB outputs are driven by screen_rotate, at the end of the file
`endif

assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
// Pause: toggle on rising edge of joy[12] (standard MiSTer pause bit)
reg pause_toggle;
reg joy_pause_prev;
always @(posedge clk_sys) begin
	if (reset) begin
		pause_toggle <= 1'b0;
		joy_pause_prev <= 1'b0;
	end else begin
		joy_pause_prev <= joy0[12] | joy1[12];
		if ((joy0[12] | joy1[12]) && !joy_pause_prev)
			pause_toggle <= ~pause_toggle;
	end
end
wire pause = pause_toggle;
assign HDMI_FREEZE = 1'b0;  // pause overlay rendered in real time, no scaler freeze
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S = 1;  // signed audio
wire signed [15:0] game_audio_l, game_audio_r;
assign AUDIO_L = game_audio_l;
assign AUDIO_R = game_audio_r;
assign AUDIO_MIX = 0;

assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;

//////////////////////////////////////////////////////////////////

wire [1:0] ar = status[122:121];

// OSD audio volumes (Q4.4: 16 = 100%, 32 = 200%, 0 = mute)
wire [2:0] osd_fm_vol  = status[88:86];
wire [2:0] osd_oki_vol = status[91:89];
reg [5:0] fm_vol_q44, oki_vol_q44;
always @(*) begin
	case (osd_fm_vol)
		3'd0: fm_vol_q44 = 6'd16;   // 100%
		3'd1: fm_vol_q44 = 6'd2;    // 12%
		3'd2: fm_vol_q44 = 6'd4;    // 25%
		3'd3: fm_vol_q44 = 6'd8;    // 50%
		3'd4: fm_vol_q44 = 6'd12;   // 75%
		3'd5: fm_vol_q44 = 6'd24;   // 150%
		3'd6: fm_vol_q44 = 6'd32;   // 200%
		3'd7: fm_vol_q44 = 6'd0;    // mute
	endcase
	case (osd_oki_vol)
		3'd0: oki_vol_q44 = 6'd16;
		3'd1: oki_vol_q44 = 6'd2;
		3'd2: oki_vol_q44 = 6'd4;
		3'd3: oki_vol_q44 = 6'd8;
		3'd4: oki_vol_q44 = 6'd12;
		3'd5: oki_vol_q44 = 6'd24;
		3'd6: oki_vol_q44 = 6'd32;
		3'd7: oki_vol_q44 = 6'd0;
	endcase
end

`include "build_id.v"
localparam CONF_STR = {
	"rmSeibuBloodBros;SS3E000000:200000;",
	"-;",
	"O[48:44],Savestate Slot,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32;",
	"R[127],Save state (Alt-F1);",
	"R[120],Restore state (F1);",
	"-;",
	"P1,Video;",
	"P1O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"H2P1O[2:1],Rotate,Off,CCW,CW;",
	"H2P1O[3],Flip 180,Off,On;",
	"P1O[7:5],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer,HV-Integer;",
	"P1O[19],Refresh Rate,Original 59.4Hz,60Hz;",
	"P1O[18],Clean Pause,Off,On;",
	"P1O[101],CRT Adjust,Off,On;",
	"H1P1O[100:96],CRT H-Size,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[85:79],CRT H-Position,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,+32,+33,+34,+35,+36,+37,+38,+39,+40,+41,+42,+43,+44,+45,+46,+47,+48,-48,-47,-46,-45,-44,-43,-42,-41,-40,-39,-38,-37,-36,-35,-34,-33,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[13:8],CRT V-Shift,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[42:38],CRT V-Size,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H1P1O[43],CRT V-Size Mode,PVM,Cabinet;",
	"H1H2P1O[21:20],CRT Rotate,Off,CCW,CW;",
	"H1H2P1O[22],CRT Rotate Fit,Fusion,Cut;",
	"H1H2H3P1O[23],CRT Rotate Camera,Fixed,Follow;",
	"H1H2H3H4P1O[28:24],CRT Rotate Cut Pos,0,+1,+2,+3,+4,+5,+6,+7,+8,-8,-7,-6,-5,-4,-3,-2,-1;",
	"-;",
	"DIP;",
	"-;",
	"P3,Audio;",
	"P3O[88:86],FM volume,100%,12%,25%,50%,75%,150%,200%,Mute;",
	"P3O[91:89],OKI ADPCM volume,100%,12%,25%,50%,75%,150%,200%,Mute;",
	"-;",
	"P4,Debug;",
	"P4O[30],BG Layer,On,Off;",
	"P4O[31],Mid Layer,On,Off;",
	"P4O[32],FG Layer,On,Off;",
	"P4O[29],Text Layer,On,Off;",
	"P4O[33],Sprites,On,Off;",
	"-;",
	"T[0],Reset;",
	"R[0],Reset and close OSD;",
	"-;",
	// J1: bit 4..6 = buttons 1..3, 7 = Service, 10 = Start, 11 = Coin, 12 = Pause, 13 = Start 2P,
	// 14 = Coin 2P. The names per game come from the MRA (<buttons names=...>).
	"J1,Button 1,Button 2,Button 3,Service,-,-,Start,Coin,Pause,Start 2P,Coin 2P;",
	"jn,A,B,X,Y,,,Start,R,L,Select,;",
	"V,v",`BUILD_DATE
};

wire forced_scandoubler;
wire  [1:0] buttons;
wire [127:0] status;
wire [10:0] ps2_key;
wire [15:0] joy0, joy1;
wire  [4:0] ss_slot;                  // savestate slot and commands (savestate_ui, below)
wire        ss_save_t, ss_load_t;
wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire [15:0] ioctl_dout;   // 16-bit: WIDE=1
wire        ioctl_wait;

// Game of the core (the byte is written further down, from the download): declared here because the menu
// mask of hps_io needs the orientation.
reg [7:0] game_id = 8'd0;
wire g_sdg  = (game_id == 8'd0);
wire g_alt  = (game_id == 8'd1) || (game_id == 8'd2);   // SEI0210 alt sprites, 2 layers, 256 wide, xBGR_444
wire g_ss   = (game_id == 8'd2);
wire g_tate = g_ss;                                     // vertical game (MAME ROT270): Sky Smasher
wire g_dcon = (game_id == 8'd3);                        // D-Con: the SD Gundam board with other offsets and sound clocks
// Alignment of the old cores of Blood Bros, Sky Smasher and D-Con: line-buffer entry x at visible pixel x
// (they read two pixels ahead); SD Gundam keeps the one of its core.
wire g_rd2  = g_alt | g_dcon;
// First visible line of the game: 16 (SD Gundam, Blood Bros, Sky Smasher) or 0 (D-Con, MAME visible area 0..223).
wire [15:0] y_org = g_dcon ? 16'd0 : 16'd16;

// HDMI rotation, for the vertical games only (the entries are hidden otherwise, H2): screen_rotate writes
// the rotated frame in the DDR3 and the scaler shows it. The analog output is not touched.
// status[2:1]: 00 = Off, 01 = CCW, 10 = CW. status[3] = Flip 180.
// With the CRT Rotate active (rot_act, from the renderer) the picture comes out already turned towards the HDMI
// too: the rotation of the frame buffer goes off, or it would turn it twice.
wire       rot_act;
wire [1:0] rotate_sel = (g_tate & ~rot_act) ? status[2:1] : 2'd0;
wire       rotate_en  = (rotate_sel != 2'd0);
wire       rotate_ccw = (rotate_sel == 2'd1);
wire       flip_180   = g_tate & ~rot_act & status[3];

// CRT Rotate (Seibu_video_rot): the vertical game comes out already turned for a horizontal 15 kHz CRT, with
// no frame in memory. On with the CRT Adjust, without the scandoubler and only for the vertical games (the
// entries are hidden otherwise, H1 and H2). status[21:20]: 00 Off, 01 CCW, 10 CW. The core changes mode at the
// end of a frame. Fit (status[22]): Fusion = all the columns of the game in the lines of the tube, fused in
// light; Cut = one column per line, with the window that can be moved (status[28:24]: index of the list
// 0, +1..+8, -8..-1, one column per step) or that follows the planes (Camera, status[23]).
wire [1:0] crt_rot_sel = (status[101] & ~forced_scandoubler & g_tate) ? status[21:20] : 2'd0;
wire       crt_rot_cut = status[22];
wire       crt_rot_fol = status[23];
wire [4:0] crt_cut_idx = status[28:24];
wire [4:0] crt_cut_pos = (crt_cut_idx <= 5'd8)  ? crt_cut_idx
                       : (crt_cut_idx <= 5'd16) ? (crt_cut_idx - 5'd17)   // 9..16 -> -8..-1
                       : 5'd0;

hps_io #(.CONF_STR(CONF_STR), .WIDE(1)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),
	.forced_scandoubler(forced_scandoubler),
	.buttons(buttons),
	.status(status),
	.status_menumask({11'd0, crt_rot_fol, ~crt_rot_cut, ~g_tate, ~status[101], 1'b0}),   // H1: CRT Adjust off; H2: horizontal game; H3: Fusion; H4: Follow
	.ps2_key(ps2_key),
	.joystick_0(joy0),
	.joystick_1(joy1),
	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait)
);

// --- Game: the byte of the MRA region index 1 (doc 16: it arrives before the ROMs) ---
// 0 = SD Gundam, 1 = Blood Bros, 2 = Sky Smasher, 3 = D-Con. Written only by the download, never by
// a reset; 0 when the MRA has no such region.
always @(posedge clk_sys) if (ioctl_wr && (ioctl_index == 16'd1)) game_id <= ioctl_dout[7:0];

// --- Joystick to the player inputs ($E0002, active low) ---
// Low byte P1 / high byte P2: bit0=U, bit1=D, bit2=L, bit3=R, bit4..6 = buttons 1..3 (button 3: Blood
// Bros only, MAME bloodbro IN0), bit7 unused.
// MiSTer joy bits: joy[0]=R, joy[1]=L, joy[2]=D, joy[3]=U, joy[4..6]=buttons 1..3, joy[7]=Service.
wire [7:0] p1_input = {1'b1, ~(g_alt & joy0[6]), ~joy0[5], ~joy0[4], ~joy0[0], ~joy0[1], ~joy0[2], ~joy0[3]};
wire [7:0] p2_input = {1'b1, ~(g_alt & joy1[6]), ~joy1[5], ~joy1[4], ~joy1[0], ~joy1[1], ~joy1[2], ~joy1[3]};

// SD Gundam SYSTEM port ($E0004) — verified MAME dcon.cpp:345-356
//   bit0  = START1     (active LOW)
//   bit4  = START2     (active LOW)
//   bit8  = SERVICE    (active LOW)  PORT_SERVICE_NO_TOGGLE
//   others = UNKNOWN/UNUSED → tied 1
// Coin inputs are NOT here: they go via SEIBU_COIN_INPUTS → Z80 → soundlatch sub2main.
// Service exposed as DIP bit 14: dip_sw[14]=0 (id "On") → service active (bit8=0).
// Blood Bros ($E0004, MAME bloodbro IN1): bit0 = START1, bit4 = START2, bit12 = SERVICE1 (the
// Service button of the pad), the rest 1.
wire service_mode = (g_sdg | g_dcon) & ~dip_sw[14];
wire service_btn  = joy0[7] | joy1[7];
wire [15:0] system_input16 = g_alt
	? {3'b111, ~service_btn, 4'hF, 3'b111, ~joy1[10], 3'b111, ~joy0[10]}
	: {7'h7F, ~service_mode, 3'b111, ~joy1[10], 3'b111, ~joy0[10]};

// Seibu coin input (ACTIVE_HIGH per SEIBU_COIN_INPUTS macro): bit0=COIN1, bit1=COIN2.
// Read by the Z80 at 0x4013 → coin_r → soundlatch sub2main → main 68k reads 0xA0004.
wire [7:0] coin_input = {6'd0, joy1[11], joy0[11]};

// DIP switches — loaded from MRA via ioctl (index 254)
// Active-LOW: default "FF,FF" = all OFF = all 1s
reg [15:0] dip_sw = 16'hFFFF;
always @(posedge clk_sys)
	if (ioctl_wr && (ioctl_index == 16'd254) && !ioctl_addr[26:1])
		dip_sw <= ioctl_dout;

///////////////////////   CLOCKS   ///////////////////////////////

wire clk_sys;
wire clk_sdram;   // SDRAM clock: same frequency as clk_sys, phase-shifted, to the SDRAM_CLK pin
wire pll_locked;
pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_sdram),
	.locked(pll_locked)
);

// Game reset: includes download (game held in reset while ROM loads).
// reset_hold 16-bit = ~1.4ms @ 48MHz after ioctl_download drops. The game is
// held in reset during the ROM load and for ~1.4ms more afterwards, to
// let the bridge SDRAM banks settle. NOT 88ms (that broke the HPS sync).
wire reset_cause = RESET | status[0] | buttons[1] | ~pll_locked | ioctl_download;
reg [15:0] reset_hold_cnt = 16'hFFFF;
always @(posedge clk_sys) begin
	if (reset_cause)                  reset_hold_cnt <= 16'hFFFF;
	else if (reset_hold_cnt != 16'd0) reset_hold_cnt <= reset_hold_cnt - 16'd1;
end
wire reset = (reset_hold_cnt != 16'd0);
// Bridge reset: ONLY pll_locked — bridge must run during download, before RESET drops
wire bridge_reset = ~pll_locked;
// Video reset: ONLY pll_locked — CRT needs sync always, even during RESET and download
wire video_reset = ~pll_locked;

///////////////////////   SDRAM   ///////////////////////////////

// SDRAM controller: sdrc_mister (rmSdram).
// Toggle ports, through sdram_bridge:
//   0: ROM download
//   1: main 68000 ROM
//   2: not used (the Z80 ROM is in BRAM in the sound module, as SD Gundam)
//   3: OKI ADPCM ROM
// Graphics ports, one per client, no arbiter in front: 0 BG, 1 MG, 2 FG, 3 sprites, 4 text.
// The download writes every word in four copies (addr[24:23] = 0..3): the graphics
// read copy 0, the main CPU copy 1, the Z80 copy 2, the OKI copy 3.

wire [24:1] sd_addr0, sd_addr1, sd_addr2, sd_addr3;
wire [15:0] sd_din0, sd_din1, sd_din2, sd_din3;
wire        sd_wrl0, sd_wrh0, sd_wrl1, sd_wrh1, sd_wrl2, sd_wrh2, sd_wrl3, sd_wrh3;
wire        sd_req0, sd_req1, sd_req2, sd_req3;
wire        sd_ack0, sd_ack1, sd_ack2, sd_ack3;
wire [15:0] sd_dout1, sd_dout2, sd_dout3;
wire        sdram_ready;
wire   [4:0] gfx_req, gfx_valid;
wire [119:0] gfx_addr;
wire [159:0] gfx_data;


// OKI ADPCM ROM bridge ↔ rmMSM6295 (via main_top)
wire [17:0] oki_rom_addr;
wire  [7:0] oki_rom_data;
wire        oki_rom_ok;

// Timing parameters: the 48 MHz set of Darius, same PLL (clk_sdram half a period, 10417 ps, after clk_sys) and same
// SDRAM pins. TCKO and TSU/TH measured on the pins of the Darius build (quartus_sta, report_datasheet). CMD_STAGE 0:
// at 48 MHz the logic in front of the pins fits in one cycle. AGE_MAX 32 = 0.67 us. One chip, 9 column bits: runs on
// every board (32, 64, 128 MB); tRRD, tWR, tMRD of two clocks and eight AUTO REFRESH at power-up also cover the
// W9825G6KH of the 32 MB boards.
// Word-address base of each graphics region in copy 0: text $040000, sprites $150000, FG $090000,
// MG $0D0000, BG $050000. The same in every game (the MRA pads the regions a game does not fill);
// Blood Bros has BG and FG in one 1 MB ROM over the BG and FG regions: its FG tile n is the tile
// $1000 + n of that ROM (MAME), i.e. tile n from the FG base.
sdrc_mister #(
	.CLK_KHZ     (48000),
	.TCKO_SLOW_PS(13864),
	.TCKO_FAST_PS(6809),
	.TSU_SLOW_PS (-5743),
	.TH_SLOW_PS  (8036),
	.TSU_FAST_PS (-2384),
	.TH_FAST_PS  (3934),
	.CMD_STAGE   (0),
	.AGE_MAX     (32),
	.N_CHIPS     (1),
	.COL_BITS    (9),
	.T_RRD_PS    (41666),
	.T_WR_PS     (41666),
	.T_MRD_PS    (41666),
	.INIT_REFS   (8),
	.NG       (5),
	.GFX_BASE ({24'h040000, 24'h150000, 24'h090000, 24'h0D0000, 24'h050000}),
	.GFX_ABITS(22)
) sdram_ctrl (
	.clk_ram(clk_sdram),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_A(SDRAM_A),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nWE(SDRAM_nWE),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),

	.init(~pll_locked),
	.clk(clk_sys),
	.prio_mode(2'd0),
	.ready(sdram_ready),

	.addr0(sd_addr0), .wrl0(sd_wrl0), .wrh0(sd_wrh0),
	.din0(sd_din0), .dout0(), .req0(sd_req0), .ack0(sd_ack0),

	.addr1(sd_addr1), .wrl1(sd_wrl1), .wrh1(sd_wrh1),
	.din1(sd_din1), .dout1(sd_dout1), .req1(sd_req1), .ack1(sd_ack1),

	.addr2(sd_addr2), .wrl2(sd_wrl2), .wrh2(sd_wrh2),
	.din2(sd_din2), .dout2(sd_dout2), .req2(sd_req2), .ack2(sd_ack2),

	.addr3(sd_addr3), .wrl3(sd_wrl3), .wrh3(sd_wrh3),
	.din3(sd_din3), .dout3(sd_dout3), .req3(sd_req3), .ack3(sd_ack3),

	.gfx_req(gfx_req), .gfx_addr(gfx_addr), .gfx_data(gfx_data), .gfx_valid(gfx_valid)
);

///////////////////////   BRIDGE   ///////////////////////////////

// Bridge between game logic (level protocol) and the toggle ports of the controller
wire [23:0] game_main_addr;
wire        game_main_req;
wire [15:0] game_main_data;
// Audio Z80 ROM removed from SDRAM — will use BRAM when audio implemented
wire        game_main_ready;

// ROM instruction cache — between game and SDRAM bridge
wire [23:0] bridge_main_addr;
wire        bridge_main_req;
wire [15:0] bridge_main_data;
wire        bridge_main_ready;

rom_cache #(.CACHE_BITS(9)) u_main_cache (
	.clk(clk_sys), .reset(reset),
	.cpu_addr(game_main_addr), .cpu_req(game_main_req),
	.cpu_data(game_main_data), .cpu_ready(game_main_ready),
	.sdram_addr(bridge_main_addr), .sdram_req(bridge_main_req),
	.sdram_data(bridge_main_data), .sdram_ready(bridge_main_ready)
);

sdram_bridge bridge
(
	.clk(clk_sys),
	.reset(bridge_reset),
	.sdram_ready(sdram_ready),

	// HPS download
	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_index(ioctl_index),
	.ioctl_wait(ioctl_wait),

	// Game: Main CPU ROM (16-bit)
	.main_byte_addr(bridge_main_addr),
	.main_req(bridge_main_req),
	.main_data(bridge_main_data),
	.main_ready(bridge_main_ready),

	// Z80 sound ROM (port 2): not used, the Z80 ROM is in BRAM in the sound module (as SD Gundam)
	.z80_byte_addr(16'd0),
	.z80_req(1'b0),
	.z80_data(),
	.z80_ok(),

	// OKI ADPCM ROM (port 3)
	.oki_byte_addr(oki_rom_addr),
	.oki_data(oki_rom_data),
	.oki_ok(oki_rom_ok),

	// SDRAM ports
	.sdram_addr0(sd_addr0), .sdram_din0(sd_din0),
	.sdram_wrl0(sd_wrl0), .sdram_wrh0(sd_wrh0),
	.sdram_req0(sd_req0), .sdram_ack0(sd_ack0),

	.sdram_addr1(sd_addr1), .sdram_din1(sd_din1),
	.sdram_wrl1(sd_wrl1), .sdram_wrh1(sd_wrh1),
	.sdram_req1(sd_req1), .sdram_ack1(sd_ack1), .sdram_dout1(sd_dout1),

	.sdram_addr2(sd_addr2), .sdram_din2(sd_din2),
	.sdram_wrl2(sd_wrl2), .sdram_wrh2(sd_wrh2),
	.sdram_req2(sd_req2), .sdram_ack2(sd_ack2), .sdram_dout2(sd_dout2),

	.sdram_addr3(sd_addr3), .sdram_din3(sd_din3),
	.sdram_wrl3(sd_wrl3), .sdram_wrh3(sd_wrh3),
	.sdram_req3(sd_req3), .sdram_ack3(sd_ack3), .sdram_dout3(sd_dout3)
);

///////////////////////   GAME   ///////////////////////////////

wire [9:0]  render_x;
wire [8:0]  render_y;
wire [15:0] map_xscroll_l0, map_xscroll_l1;
wire [15:0] map_ctrl_l0;
wire [15:0] map_yscroll_l0, map_yscroll_l1;
wire [15:0] map_xscroll_mg, map_yscroll_mg;

GundamSD_main_top game
(
	.clk(clk_sys),
	.reset(reset),
	.pause(pause),
	.g_alt(g_alt),
	.g_sdg(g_sdg),
	.g_ss(g_ss),
	.g_dcon(g_dcon),
	.p1_input(p1_input),
	.p2_input(p2_input),
	.system_input(system_input16),
	.dsw_input(dip_sw),

	// SDRAM ROM (via bridge)
	.main_rom_rdata(game_main_data),
	.main_rom_ready(game_main_ready),

	.main_rom_addr(game_main_addr),
	.main_rom_req(game_main_req),

	// Audio ROM download (ioctl → BRAM)
	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),

	// Video
	.vblank_in(n_vblank),   // the game stays on its own vertical blank
	// Scrolls exposed by the Seibu CRTC
	.xscroll_l0(map_xscroll_l0),
	.xscroll_l1(map_xscroll_l1),
	.yscroll_l0(map_yscroll_l0),
	.yscroll_l1(map_yscroll_l1),
	.xscroll_mg(map_xscroll_mg),
	.yscroll_mg(map_yscroll_mg),
	.ctrl_l0(map_ctrl_l0),
	// Palette read port (for the video pipeline)
	.pal_b_addr(pal_b_addr),
	.pal_b_r(pal_b_r),
	.pal_b_g(pal_b_g),
	.pal_b_b(pal_b_b),
	// Text VRAM read (the text renderer reads the tile word)
	.text_vram_addr(text_vram_addr),
	.text_vram_data(text_vram_data),
	// BG VRAM read (the BG renderer reads the tile word)
	.bg_vram_addr(bg_vram_addr),
	.bg_vram_data(bg_vram_data),
	// MG VRAM read
	.mg_vram_addr(mg_vram_addr),
	.mg_vram_data(mg_vram_data),
	// FG VRAM read
	.fg_vram_addr(fg_vram_addr),
	.fg_vram_data(fg_vram_data),
	// Sprite VRAM read (for the sprite scanner)
	.spr_vram_addr(spr_vram_addr),
	.spr_vram_data(spr_vram_data),
	// gfx_bank (for the MG)
	.gfx_bank(gfx_bank),
	// Coin input (HW button → Z80 → soundlatch → main 0xA0004)
	.coin_input(coin_input),
	// OKI ADPCM ROM bridge (port 3)
	.oki_rom_addr(oki_rom_addr),
	.oki_rom_data(oki_rom_data),
	.oki_rom_ok(oki_rom_ok),
	// OSD volumes
	.fm_vol_q44(fm_vol_q44),
	.oki_vol_q44(oki_vol_q44),
	// Audio
	.audio_l(game_audio_l),
	.audio_r(game_audio_r),
	// Savestate
	.ss_save(ss_save_t), .ss_load(ss_load_t), .ss_slot(ss_slot),
	.rot_ddr_addr(rot_ddr_addr), .rot_ddr_din(rot_ddr_din), .rot_ddr_be(rot_ddr_be), .rot_ddr_we(rot_ddr_we),
	.rot_ddr_busy(rot_ddr_busy), .rot_ddr_hold(rot_ddr_hold),
	.cam_ram_we(cam_ram_we), .cam_ram_addr(cam_ram_addr), .cam_ram_be(cam_ram_be), .cam_ram_wdata(cam_ram_wdata),
	.DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT),
	.DDRAM_ADDR(DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(DDRAM_RD),
	.DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE)
);

// === Savestate UI (32 slots; OSD and keyboard F1 / Alt-F1) ===
// Status bits: slot [48:44], save R[127], restore R[120]. No savestate
// button on the pad (in this core joystick bit 13 is Start 2P).
savestate_ui #(.INFO_TIMEOUT_BITS(25)) u_ss_ui (
	.clk         (clk_sys),
	.ps2_key     (ps2_key),
	.allow_ss    (1'b1),
	.joySS       (1'b0),
	.joyRight    (1'b0),
	.joyLeft     (1'b0),
	.joyDown     (1'b0),
	.joyUp       (1'b0),
	.joyStart    (1'b0),
	.joyRewind   (1'b0),
	.rewindEnable(1'b0),
	.status_slot (status[48:44]),
	.autoincslot (1'b0),
	.OSD_saveload({status[120], status[127]}),   // {restore, save}
	.ss_save     (ss_save_t),
	.ss_load     (ss_load_t),
	.ss_info_req (),
	.ss_info     (),
	.statusUpdate(),
	.selected_slot(ss_slot)
);

// Palette read-side: address chosen by the pixel pipeline (priority among the layers)
wire [10:0] pal_b_addr;
wire [7:0]  pal_b_r, pal_b_g, pal_b_b;

// Text VRAM read wires
wire [10:0] text_vram_addr, n_text_vram_addr;
wire [15:0] text_vram_data;

///////////////////////   VIDEO   ///////////////////////////////

// Raster of every game: pixel clock 6 MHz = clk_sys/8, HTotal 384, VTotal 263 (59.4 Hz) or 260
// (60 Hz), 224 visible lines; 320 visible pixels (SD Gundam, D-Con) or 256 (Blood Bros, Sky Smasher).
wire ce_pix;
wire n_hblank, n_vblank, HSync, VSync, video_de;
// With the CRT Rotate the turned raster of the renderer goes out: pixel of 6 clocks, the same syncs, the same
// line and the same lines per frame as the game. The game stays on its own vertical blank: only the video is switched.
wire [7:0] rot_r, rot_g, rot_b;
wire       rot_ce, rot_hb, rot_vb;
wire [9:0] rot_x;
wire [8:0] rot_y;
wire HBlank = rot_act ? rot_hb : n_hblank;
wire VBlank = rot_act ? rot_vb : n_vblank;
wire ce_out = rot_act ? rot_ce : ce_pix;
wire [9:0] timing_hpos;
wire [9:0] timing_vpos;

GundamSD_video_timing u_video_timing (
	.clk        (clk_sys),
	.reset      (video_reset),
	.mode_60hz  (status[19]),
	.narrow     (g_alt),
	.ce_pix     (ce_pix),
	.hpos       (timing_hpos),
	.vpos       (timing_vpos),
	.active_x   (render_x),
	.active_y   (render_y),
	.hblank     (n_hblank),
	.vblank     (n_vblank),
	.hsync      (HSync),
	.vsync      (VSync),
	.de         (video_de)
);

// ── Flip screen (CRTC reg 0x1A bit 0) ───────────────────────────────────────
// X: the read side of the line buffers reads from the other end of the line.
// Y: the prefetch during line N fills the buffer shown at line N+1; with flip it must fetch line
// V_VISIBLE-1-(N+1) = 222-N, so the prefetch gets 222-vpos as its vpos.
wire        flip_screen = map_ctrl_l0[5];
// Logical coordinates (pixels of the game): the visible part starts at hpos 48 (320 wide) or 96
// (256 wide) of the timing, and at vpos 30.
wire  [9:0] h_vis_start = g_alt ? 10'd96  : 10'd48;
wire  [9:0] h_last      = g_alt ? 10'd255 : 10'd319;
localparam [8:0] V_VIS_START_TOP = 9'd30;
wire  [9:0] hpos_logic  = timing_hpos - h_vis_start;
wire  [8:0] vpos_logic  = timing_vpos[8:0] - V_VIS_START_TOP;
wire  [8:0] vpos_for_pf = flip_screen ? (9'd222 - vpos_logic) : vpos_logic;
// Every layer shows a line-buffer entry two pixels after it reads it. SD Gundam keeps the alignment of
// its core (entry x at visible pixel x+2); Blood Bros the one of its core (entry x at visible pixel x),
// so it reads two pixels ahead.
wire  [9:0] hpos_rd       = hpos_logic + (g_rd2 ? 10'd2 : 10'd0);
wire  [9:0] hpos_for_read = flip_screen ? (h_last - hpos_rd) : hpos_rd;
// The layers gate a pixel with the DE of the moment they read it, two pixels before it is shown. SD Gundam
// keeps the DE of its core. Blood Bros and Sky Smasher read two pixels ahead, so they get the DE of the read
// position: with the plain DE the first two visible pixels were the backdrop (pen 0x00F, green in Sky Smasher).
wire        layer_de      = g_rd2 ? (~n_vblank & (hpos_rd <= h_last)) : video_de;

// new_line pulse: hpos goes from H_TOTAL-1 to 0
reg [9:0] hpos_prev;
always @(posedge clk_sys) if (ce_pix) hpos_prev <= timing_hpos;
// (with the CRT Rotate the native renderers get no line: they stay at rest and their ports go to Seibu_video_rot)
wire layer_new_line = ce_pix && (timing_hpos == 10'd0) && (hpos_prev != 10'd0) && ~rot_act;

// ── Layer enables: CRTC reg 0x1C (bit = 1 disables), OSD debug off ──────────
// SD Gundam: bit0 BG, bit1 MG, bit2 FG, bit3 text, bit4 sprites. Blood Bros: bit1 is the FG (MAME
// bloodbro layer_en), no MG.
wire en_bg  = map_ctrl_l0[0] & ~status[30];
wire en_mg  = ~g_alt & map_ctrl_l0[1] & ~status[31];
wire en_fg  = (g_alt ? map_ctrl_l0[1] : map_ctrl_l0[2]) & ~status[32];
wire en_txt = map_ctrl_l0[3] & ~status[29];
wire en_spr = map_ctrl_l0[4] & ~status[33];

// ── Scroll (CRTC registers 0x20..0x2A) ──────────────────────────────────────
// SD Gundam: BG 0x20/0x22, MG 0x24/0x26, FG 0x28/0x2A; X + 128 (MAME sdgndmps), Y + 16.
// Blood Bros: BG 0x20/0x22, FG 0x24/0x26 (MAME scrollram[2..3]); Y + 16 (MAME visarea 16..239).
wire [15:0] scroll_x_add = g_sdg ? 16'd128 : 16'd0;     // + 128 only in SD Gundam (MAME sdgndmps)
wire [15:0] bg_scroll_x = map_xscroll_l0 + scroll_x_add;
wire [15:0] bg_scroll_y = map_yscroll_l0 + y_org;
wire [15:0] mg_scroll_x = map_xscroll_mg + scroll_x_add;
wire [15:0] mg_scroll_y = map_yscroll_mg + y_org;
wire [15:0] fg_scroll_x = (g_alt ? map_xscroll_mg : map_xscroll_l1) + scroll_x_add;
wire [15:0] fg_scroll_y = (g_alt ? map_yscroll_mg : map_yscroll_l1) + y_org;

// ── Text layer (8x8, 4bpp; map 64x32 or 32x32), ROM in the SDRAM ────────────
// X: SD Gundam 127 (its core showed the text one pixel after the tiles with scroll 128), Blood Bros 0.
// Y + 16 as the tile layers. It takes the unflipped line (line 0 is fetched in the last line of the
// blank, vpos_logic = 511) and the flip itself.
wire        text_opaque;
wire [10:0] text_pen;
wire        txt_rom_req;
wire [23:0] txt_rom_addr;
wire [31:0] txt_rom_data;
wire        txt_rom_valid;

Seibu_text_layer u_text (
	.clk(clk_sys), .reset(reset), .ce_pix(ce_pix),
	.hpos(hpos_for_read), .vpos(vpos_logic), .flip(flip_screen),
	.de(layer_de), .layer_en(en_txt), .new_line(layer_new_line),
	.map_w32(g_alt),
	.scroll_x(g_sdg ? 16'd127 : 16'd0), .scroll_y(y_org),
	.vram_addr(n_text_vram_addr), .vram_data(text_vram_data),
	.rom_req(txt_rom_req), .rom_addr(txt_rom_addr),
	.rom_data(txt_rom_data), .rom_valid(txt_rom_valid),
	.opaque(text_opaque), .pen_index(text_pen)
);

// ── BG/MG/FG (16x16, 4bpp) ──────────────────────────────────────────────────
// Palette bases: BG 0x400; MG 0x500; FG 0x600 (SD Gundam) or 0x500 (Blood Bros). BG opaque.
wire        bg_opaque, mg_opaque, fg_opaque;
wire [10:0] bg_pen, mg_pen, fg_pen;
wire [10:0] bg_vram_addr, mg_vram_addr, fg_vram_addr, n_bg_vram_addr, n_fg_vram_addr;
wire [15:0] bg_vram_data, mg_vram_data, fg_vram_data;
wire [15:0] gfx_bank;

wire        bg_rom_req,  mg_rom_req,  fg_rom_req;
wire [23:0] bg_rom_addr, mg_rom_addr, fg_rom_addr;
wire [31:0] bg_rom_data, mg_rom_data, fg_rom_data;
wire        bg_rom_valid, mg_rom_valid, fg_rom_valid;

Seibu_tile_layer u_bg (
	.clk(clk_sys), .reset(reset), .ce_pix(ce_pix),
	.hpos(hpos_for_read), .vpos(vpos_for_pf),
	.de(layer_de), .layer_en(en_bg), .new_line(layer_new_line),
	.fetch_en(1'b1), .color_base(11'h400), .transp(1'b0), .map_h16(g_alt),
	.scroll_x(bg_scroll_x), .scroll_y(bg_scroll_y), .gfx_bank(16'd0),
	.vram_addr(n_bg_vram_addr), .vram_data(bg_vram_data),
	.rom_req(bg_rom_req), .rom_addr(bg_rom_addr),
	.rom_data(bg_rom_data), .rom_valid(bg_rom_valid),
	.opaque(bg_opaque), .pen_index(bg_pen)
);

Seibu_tile_layer u_mg (
	.clk(clk_sys), .reset(reset), .ce_pix(ce_pix),
	.hpos(hpos_for_read), .vpos(vpos_for_pf),
	.de(layer_de), .layer_en(en_mg), .new_line(layer_new_line),
	.fetch_en(~g_alt), .color_base(11'h500), .transp(1'b1), .map_h16(1'b0),
	.scroll_x(mg_scroll_x), .scroll_y(mg_scroll_y), .gfx_bank(gfx_bank),
	.vram_addr(mg_vram_addr), .vram_data(mg_vram_data),
	.rom_req(mg_rom_req), .rom_addr(mg_rom_addr),
	.rom_data(mg_rom_data), .rom_valid(mg_rom_valid),
	.opaque(mg_opaque), .pen_index(mg_pen)
);

Seibu_tile_layer u_fg (
	.clk(clk_sys), .reset(reset), .ce_pix(ce_pix),
	.hpos(hpos_for_read), .vpos(vpos_for_pf),
	.de(layer_de), .layer_en(en_fg), .new_line(layer_new_line),
	.fetch_en(1'b1), .color_base(g_alt ? 11'h500 : 11'h600), .transp(1'b1), .map_h16(g_alt),
	.scroll_x(fg_scroll_x), .scroll_y(fg_scroll_y), .gfx_bank(16'd0),
	.vram_addr(n_fg_vram_addr), .vram_data(fg_vram_data),
	.rom_req(fg_rom_req), .rom_addr(fg_rom_addr),
	.rom_data(fg_rom_data), .rom_valid(fg_rom_valid),
	.opaque(fg_opaque), .pen_index(fg_pen)
);

// ── Sprites: SEI0211 (SD Gundam) or SEI0210 alt (Blood Bros) ────────────────
wire        spr_opaque;
wire [10:0] spr_pen;
wire  [1:0] spr_pri;
wire  [8:0] spr_vram_addr, n_spr_vram_addr;
wire [63:0] spr_vram_data;
wire        spr_rom_req;
wire [23:0] spr_rom_addr;
wire [31:0] spr_rom_data;
wire        spr_rom_valid;

Seibu_sprite_renderer u_spr (
	.clk(clk_sys), .reset(reset), .ce_pix(ce_pix),
	.hpos(hpos_for_read), .vpos(vpos_logic),
	.de(layer_de), .layer_en(en_spr),
	.new_line(layer_new_line), .alt(g_alt), .y16(~g_dcon), .x1(g_dcon),
	.spr_addr(n_spr_vram_addr), .spr_data(spr_vram_data),
	.rom_req(spr_rom_req), .rom_addr(spr_rom_addr),
	.rom_data(spr_rom_data), .rom_valid(spr_rom_valid),
	.opaque(spr_opaque), .pen_index(spr_pen), .pri_code(spr_pri)
);

// ── Graphics ROM: each client on its own graphics port of sdrc_mister ──────
// With the CRT Rotate the ports of the background, of the foreground, of the sprites and of the text, the video
// ports of their RAMs and the palette address pass to the column renderer.
wire        r_bg_req, r_fg_req, r_tx_req, r_sp_req;
wire [23:0] r_bg_addr, r_fg_addr, r_tx_addr, r_sp_addr;
wire [10:0] r_bg_vaddr, r_fg_vaddr, r_tx_vaddr, r_mix_addr;
wire  [8:0] r_spr_addr;
assign gfx_req  = rot_act ? {r_tx_req,  r_sp_req,  r_fg_req,  1'b0,        r_bg_req}
                          : {txt_rom_req,  spr_rom_req,  fg_rom_req,  mg_rom_req,  bg_rom_req};
assign gfx_addr = rot_act ? {r_tx_addr, r_sp_addr, r_fg_addr, mg_rom_addr, r_bg_addr}
                          : {txt_rom_addr, spr_rom_addr, fg_rom_addr, mg_rom_addr, bg_rom_addr};
assign bg_rom_data  = gfx_data[ 31:  0];  assign bg_rom_valid  = gfx_valid[0] & ~rot_act;
assign mg_rom_data  = gfx_data[ 63: 32];  assign mg_rom_valid  = gfx_valid[1] & ~rot_act;
assign fg_rom_data  = gfx_data[ 95: 64];  assign fg_rom_valid  = gfx_valid[2] & ~rot_act;
assign spr_rom_data = gfx_data[127: 96];  assign spr_rom_valid = gfx_valid[3] & ~rot_act;
assign txt_rom_data = gfx_data[159:128];  assign txt_rom_valid = gfx_valid[4] & ~rot_act;
assign text_vram_addr = rot_act ? r_tx_vaddr : n_text_vram_addr;
assign bg_vram_addr   = rot_act ? r_bg_vaddr : n_bg_vram_addr;
assign fg_vram_addr   = rot_act ? r_fg_vaddr : n_fg_vram_addr;
assign spr_vram_addr  = rot_act ? r_spr_addr : n_spr_vram_addr;

// ── Mixer ───────────────────────────────────────────────────────────────────
// SD Gundam (MAME dcon pri_cb): sprite priority 3 above everything, 0 above FG (below text), 1 above
// MG, 2 above BG: sprite(3) > text > sprite(0) > FG > sprite(<=1) > MG > sprite(<=2) > BG.
// Blood Bros (MAME bloodbro): BG, FG, sprites, text on top; a sprite with priority 1 goes behind the FG:
// text > sprite(0) > FG > sprite > BG.
wire [10:0] backdrop_pen = 11'h00F;
wire spr_above_all  = spr_opaque & (spr_pri == 2'd3);
wire spr_above_fg   = spr_opaque & (spr_pri == 2'd0);
wire spr_above_mg   = spr_opaque & (spr_pri <= 2'd1);
wire spr_above_bg   = spr_opaque & (spr_pri <= 2'd2);

wire [10:0] mix_sei0211 = spr_above_all ? spr_pen  :
                          text_opaque   ? text_pen :
                          spr_above_fg  ? spr_pen  :
                          fg_opaque     ? fg_pen   :
                          spr_above_mg  ? spr_pen  :
                          mg_opaque     ? mg_pen   :
                          spr_above_bg  ? spr_pen  :
                          bg_opaque     ? bg_pen   :
                                          backdrop_pen;
wire [10:0] mix_alt     = text_opaque                 ? text_pen :
                          (spr_opaque & ~spr_pri[0])  ? spr_pen  :
                          fg_opaque                   ? fg_pen   :
                          spr_opaque                  ? spr_pen  :
                          bg_opaque                   ? bg_pen   :
                                                        backdrop_pen;
assign pal_b_addr = rot_act ? r_mix_addr : g_alt ? mix_alt : mix_sei0211;

// ── CRT Rotate: the column renderer and what it needs from the program of the game ──────────────
wire        cam_ram_we;
wire [14:0] cam_ram_addr;
wire  [1:0] cam_ram_be;
wire [15:0] cam_ram_wdata;
wire [15:0] cam_x0, cam_x1;
wire  [1:0] cam_on;
Seibu_rot_cam u_rot_cam (
	.clk(clk_sys), .rst(reset), .en(g_ss),
	.ram_we(cam_ram_we), .ram_addr(cam_ram_addr), .ram_be(cam_ram_be), .ram_wdata(cam_ram_wdata),
	.cam_x0(cam_x0), .cam_x1(cam_x1), .cam_on(cam_on)
);

Seibu_video_rot u_rot (
	.rst(reset), .clk(clk_sys), .pxl_cen(ce_pix),
	.rot_req(crt_rot_sel != 2'd0), .rot_ccw_req(crt_rot_sel == 2'd1),
	.rot_cut_req(crt_rot_cut), .rot_pos_req(crt_cut_pos), .rot_follow_req(crt_rot_fol),
	.cam_x0(cam_x0), .cam_x1(cam_x1), .cam_on(cam_on), .rot_act(rot_act),
	.flip(flip_screen),
	.bg_scroll_x(bg_scroll_x[8:0]), .fg_scroll_x(fg_scroll_x[8:0]),
	.bg_scroll_y(bg_scroll_y[7:0]), .fg_scroll_y(fg_scroll_y[7:0]), .tx_scroll_y(8'd16),
	.en_bg(en_bg), .en_fg(en_fg), .en_txt(en_txt), .en_spr(en_spr),
	.H(timing_hpos), .h_last(10'd383), .vdump(timing_vpos[8:0]),
	.bg_vaddr(r_bg_vaddr), .bg_vdata(bg_vram_data),
	.fg_vaddr(r_fg_vaddr), .fg_vdata(fg_vram_data),
	.tx_vaddr(r_tx_vaddr), .tx_vdata(text_vram_data),
	.spr_addr(r_spr_addr), .spr_data(spr_vram_data),
	.mix_addr(r_mix_addr), .pal_r(pal_b_r[7:4]), .pal_g(pal_b_g[7:4]), .pal_b(pal_b_b[7:4]),
	.bg_req(r_bg_req), .bg_addr(r_bg_addr), .bg_data(gfx_data[ 31:  0]), .bg_valid(gfx_valid[0] & rot_act),
	.fg_req(r_fg_req), .fg_addr(r_fg_addr), .fg_data(gfx_data[ 95: 64]), .fg_valid(gfx_valid[2] & rot_act),
	.tx_req(r_tx_req), .tx_addr(r_tx_addr), .tx_data(gfx_data[159:128]), .tx_valid(gfx_valid[4] & rot_act),
	.sp_req(r_sp_req), .sp_addr(r_sp_addr), .sp_data(gfx_data[127: 96]), .sp_valid(gfx_valid[3] & rot_act),
	.rot_r(rot_r), .rot_g(rot_g), .rot_b(rot_b), .rot_ce(rot_ce), .rot_hb(rot_hb), .rot_vb(rot_vb),
	.out_x(rot_x), .out_y(rot_y)
);

wire [7:0] video_r = rot_act ? rot_r : video_de ? pal_b_r : 8'h00;
wire [7:0] video_g = rot_act ? rot_g : video_de ? pal_b_g : 8'h00;
wire [7:0] video_b = rot_act ? rot_b : video_de ? pal_b_b : 8'h00;

assign CLK_VIDEO = clk_sys;
assign CE_PIXEL  = ce_out;

// Pause overlay: dim video + logo + SUPPORTERS + patron scroll.
// Output on the av_r/g/b bus, then straight to the VGA_R/G/B pins.
wire [7:0] av_r, av_g, av_b;
// The layout is 320 x 224. In the 256 window it is centred by reading it 32 pixels in. In a vertical game it
// is turned as the game (top of the game = right side of the raster): its x runs along the lines, its y
// against the pixels, centred in the 224 x 256 of the turned picture. It stays so with and without the
// HDMI rotation, which turns game and overlay together.
// With the CRT Rotate the picture comes out already right side up, 224 x 240: the overlay is drawn straight,
// centred on it; outside the picture a position outside every box.
wire       rot_in  = ~rot_hb & ~rot_vb;
wire [8:0] ovl_x = rot_act ? (rot_in ? (rot_x[8:0] + 9'd48) : 9'd400)
                 : g_tate  ? (render_y + 9'd48) : (render_x[8:0] + (g_alt ? 9'd32 : 9'd0));
wire [8:0] ovl_y = rot_act ? (rot_y - 9'd8)
                 : g_tate  ? (9'd239 - render_x[8:0]) : render_y;
pause_overlay u_pause_ovl (
	.clk       (clk_sys),
	.pause     (pause),
	.clean     (status[18]),
	.vblank    (n_vblank),
	.narrow    (g_tate),     // vertical game: the picture is 224 wide, with and without the rotations
	.render_x  (ovl_x),
	.render_y  (ovl_y),
	.rgb_r_in  (video_r),
	.rgb_g_in  (video_g),
	.rgb_b_in  (video_b),
	.rgb_r_out (av_r),
	.rgb_g_out (av_g),
	.rgb_b_out (av_b)
);

// ── CRT Adjust + V-Size, SYS-SIDE variant (doc 17, as rm-CaptainAmerica) ─────────
// crt_vsize and crt_adjust_sys live in sys/sys_top.v between scanlines and vga_osd: what
// stays here is the decode of the OSD and the true VBlank, exported with the CRT_* ports.
// This way the HDMI stays bit-identical while the CRT is adjusted.

// ON/OFF (status[101]). Rule 6 of doc 17: with the scandoubler the CE doubles and the
// base of the read generator no longer holds. Gundam has no video_mixer: only
// forced_scandoubler counts; Scale (status[7:5]) is the HDMI integer scaling, unrelated.
reg crt_on;
always @(posedge clk_sys) if (ce_pix) crt_on <= status[101] & ~forced_scandoubler;

// Bidirectional H-Size (status[100:96], two's complement -16..+15).
reg signed [4:0] hsize_s;
always @(posedge clk_sys) if (ce_pix) hsize_s <= $signed(status[100:96]);

// H-Position (status[85:79], 7 bits): the menu stores the INDEX in the list of 97 entries
// (0, +1..+48, -48..-1): the wrap must be done on the length of the list (doc 17 section 3;
// with -128 the entry "-1" was worth -32 pixels).
reg [6:0] hpos_d;
always @(posedge clk_sys) if (ce_pix) hpos_d <= status[85:79];
wire signed [8:0] hpos_off = (hpos_d <= 7'd48)
	? $signed({2'b0, hpos_d})
	: $signed({2'b0, hpos_d}) - 9'sd97;

// V-Shift (status[13:8], two's complement -32..+31 lines): the shrink of the V-Size
// pulls the top edge back and the recentring is done by hand (doc 21 section 5).
reg signed [5:0] vshift_off;
always @(posedge clk_sys) if (ce_pix) vshift_off <= $signed(status[13:8]);

// V-Size (status[42:38], two's complement) and mode (status[43]: PVM / Cabinet).
// The module uses +N = SHORTER picture, so it is negated: the "+" of the OSD means
// TALLER, consistent with the H-Size. PVM (retimer): 1 line per step. Cabinet
// (optical): 3 lines per step.
// Range computed on the raster of the core, per mode (doc 17 2bis). Line 384 px x 8 clk =
// 3072 clk, 224 active (vpos 30..253), VSync 3 lines (vpos 0..2), frame 263 lines
// (59.4 Hz) or 260 (60 Hz).
//  PVM: f = 263*3072 = 807,936 clk -> output lines between ceil(f/3175) = 255 and
//    floor(f/2963) = 272; at 60 Hz f = 798,720 -> 252..269. In both modes
//    vsize -8..+9 (OSD "+8".."-9"); the tail is covered by the jump at the head (1ter E).
//  Cabinet: ws = 32..33, cap = ws - 3 - 4 >= 25, K = |vsize| - 4 (60 Hz: - 1) up to
//    24: lines available >= 224 + |vsize| up to the ring -> -14..+14 (RING_LINES 32).
wire signed [5:0] vsz_step  = $signed(status[42:38]);
wire signed [7:0] vsz_ext   = {{2{vsz_step[5]}}, vsz_step};
wire signed [7:0] vsz_pvm_r = -vsz_ext;
wire signed [7:0] vsz_cab_r = -(vsz_ext + (vsz_ext <<< 1));
wire signed [7:0] vsz_req   = status[43] ? vsz_cab_r : vsz_pvm_r;
wire signed [7:0] vsz_min   = status[43] ? (rot_act ? -8'sd9 : -8'sd14) : -8'sd8;      // Cabinet (in rotation: doc 22 section 4) : PVM
wire signed [7:0] vsz_max   = status[43] ?  8'sd14 :  8'sd9;
wire signed [7:0] vsz_lim   = (vsz_req < vsz_min) ? vsz_min
                            : (vsz_req > vsz_max) ? vsz_max : vsz_req;
wire signed [5:0] vsz_lines = vsz_lim[5:0];
reg  signed [5:0] crt_vsize_d;
reg               crt_vsmode_d;
always @(posedge clk_sys) if (ce_pix) begin
	crt_vsize_d  <= crt_on ? vsz_lines : 6'sd0;
	crt_vsmode_d <= status[43];
end

assign CRT_ON     = crt_on;
assign CRT_HSIZE  = hsize_s;
assign CRT_HPOS   = hpos_off;
assign CRT_VSHIFT = vshift_off;
assign CRT_VSIZE  = crt_vsize_d;
assign CRT_VSMODE = crt_vsmode_d;
assign CRT_VBL    = VBlank;        // TRUE VBlank of the raster that goes out, never the combined blank
// base of the read CE in eighths of a clock: native pixel of 8 clocks -> 64; CRT Rotate, 6 clocks -> 48
assign CRT_RD_BASE = rot_act ? 9'd48 : 9'd64;

// Native outputs: the adjustment happens in sys_top, downstream.
assign VGA_R  = av_r;
assign VGA_G  = av_g;
assign VGA_B  = av_b;
assign VGA_HS = HSync;
assign VGA_VS = VSync;

// Aspect ratio: Original = 4:3 arcade display, Full Screen = 0:0
// With the HDMI rotation the picture is vertical: 3:4.
wire [11:0] arx = (!ar) ? ((rotate_en | rot_act) ? 12'd3 : 12'd4) : (ar - 1'd1);
wire [11:0] ary = (!ar) ? ((rotate_en | rot_act) ? 12'd4 : 12'd3) : 12'd0;

// Integer scaling: video_freak measures the video of the core, not rotated. With the rotation the scaler gets
// the rotated frame, and the integer factor is computed on its size (FB_WIDTH, FB_HEIGHT of screen_rotate).
wire [12:0] vf_arx, vf_ary, rot_arx, rot_ary;
assign VIDEO_ARX = rotate_en ? rot_arx : vf_arx;
assign VIDEO_ARY = rotate_en ? rot_ary : vf_ary;
video_scale_int rot_scale
(
	.CLK_VIDEO  (clk_sys),
	.HDMI_WIDTH (HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.SCALE      (status[7:5]),
	.hsize      (FB_WIDTH),
	.vsize      (FB_HEIGHT),
	.arx_i      (arx),
	.ary_i      (ary),
	.arx_o      (rot_arx),
	.ary_o      (rot_ary)
);

// Forced integer scaling: Narrower HV-Integer (default), V-Integer, HV-Integer.
// Normal scaling removed because without a precise user setup it always gives a wrong result.
video_freak video_freak
(
	.CLK_VIDEO(clk_sys),
	.CE_PIXEL(ce_out),
	.VGA_VS(VSync),
	.HDMI_WIDTH(HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.VGA_DE(VGA_DE),
	.VIDEO_ARX(vf_arx),
	.VIDEO_ARY(vf_ary),
	.VGA_DE_IN(~(HBlank | VBlank)),
	.ARX(arx),
	.ARY(ary),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE(status[7:5])    // 0=Normal,1=V-Int,2=Narrower,3=Wider,4=HV-Integer
);

// ── HDMI rotation (vertical games) ──────────────────────────────────────────
// screen_rotate (sys/arcade_video.v) watches the video of the core and writes the rotated frame in the DDR3
// (0x24000000); the scaler reads it from there. Its writes pass through a queue (it has no handshake) and
// through the game side of the savestate gate, inside the game top. Off: FB_EN = 0, nothing is written.
wire [28:0] rot_addr, rot_ddr_addr;
wire [63:0] rot_din,  rot_ddr_din;
wire  [7:0] rot_be,   rot_ddr_be;
wire        rot_we,   rot_ddr_we, rot_ddr_busy, rot_ddr_hold;
wire        video_rotated;

screen_rotate u_screen_rotate
(
	.CLK_VIDEO     (clk_sys),
	.CE_PIXEL      (ce_out),

	.VGA_R         (VGA_R),
	.VGA_G         (VGA_G),
	.VGA_B         (VGA_B),
	.VGA_HS        (VGA_HS),
	.VGA_VS        (VGA_VS),
	.VGA_DE        (~(HBlank | VBlank)),

	.rotate_ccw    (rotate_ccw),
	.no_rotate     (~rotate_en),
	.flip          (flip_180),
	.video_rotated (video_rotated),

	.FB_EN         (FB_EN),
	.FB_FORMAT     (FB_FORMAT),
	.FB_WIDTH      (FB_WIDTH),
	.FB_HEIGHT     (FB_HEIGHT),
	.FB_BASE       (FB_BASE),
	.FB_STRIDE     (FB_STRIDE),
	.FB_VBL        (FB_VBL),
	.FB_LL         (FB_LL),

	.DDRAM_CLK     (),
	.DDRAM_BUSY    (1'b0),
	.DDRAM_BURSTCNT(),
	.DDRAM_ADDR    (rot_addr),
	.DDRAM_DIN     (rot_din),
	.DDRAM_BE      (rot_be),
	.DDRAM_WE      (rot_we),
	.DDRAM_RD      ()
);

Seibu_rotate_fifo u_rot_fifo (
	.clk      (clk_sys),
	.reset    (reset),
	.rot_addr (rot_addr),
	.rot_din  (rot_din),
	.rot_be   (rot_be),
	.rot_we   (rot_we),
	.ddr_addr (rot_ddr_addr),
	.ddr_din  (rot_ddr_din),
	.ddr_be   (rot_ddr_be),
	.ddr_we   (rot_ddr_we),
	.ddr_busy (rot_ddr_busy),
	.hold     (rot_ddr_hold)
);

// LED: blink during download
assign LED_USER = ioctl_download;

// ============================================================
// JTAG Debug Probes (readable via quartus_stp / System Console)
// ============================================================
// JTAG boot trace removed to save M10K for 64KB work RAM

endmodule
