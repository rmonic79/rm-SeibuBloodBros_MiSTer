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

/*  Seibu audio subsystem (Z80 + YM2151 + OKI6295)

    Spec from MAME (seibusound.cpp + dcon.cpp):
      - Z80A (rmZ80) @ 14.31818 MHz / 4 = 3.579545 MHz
      - YM2151 (rmYM2203, MODEL "YM2151") @ 14.31818 / 4 = 3.579545 MHz
      - OKI M6295 (rmMSM6295) @ 20 MHz / 16 = 1.25 MHz, PIN7=LOW

    Z80 memory map (seibu_sound_map):
      0x0000-0x1FFF  fixed ROM 8KB
      0x2000-0x27FF  RAM 2KB
      0x4000         pending_w (sound→main pending)
      0x4001         irq_clear_w (RST18 EOI)
      0x4002         rst10_ack_w (RST10 EOI)
      0x4003         rst18_ack_w (RST18 EOI)
      0x4007         bank_w (Z80 ROM bank, 1 bit)
      0x4008-0x4009  YM2151 r/w (a0=addr[0])
      0x4010-0x4011  soundlatch_r (main→sub latch byte 0/1)
      0x4012         main_data_pending_r (main2sub pending flag)
      0x4013         coin_r (reads the HW coin/start inputs)
      0x4018-0x4019  main_data_w (sub→main latch byte 0/1)
      0x401B         coin_w (counter, ignored on MiSTer)
      0x6000         OKI M6295 r/w
      0x8000-0xFFFF  ROM bank 32KB (in SD Gundam ROM=32KB linear, no banking)

    Main↔sub comm @ 0xA0000-0xA000D (mapped in main_top.sv):
      offset 0/1: main_w → m_main2sub[0/1]
      offset 2/3: main_r → m_sub2main[0/1] (BUT offset 4 main_w → assert RST18)
      offset 4: main_w → assert RST18 IRQ to Z80
      offset 5: main_r → m_main2sub_pending (bit0)
      offset 6: main_w → set pending flags (mirror)

    Z80 IRQ (IM0):
      RST10 (vector 0xD7) ← YM2151 IRQ (fm_irqhandler)
      RST18 (vector 0xDF) ← main RST18_ASSERT
      Priority: RST18 > RST10 (im0_vector_cb)

    Coin path:
      HW button → coin_input → coin_r (Z80 read) → Z80 processes it →
      sub2main soundlatch → main reads 0xA0004 → coin_credit incremented
*/

module GundamSD_audio_z80 #(
	// savestate: indices of the four sections on the ssbus
	parameter SS_IDX_ZRAM  = -1,
	parameter SS_IDX_AMISC = -1,
	parameter SS_IDX_Z80   = -1,
	parameter SS_IDX_OKI   = -1,
	parameter SS_IDX_YM    = -1,
	parameter SS_IDX_OPL   = -1
) (
	input  wire        clk,
	input  wire        reset,
	input  wire        pause,
	// per game: 1 = SD Gundam (YM2151, OKI 1.25 MHz pin 7 low, sound flag read as 1),
	//           0 = Blood Bros, Sky Smasher (YM3812, OKI 1 MHz pin 7 high)
	input  wire        g_sdg,
	// 1 = D-Con: Z80 and YM3812 at 4 MHz, OKI at 1.32 MHz with pin 7 low (MAME dcon.cpp); with g_sdg = 0
	input  wire        g_dcon,

	// ROM download (ioctl)
	input  wire        ioctl_download,
	input  wire        ioctl_wr,
	input  wire [26:0] ioctl_addr,
	input  wire [15:0] ioctl_dout,

	// Sound comm bus from the main 68k (mapped at 0xA0000-0xA000D)
	input  wire        snd_cs,         // is_snd region active
	input  wire  [3:1] snd_addr,       // bus_addr[3:1] = offset/2 (0..6)
	input  wire        snd_wr,         // ~bus_rnw & active
	input  wire [15:0] snd_wdata,
	output wire [15:0] snd_rdata,

	// HW coin inputs (read by the Z80 at 0x4013)
	input  wire  [7:0] coin_input,     // bit0=COIN1, bit1=COIN2 (ACTIVE_HIGH)

	// OKI ADPCM ROM bridge (256KB SDRAM, port 3)
	output wire [17:0] oki_rom_addr,
	input  wire  [7:0] oki_rom_data,
	input  wire        oki_rom_ok,

	// OSD volumes (Q4.4: 16 = 100%, 32 = 200%, 0 = mute)
	input  wire  [5:0] fm_vol_q44,
	input  wire  [5:0] oki_vol_q44,

	// Audio output stereo 16-bit signed
	output reg signed [15:0] audio_l,
	output reg signed [15:0] audio_r,

	// Savestate: Z80 RAM, sound registers, rmZ80 state, rmMSM6295 state, YM2151 state.
	// The transfer happens in the savestate pause, chips stopped.
	ssbus_if.slave     ss_zram,
	ssbus_if.slave     ss_amisc,
	ssbus_if.slave     ss_z80,
	ssbus_if.slave     ss_oki,
	ssbus_if.slave     ss_ym,
	ssbus_if.slave     ss_opl,
	input  wire        ss_restore_release   // one clock at the end of the savestate pause
);

	// ─── Clock enables from clk_sys (48 MHz), fractional, exact on average ───
	// Z80 at 14.31818 MHz / 4 = 315/88 MHz. rmZ80 advances half a T-state per
	// pulse: (2 x 315/88) / 48 = 210/1408 -> one pulse every 6 or 7 clk (its
	// contract: at least 2). The first pulse after reset is the middle of a
	// T-state, the second its end, as in Darius. The end-of-T-state pulses are
	// cen_t (3.579545 MHz, every 13 or 14 clk): phiM of the YM2151 and the clock of
	// the Z80 writes to the registers (the YM2151 needs 26 clk per tick of 2 phiM:
	// with 13 or 14 clk per phiM the tick is 26, 27 or 28).
	// OKI: 1.25 / 48 = 5/192 -> every 38 or 39 clk.
	// In pause the accumulators stop: no pulse is lost, so the half T-state of the
	// Z80 and the phiM of the YM stay in step across a pause.
	reg [12:0] cen_z80_acc = 13'd0;   // 0..4223
	reg        cen_z80     = 1'b0;    // half T-state, to rmZ80
	reg        z80_half    = 1'b0;    // 0: the next pulse is the middle of a T-state, 1: its end
	reg        cen_t       = 1'b0;    // end of a T-state
	// The same accumulator for the two clocks, on a modulus of 4224 = 3 x 1408: 630 / 4224 = 210 / 1408 for the
	// 3.579545 MHz (the pulses fall on the same clocks as before), 704 / 4224 = 1 / 6 for the 4 MHz of D-Con
	// (a half T-state every 6 clk exactly).
	wire [13:0] cen_z80_nxt = {1'b0, cen_z80_acc} + (g_dcon ? 14'd704 : 14'd630);
	wire [273:0] z80_ss_dout;         // rmZ80 state; [273] = half T-state (0: first half, 1: second)
	always @(posedge clk) begin
		if (reset) begin
			cen_z80_acc <= 13'd0;
			cen_z80     <= 1'b0;
			z80_half    <= 1'b0;
			cen_t       <= 1'b0;
		end else if (ss_restore_release) begin
			// savestate: continue from the half T-state of the restored rmZ80 (as Darius);
			// the accumulator restarts from 0, a deterministic phase
			cen_z80_acc <= 13'd0;
			z80_half    <= z80_ss_dout[273];
			cen_z80     <= 1'b0;
			cen_t       <= 1'b0;
		end else begin
			cen_z80 <= 1'b0;
			cen_t   <= 1'b0;
			if (!pause) begin
				if (cen_z80_nxt >= 14'd4224) begin
					cen_z80_acc <= cen_z80_nxt[12:0] - 13'd4224;
					cen_z80     <= 1'b1;
					z80_half    <= ~z80_half;
					if (z80_half) cen_t <= 1'b1;
				end else begin
					cen_z80_acc <= cen_z80_nxt[12:0];
				end
			end
		end
	end

	reg [12:0] cen_oki_acc = 13'd0;   // 0..4799
	reg       cen_oki     = 1'b0;
	// modulus 4800 = 25 x 192: 125 / 4800 = 5 / 192 (1.25 MHz, SD Gundam), 100 / 4800 = 4 / 192 (1 MHz, Blood Bros and
	// Sky Smasher), with the pulses on the same clocks as before; 132 / 4800 = 1.32 / 48 (D-Con)
	wire [13:0] cen_oki_nxt = {1'b0, cen_oki_acc} + (g_sdg ? 14'd125 : g_dcon ? 14'd132 : 14'd100);
	always @(posedge clk) begin
		if (reset || ss_restore_release) begin
			cen_oki_acc <= 13'd0;
			cen_oki     <= 1'b0;
		end else begin
			cen_oki <= 1'b0;
			if (!pause) begin
				if (cen_oki_nxt >= 14'd4800) begin
					cen_oki_acc <= cen_oki_nxt[12:0] - 13'd4800;
					cen_oki     <= 1'b1;
				end else begin
					cen_oki_acc <= cen_oki_nxt[12:0];
				end
			end
		end
	end

	// ─── Z80 signals ─────────────────────────────────────────────────────────
	wire [15:0] z80_addr;
	wire  [7:0] z80_dout;
	reg   [7:0] z80_din;
	wire        z80_mreq_n, z80_iorq_n, z80_rd_n, z80_wr_n, z80_m1_n;
	wire        z80_int_n;

	// CS decoder forward declarations (rom_lo/rom_hi are needed in the ROM block below)
	wire rom_lo_cs   = ~z80_mreq_n && (z80_addr[15:13] == 3'b000);   // 0x0000-0x1FFF
	wire rom_hi_cs   = ~z80_mreq_n && (z80_addr[15] == 1'b1);        // 0x8000-0xFFFF
	wire ram_cs      = ~z80_mreq_n && (z80_addr[15:11] == 5'b00100); // 0x2000-0x27FF
	wire reg_cs      = ~z80_mreq_n && (z80_addr[15:5] == 11'h200);   // 0x4000-0x401F
	wire oki_cs      = ~z80_mreq_n && (z80_addr[15:12] == 4'h6);     // 0x6000-0x6FFF

	// ─── Z80 ROM 64KB raw: 2 BRAM split byte-low / byte-high (32K word) ──────
	// MRA layout: audiocpu @ ioctl_addr 0x4E0000-0x4EFFFF (64KB raw, byte-stream).
	// File 911-a05.010 is 64KB. WIDE=1 ioctl: 2 bytes per word (LSB=first byte).
	// Split in 2 BRAMs 8-bit × 32Kw: rom_lo[wordaddr]=even_byte, rom_hi[wordaddr]=odd_byte.
	//
	// MAME audiocpu region layout (sdgndmps):
	//   ROM_LOAD     "911-a05.010" 0x00000, 0x8000   → first 32KB of the file → region 0x00000-0x07FFF
	//   ROM_CONTINUE                0x10000, 0x8000  → second 32KB of the file → region 0x10000-0x17FFF
	//   ROM_COPY     "audiocpu"     0x00000 → 0x18000, 0x8000 → region 0x18000-0x1FFFF (alias bank1)
	//
	// Seibu rom_bank with length>0x10000:
	//   bank 0 → region[0x10000-0x17FFF] = second 32KB of the file
	//   bank 1 → region[0x18000-0x1FFFF] = first 32KB of the file (alias)
	//
	// Effective Z80 access map for us:
	//   0x0000-0x1FFF (rom_lo_cs): first 8KB of the ROM = file[0x0000-0x1FFF]
	//   0x8000-0xFFFF (rom_hi_cs banked):
	//     bank=0 → file[0x8000-0xFFFF]   (second 32KB)
	//     bank=1 → file[0x0000-0x7FFF]   (first 32KB alias)
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_rom_lo [0:32767];
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_rom_hi [0:32767];
	reg [7:0] z80_rom_lo_q, z80_rom_hi_q;

	wire z80_rom_dl_wr =
		ioctl_download && ioctl_wr && (ioctl_addr >= 27'h4E0000) && (ioctl_addr < 27'h4F0000);
	wire [14:0] z80_rom_dl_word = ioctl_addr[15:1];   // word index 0..32767

	// Bank register (1 bit, written by the Z80 at 0x4007)
	reg rom_bank;

	// Effective ROM byte address (16-bit linear in the 64KB file):
	//   rom_lo_cs (0x0000-0x1FFF):       z80_addr[15:0]
	//   rom_hi_cs (0x8000-0xFFFF):
	//     bank=0 → z80_addr[15:0]                  (file[0x8000-0xFFFF])
	//     bank=1 → {1'b0, z80_addr[14:0]}          (file[0x0000-0x7FFF])
	wire [15:0] z80_rom_byte_addr =
		rom_lo_cs              ? z80_addr :
		(rom_hi_cs & ~rom_bank) ? z80_addr :
		(rom_hi_cs &  rom_bank) ? {1'b0, z80_addr[14:0]} :
		                          z80_addr;

	reg z80_addr_lsb_d;
	always @(posedge clk) begin
		if (z80_rom_dl_wr) begin
			z80_rom_lo[z80_rom_dl_word] <= ioctl_dout[7:0];
			z80_rom_hi[z80_rom_dl_word] <= ioctl_dout[15:8];
		end
		// word index = byte_addr[15:1], byte select = byte_addr[0]
		z80_rom_lo_q   <= z80_rom_lo[z80_rom_byte_addr[15:1]];
		z80_rom_hi_q   <= z80_rom_hi[z80_rom_byte_addr[15:1]];
		z80_addr_lsb_d <= z80_rom_byte_addr[0];
	end

	wire [7:0] z80_rom_q = z80_addr_lsb_d ? z80_rom_hi_q : z80_rom_lo_q;

	// ─── Z80 RAM 2KB ─────────────────────────────────────────────────────────
	(* ramstyle = "M10K,no_rw_check" *) reg [7:0] z80_ram [0:2047];
	reg [7:0] z80_ram_q;

	// synthesis translate_off
	integer z80_ram_init_i;
	initial begin
		for (z80_ram_init_i = 0; z80_ram_init_i < 2048; z80_ram_init_i = z80_ram_init_i + 1)
			z80_ram[z80_ram_init_i] = 8'h00;
	end
	// synthesis translate_on

	// savestate: the adaptor takes the RAM port during the transfer (Z80 stopped)
	wire        zram_we;
	wire [10:0] zram_addr;
	wire  [7:0] zram_wdata;
	ss_ram_adaptor #(.WIDTH(8), .WIDTHAD(11), .SS_IDX(SS_IDX_ZRAM)) u_ss_zram (
		.clk(clk),
		.wren_in(ram_cs && !z80_wr_n), .addr_in(z80_addr[10:0]), .wdata_in(z80_dout),
		.wren_out(zram_we), .addr_out(zram_addr), .wdata_out(zram_wdata),
		.q_in(z80_ram_q),
		.ssbus(ss_zram)
	);

	always @(posedge clk) begin
		if (zram_we) z80_ram[zram_addr] <= zram_wdata;
		z80_ram_q <= z80_ram[zram_addr];
	end

	// ─── Savestate: sound registers (48 bits, layout at u_ss_amisc) ──────────
	wire [47:0] ss_am_out;   // values to restore
	wire        ss_am_ld;    // one clock: load them

	// ─── Sub-region decoder inside reg_cs (z80_addr[4:0] = offset 0..31) ─────
	wire is_pending_w   = reg_cs && (z80_addr[4:0] == 5'h00) && !z80_wr_n;
	wire is_irq_clear   = reg_cs && (z80_addr[4:0] == 5'h01) && !z80_wr_n;
	wire is_rst10_ack   = reg_cs && (z80_addr[4:0] == 5'h02) && !z80_wr_n;
	wire is_rst18_ack   = reg_cs && (z80_addr[4:0] == 5'h03) && !z80_wr_n;
	wire is_bank_w      = reg_cs && (z80_addr[4:0] == 5'h07) && !z80_wr_n;
	wire is_ym_access   = reg_cs && (z80_addr[4:1] == 4'h4);                      // 0x4008-0x4009
	wire is_ym_r        = is_ym_access && !z80_rd_n;
	wire is_latch_lo_r  = reg_cs && (z80_addr[4:0] == 5'h10) && !z80_rd_n;
	wire is_latch_hi_r  = reg_cs && (z80_addr[4:0] == 5'h11) && !z80_rd_n;
	wire is_pending_r   = reg_cs && (z80_addr[4:0] == 5'h12) && !z80_rd_n;
	wire is_coin_r      = reg_cs && (z80_addr[4:0] == 5'h13) && !z80_rd_n;
	wire is_data_lo_w   = reg_cs && (z80_addr[4:0] == 5'h18) && !z80_wr_n;
	wire is_data_hi_w   = reg_cs && (z80_addr[4:0] == 5'h19) && !z80_wr_n;

	// ─── ROM bank register (Z80 0x4007: bit0 → bank 0/1) ─────────────────────
	// MAME seibu_sound_device::bank_w: m_rom_bank->set_entry(BIT(data,0))
	always @(posedge clk) begin
		if (reset)
			rom_bank <= 1'b0;
		else if (ss_am_ld)
			rom_bank <= ss_am_out[0];
		else if (cen_t && is_bank_w)
			rom_bank <= z80_dout[0];
	end

	// ─── Soundlatch main↔sub state ───────────────────────────────────────────
	// 2-byte main2sub + 2-byte sub2main + pending flags
	reg [7:0] main2sub [0:1];
	reg [7:0] sub2main [0:1];
	reg       main2sub_pending;
	reg       sub2main_pending;

	// ─── IRQ controller (IM0 vector RST10/RST18) ─────────────────────────────
	// State: rst10_irq, rst10_service, rst18_irq, rst18_service
	// IRQ assertion logic:
	//   ASSERT: rst10_irq=1 (FM IRQ) or rst18_irq=1 (main wakeup)
	//   CLEAR: rst10_service=1 (during service) or EOI restores service=0
	reg rst10_irq, rst10_service;
	reg rst18_irq, rst18_service;
	wire ym_irq_n;
	wire ym_irq = ~ym_irq_n;
	reg  ym_irq_d;

	// IM0 vector inject: during m1+iorq (interrupt acknowledge) the device
	// supplies 0xDF (RST18) or 0xD7 (RST10). RST18 has priority.
	// The vector must be LATCHED at the start of the IACK and held stable
	// for the whole IACK (it can last several clk cycles). If computed
	// combinationally, when rst18_irq is cleared the vector goes back to 00
	// and the Z80 fetches 00 instead of the correct vector. Bug verified in sim.
	wire iack_active = ~z80_m1_n && ~z80_iorq_n;
	reg  iack_active_d;
	reg  [7:0] iack_vector_latched;
	wire [7:0] iack_vector_now =
	    (rst18_irq && !rst18_service) ? 8'hDF :
	    (rst10_irq && !rst10_service) ? 8'hD7 :
	                                    8'h00;
	// Latch at the rising edge of iack_active
	always @(posedge clk) begin
		if (reset) begin
			iack_active_d       <= 1'b0;
			iack_vector_latched <= 8'h00;
		end else if (ss_am_ld) begin
			iack_active_d       <= ss_am_out[38];
			iack_vector_latched <= ss_am_out[46:39];
		end else begin
			iack_active_d <= iack_active;
			if (iack_active && !iack_active_d) begin
				iack_vector_latched <= iack_vector_now;
			end
		end
	end
	wire [7:0] iack_vector = iack_active_d ? iack_vector_latched : iack_vector_now;

	// IRQ line to the Z80: ASSERT if RST10 pending (and not in service) OR RST18 pending
	wire irq_active = (rst10_irq && !rst10_service) || (rst18_irq && !rst18_service);
	assign z80_int_n = ~irq_active;

	always @(posedge clk) begin
		if (reset) begin
			rst10_irq     <= 1'b0;
			rst10_service <= 1'b0;
			rst18_irq     <= 1'b0;
			rst18_service <= 1'b0;
			ym_irq_d      <= 1'b0;
		end else if (ss_am_ld) begin
			// rst10_irq follows the YM IRQ line: it is taken from the line now, with no
			// edge. The YM is restored by its own slave in the same stream; if its line
			// changes then, the edge logic below moves rst10_irq with it (a saved value
			// could leave RST10 asserted with the line low, the Z80 in the interrupt for ever)
			rst10_irq     <= ym_irq;
			ym_irq_d      <= ym_irq;
			rst10_service <= ss_am_out[35];
			rst18_irq     <= ss_am_out[36];
			rst18_service <= ss_am_out[37];
		end else begin
			ym_irq_d <= ym_irq;
			// YM IRQ rising/falling → RST10 assert/clear
			if (ym_irq && !ym_irq_d)        rst10_irq <= 1'b1;
			else if (!ym_irq && ym_irq_d)   rst10_irq <= 1'b0;

			// Main writes to 0xA0008 (MAME offset 4) → assert RST18
			// snd_addr = bus_addr[3:1], 0xA0008 → bit[3:1]=100 = 4
			if (snd_cs && snd_wr && snd_addr == 3'd4)
				rst18_irq <= 1'b1;

			// Z80 acknowledges IRQ: FALLING edge of iack_active (= end of IACK)
			// Only then clear rst*_irq and set service. During IACK the vector
			// stays latched (see above) and the Z80 fetches it correctly.
			if (iack_active_d && !iack_active) begin
				if (iack_vector_latched == 8'hDF) begin
					rst18_service <= 1'b1;
					rst18_irq     <= 1'b0;
				end else if (iack_vector_latched == 8'hD7) begin
					rst10_service <= 1'b1;
				end
			end

			// Z80 EOI writes
			if (cen_t) begin
				if (is_irq_clear)  rst18_service <= 1'b0;
				if (is_rst10_ack)  rst10_service <= 1'b0;
				if (is_rst18_ack)  rst18_service <= 1'b0;
			end
		end
	end

	// ─── Soundlatch main_w/r logic ──────────────────────────────────────────
	// snd_addr = bus_addr[3:1] = offset/2 (0=word 0, 1=word 1, 2=word 2, 3=word 3, 4=word 4, 5=word 5, 6=word 6)
	// MAME uses byte access (umask16 0x00ff = low byte). Map of MAME offset → snd_addr:
	//   offset 0 (0xA0000) → snd_addr 0
	//   offset 1 (0xA0002) → snd_addr 1
	//   offset 2 (0xA0004) → snd_addr 2
	//   offset 3 (0xA0006) → snd_addr 3
	//   offset 5 (0xA000A) → snd_addr 5
	//   offset 6 (0xA000C) → snd_addr 6
	always @(posedge clk) begin
		if (reset) begin
			main2sub[0]      <= 8'd0;
			main2sub[1]      <= 8'd0;
			sub2main[0]      <= 8'd0;
			sub2main[1]      <= 8'd0;
			main2sub_pending <= 1'b0;
			sub2main_pending <= 1'b0;
		end else if (ss_am_ld) begin
			main2sub[0]      <= ss_am_out[8:1];
			main2sub[1]      <= ss_am_out[16:9];
			sub2main[0]      <= ss_am_out[24:17];
			sub2main[1]      <= ss_am_out[32:25];
			main2sub_pending <= ss_am_out[33];
			sub2main_pending <= ss_am_out[34];
		end else begin
			// Main writes (MAME seibu_sound_device::main_w):
			//   case 0/1: m_main2sub[offset] = data
			//   case 4:   update_irq_lines(RST18_ASSERT) — handled above
			//   case 2/6: pending flags (sub2main=0, main2sub=1)
			if (snd_cs && snd_wr) begin
				case (snd_addr)
					3'd0: main2sub[0] <= snd_wdata[7:0];
					3'd1: main2sub[1] <= snd_wdata[7:0];
					3'd2, 3'd6: begin                        // MAME case 2/6
						sub2main_pending <= 1'b0;
						main2sub_pending <= 1'b1;
					end
					default: ;
				endcase
			end
			// Z80 reads soundlatch (→ MAME implicit: no side effect)
			// Z80 writes sub2main
			if (cen_t) begin
				if (is_data_lo_w) sub2main[0] <= z80_dout;
				if (is_data_hi_w) sub2main[1] <= z80_dout;
				if (is_pending_w) begin
					main2sub_pending <= 1'b0;
					sub2main_pending <= 1'b1;
				end
			end
		end
	end

	// snd_rdata: main reads 0xA0004 (offset 2), 0xA0006 (offset 3), 0xA000A (offset 5).
	// MAME sdgndmps_sound_comms_r override (dcon.cpp:288): offset 5 hardcoded 1.
	// 68k routine @ 0x134C: if bit0==0 → main does NOT send sound commands (skip).
	// offset 2/3 = sub2main bytes (Z80 → main), offset 5 = pending flag.
	wire [7:0] main_r_data =
		(snd_addr == 3'd2) ? sub2main[0] :
		(snd_addr == 3'd3) ? sub2main[1] :
		(snd_addr == 3'd5) ? (g_sdg ? 8'h01 : {7'd0, main2sub_pending}) :   // sdgndmps override: 1; MAME main_r otherwise
		                      8'hFF;
	assign snd_rdata = {8'h00, main_r_data};

	// ─── YM2151 (rmYM2203, MODEL "YM2151") stereo ─────────────────────────────
	// Write seen once, as in Darius and Kaneko with rmZ80: the YM takes a write at
	// the first cen_t of the WR window and not again in the same window.
	reg ym_wr_seen = 1'b0;
	always @(posedge clk) begin
		if (reset)                                 ym_wr_seen <= 1'b0;
		else if (ss_am_ld)                         ym_wr_seen <= ss_am_out[47];
		else if (z80_wr_n)                         ym_wr_seen <= 1'b0;   // WR released: armed again
		else if (cen_t & is_ym_access & ~z80_wr_n) ym_wr_seen <= 1'b1;   // the YM has just taken it
	end
	wire ym_wr_n = z80_wr_n | ym_wr_seen;

	// savestate of the chip: its own words (32 bits), one ssbus slave (as Darius)
	wire  [9:0] ym_ss_addr;
	wire [31:0] ym_ss_wdata, ym_ss_rdata;
	wire        ym_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_YM), .AW(10)) u_ss_ym (
		.clk(clk), .rst(reset),
		.ss_addr(ym_ss_addr), .ss_wdata(ym_ss_wdata), .ss_we(ym_ss_we), .ss_rdata(ym_ss_rdata),
		.ssbus(ss_ym)
	);

	// cen = phiM; the stereo outputs have the scale of the chip (16 bits, saturated).
	// Two FM chips, one per game family (MODEL is fixed at synthesis): the YM2151 of SD Gundam and
	// the YM3812 of Blood Bros and Sky Smasher, on the same Z80 addresses; the game selects which one
	// gets the chip select, and which one drives the data, the IRQ and the sound.
	wire  [7:0] opm_dout, opl_dout;
	wire        opm_irq_n, opl_irq_n;
	wire [15:0] opm_left, opm_right, opl_left, opl_right;
	wire  [7:0] ym_dout   = g_sdg ? opm_dout  : opl_dout;
	assign      ym_irq_n  = g_sdg ? opm_irq_n : opl_irq_n;
	wire [15:0] ym_left   = g_sdg ? opm_left  : opl_left;
	wire [15:0] ym_right  = g_sdg ? opm_right : opl_right;
	wire signed [15:0] ym_xleft  = ym_left;
	wire signed [15:0] ym_xright = ym_right;
	// rmYM2151 = rmYM2203 with MODEL "YM2151" plus the internal reset: here the cen of the chip is stopped during the
	// reset, and the plain model goes to rest only with a reset seen while cen runs (rmYamahaFM 1.1)
	rmYM2151 #(.MODEL("YM2151"), .HAS_SSG(1'b0), .HAS_SS(1'b1)) u_ym (
		.clk         (clk),
		.rst         (reset),
		.cen         (cen_t),
		.din         (z80_dout),
		.addr        ({1'b0, z80_addr[0]}),
		.cs_n        (~(is_ym_access & g_sdg)),
		.wr_n        (ym_wr_n),
		.dout        (opm_dout),
		.irq_n       (opm_irq_n),
		.ct1         (),
		.ct2         (),
		.ioa_in      (8'h00),
		.iob_in      (8'h00),
		.ioa_out     (),
		.iob_out     (),
		.ioa_oe      (),
		.iob_oe      (),
		.psg_a       (),
		.psg_b       (),
		.psg_c       (),
		.psg_lvl_a   (),
		.psg_lvl_b   (),
		.psg_lvl_c   (),
		.psg_snd     (),
		.fm_snd      (),
		.snd         (),
		.snd_left    (opm_left),
		.snd_right   (opm_right),
		.snd_sample  (),
		.adpcma_addr (),
		.adpcma_bank (),
		.adpcma_roe_n(),
		.adpcma_data (8'h00),
		.rhy_start   (144'd0),
		.rhy_end     (144'd0),
		.adpcmb_addr (),
		.adpcmb_roe_n(),
		.adpcmb_data (8'h00),
		.ch_vol      (112'd0),        // per-voice volume: OPL models with HAS_VOL = 1 only, not read here
		.ss_addr     (ym_ss_addr),
		.ss_wdata    (ym_ss_wdata),
		.ss_we       (ym_ss_we),
		.ss_rdata    (ym_ss_rdata)
	);

	// YM3812 (rmYM2203, MODEL "YM3812"), Blood Bros and Sky Smasher: 3.579545 MHz, mono
	wire  [9:0] opl_ss_addr;
	wire [31:0] opl_ss_wdata, opl_ss_rdata;
	wire        opl_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_OPL), .AW(10)) u_ss_opl (
		.clk(clk), .rst(reset),
		.ss_addr(opl_ss_addr), .ss_wdata(opl_ss_wdata), .ss_we(opl_ss_we), .ss_rdata(opl_ss_rdata),
		.ssbus(ss_opl)
	);
	rmYM2203 #(.MODEL("YM3812"), .HAS_SSG(1'b0), .HAS_SS(1'b1)) u_opl (
		.clk         (clk),
		.rst         (reset),
		.cen         (cen_t),
		.din         (z80_dout),
		.addr        ({1'b0, z80_addr[0]}),
		.cs_n        (~(is_ym_access & ~g_sdg)),
		.wr_n        (ym_wr_n),
		.dout        (opl_dout),
		.irq_n       (opl_irq_n),
		.ct1         (),
		.ct2         (),
		.ioa_in      (8'h00),
		.iob_in      (8'h00),
		.ioa_out     (),
		.iob_out     (),
		.ioa_oe      (),
		.iob_oe      (),
		.psg_a       (),
		.psg_b       (),
		.psg_c       (),
		.psg_lvl_a   (),
		.psg_lvl_b   (),
		.psg_lvl_c   (),
		.psg_snd     (),
		.fm_snd      (),
		.snd         (),
		.snd_left    (opl_left),
		.snd_right   (opl_right),
		.snd_sample  (),
		.adpcma_addr (),
		.adpcma_bank (),
		.adpcma_roe_n(),
		.adpcma_data (8'h00),
		.rhy_start   (144'd0),
		.rhy_end     (144'd0),
		.adpcmb_addr (),
		.adpcmb_roe_n(),
		.adpcmb_data (8'h00),
		.ch_vol      (112'd0),
		.ss_addr     (opl_ss_addr),
		.ss_wdata    (opl_ss_wdata),
		.ss_we       (opl_ss_we),
		.ss_rdata    (opl_ss_rdata)
	);

	// ─── OKI MSM6295 (rmMSM6295) ──────────────────────────────────────────────
	// ROM on the SDRAM port 3 (rom_addr/rom_data/rom_ok from the module ports).
	// Parameters: the predictor saturates (SAT), attenuations 9..15 are silent.
	localparam rmOKIADPCM_pkg::att_tbl_t OKI_ATT_MAME = rmOKIADPCM_pkg::P6295_ATT_NUM_DFLT &
		{{(7*rmOKIADPCM_pkg::ATT_VW){1'b0}}, {(9*rmOKIADPCM_pkg::ATT_VW){1'b1}}};
	wire  [3:0] oki_busy;              // bit 0 = channel 1
	// the sum of the four voices as it is before the 12-bit limit of the DAC output (snd_mix, rmOKI_MSM_ADPCM 1.1):
	// signed, 0 at rest, 12 bits per voice on the 14 bits of the mixer, so voices that play together are not
	// clipped at 12 bits. With the sum inside 12 bits it is the same value as the DAC output
	wire signed [13:0] oki_sound;
	wire  [7:0] oki_dout = {4'hF, oki_busy};   // as MAME: 0xF0 | busy

	// savestate of the chip: its own words (32 bits), one ssbus slave
	localparam int OKI_SS_AW = rmOKIADPCM_pkg::ss_aw(rmOKIADPCM_pkg::ss_nwords(rmOKIADPCM_pkg::ss_build(
		rmOKIADPCM_pkg::V6295, 4, rmOKIADPCM_pkg::w_acc_of(rmOKIADPCM_pkg::M4), 0, 1'b0, 1'b0, 1'b0)));
	wire [OKI_SS_AW-1:0] oki_ss_addr;
	wire          [31:0] oki_ss_wdata, oki_ss_rdata;
	wire                 oki_ss_we;
	ss_chip_slave #(.SS_IDX(SS_IDX_OKI), .AW(OKI_SS_AW)) u_ss_oki (
		.clk(clk), .rst(reset),
		.ss_addr(oki_ss_addr), .ss_wdata(oki_ss_wdata), .ss_we(oki_ss_we), .ss_rdata(oki_ss_rdata),
		.ssbus(ss_oki)
	);

	// Chip select from the address only: the chip takes a write at the rising edge of WR
	// with CS still low. In rmZ80 MREQ rises in the same clock as WR, so a CS with MREQ in
	// it would rise together with WR and every write would be lost. The address stays
	// until the next cycle; the write strobe keeps MREQ (memory writes to $6xxx only).
	wire oki_sel = (z80_addr[15:12] == 4'h6);

	rmMSM6295 #(.P_OVF(rmOKIADPCM_pkg::SAT), .P6295_ATT_NUM(OKI_ATT_MAME)) u_oki (
		.clk(clk), .cen(cen_oki), .rst(reset),
		.ss(~g_sdg & ~g_dcon),         // pin 7: SD Gundam and D-Con LOW -> /165 (33 x 5), Blood Bros and Sky Smasher HIGH -> /132 (33 x 4)
		.ibus_in(z80_dout), .ibus_out(oki_busy), .ibus_oe(),
		.cs_n(~oki_sel), .wr_n(~(oki_cs & ~z80_wr_n)), .rd_n(~(oki_cs & ~z80_rd_n)),
		.res_pin(1'b1),                // RESET pin not driven on this board
		.rom_addr(oki_rom_addr), .rom_data(oki_rom_data), .rom_ok(oki_rom_ok),
		.snd(), .snd_mix(oki_sound), .snd_sample(),
		.ss_addr(oki_ss_addr), .ss_wdata(oki_ss_wdata), .ss_we(oki_ss_we), .ss_rdata(oki_ss_rdata),
		.tap_pred(), .tap_idx(), .tap_scur(), .tap_nib(), .tap_stb()
	);

	// savestate of the sound registers: rom_bank [0], main2sub 0/1 [16:1], sub2main 0/1 [32:17],
	// pending flags [34:33], rst10_service [35], rst18_irq [36], rst18_service [37],
	// interrupt acknowledge in progress [46:38], YM write seen [47]
	auto_save_adaptor #(.N_BITS(48), .SS_IDX(SS_IDX_AMISC)) u_ss_amisc (
		.clk(clk), .ssbus(ss_amisc),
		.bits_in({ym_wr_seen, iack_vector_latched, iack_active_d, rst18_service, rst18_irq, rst10_service,
		          sub2main_pending, main2sub_pending, sub2main[1], sub2main[0], main2sub[1], main2sub[0], rom_bank}),
		.bits_out(ss_am_out),
		.bits_wr(ss_am_ld)
	);

	// ─── Z80 din mux ─────────────────────────────────────────────────────────
	always @(*) begin
		if (iack_active)         z80_din = iack_vector;
		else if (rom_lo_cs)      z80_din = z80_rom_q;
		else if (rom_hi_cs)      z80_din = z80_rom_q;       // SD Gundam linear ROM
		else if (ram_cs)         z80_din = z80_ram_q;
		else if (is_ym_r)        z80_din = ym_dout;
		else if (is_latch_lo_r)  z80_din = main2sub[0];
		else if (is_latch_hi_r)  z80_din = main2sub[1];
		// 0x4012: MAME main_data_pending_r = sub2main_pending (the Blood Bros core used it, "verified DCon");
		// SD Gundam keeps the main2sub_pending of its core, which works on the board
		else if (is_pending_r)   z80_din = {7'd0, g_sdg ? main2sub_pending : sub2main_pending};
		else if (is_coin_r)      z80_din = coin_input;
		else if (oki_cs)         z80_din = oki_dout;
		else                     z80_din = 8'hFF;
	end

	// ─── Z80 (rmZ80) ─────────────────────────────────────────────────────────
	// cen = one pulse per half T-state (cen_z80); in pause no pulse arrives.
	// Savestate: the whole state in one clock (ss_load, with cen = 0 around it: the
	// savestate pause), through an auto_save_adaptor of 274 bits.
	wire [273:0] z80_ss_din;
	wire         z80_ss_load;
	auto_save_adaptor #(.N_BITS(274), .SS_IDX(SS_IDX_Z80)) u_ss_z80 (
		.clk(clk), .ssbus(ss_z80),
		.bits_in(z80_ss_dout), .bits_out(z80_ss_din), .bits_wr(z80_ss_load)
	);

	rmZ80 u_z80 (
		.clk      (clk),
		.cen      (cen_z80),
		.rst      (reset),   // asynchronous, active high
		.addr     (z80_addr),
		.data_in  (z80_din),
		.data_out (z80_dout),
		.data_oe  (),
		.mreq_n   (z80_mreq_n),
		.iorq_n   (z80_iorq_n),
		.rd_n     (z80_rd_n),
		.wr_n     (z80_wr_n),
		.rfsh_n   (),
		.m1_n     (z80_m1_n),
		.halt_n   (),
		.wait_n   (1'b1),
		.busreq_n (1'b1),
		.busack_n (),
		.int_n    (z80_int_n),
		.nmi_n    (1'b1),
		.ss_load  (z80_ss_load),
		.ss_din   (z80_ss_din),
		.ss_dout  (z80_ss_dout)
	);

	// ─── Audio mixer: YM stereo + OKI mono → AUDIO_L/R ──────────────────────
	// OSD volumes Q4.4 (16 = 100%). Mul to signed 23-bit then >>4 to scale back.
	wire signed [22:0] ym_l_v  = $signed(ym_xleft)  * $signed({1'b0, fm_vol_q44});
	wire signed [22:0] ym_r_v  = $signed(ym_xright) * $signed({1'b0, fm_vol_q44});
	wire signed [22:0] oki_v   = $signed({oki_sound, 2'b00}) * $signed({1'b0, oki_vol_q44});
	wire signed [18:0] ym_l_s  = ym_l_v[22:4];
	wire signed [18:0] ym_r_s  = ym_r_v[22:4];
	wire signed [18:0] oki_s   = oki_v[22:4];
	wire signed [19:0] mix_l = {ym_l_s[18], ym_l_s} + {oki_s[18], oki_s};
	wire signed [19:0] mix_r = {ym_r_s[18], ym_r_s} + {oki_s[18], oki_s};

	always @(posedge clk) begin
		if (reset) begin
			audio_l <= 16'sd0;
			audio_r <= 16'sd0;
		end else begin
			// Saturate to 16-bit
			audio_l <= (mix_l > 20'sd32767)   ? 16'sh7FFF :
			           (mix_l < -20'sd32767) ? 16'sh8000 :
			                                    mix_l[15:0];
			audio_r <= (mix_r > 20'sd32767)   ? 16'sh7FFF :
			           (mix_r < -20'sd32767) ? 16'sh8000 :
			                                    mix_r[15:0];
		end
	end

endmodule
