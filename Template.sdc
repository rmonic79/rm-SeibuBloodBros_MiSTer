derive_pll_clocks
derive_clock_uncertainty

# core specific constraints

# ============================================================
# Sound chips: no multicycle. The Z80 (rmZ80), the YM2151 (rmYM2203 MODEL
# "YM2151", measured single-cycle at 96 MHz) and the OKI (rmMSM6295, bus
# synchronisers on every clock) close in one clock at 48 MHz, as does the rest
# of GundamSD_audio_z80.
# ============================================================

# ============================================================
# Video timing and CRTC registers run at ce_pix (48MHz/8 = 6MHz): 8 clk_sys
# cycles between active pixels. A conservative multicycle of 4/3, scoped to
# these two modules only. The CRT geometry modules in sys/ (crt_vsize,
# crt_adjust_sys) have registers that update on every clock: they are NOT in
# this list and close in one cycle.
# ============================================================
set VID_CE_PIX {
    *GundamSD_video_timing*
    *GundamSD_seibu_crtc*
}
# NOTE: *GundamSD_sprite_renderer* and *GundamSD_tile* (which also matches
# GundamSD_tile_layer) REMOVED from the multicycle list.
# Their prefetch FSMs are `always @(posedge clk)` WITHOUT if(ce_pix):
# they advance one state on EVERY clock cycle (full clk, not ce_pix).
# The internal paths (rom_addr = idx*128+..., dx, linebuf write) close in
# 1 CYCLE. Applying multicycle 4/3 to them grants 4 cycles to 1-cycle paths:
# the STA sees them relaxed (positive slack) but the fitter does not close them ->
# fitting-dependent instability = jittering pixels (MG worse, it has
# gfx_bank which widens the rom_addr adder). They must be constrained SINGLE-CYCLE.
# *GundamSD_text* removed too (it has no ce_pix FSM to relax: it is a wrapper).
foreach a $VID_CE_PIX {
    foreach b $VID_CE_PIX {
        set_multicycle_path -setup -from [get_registers $a] -to [get_registers $b] 4
        set_multicycle_path -hold  -from [get_registers $a] -to [get_registers $b] 3
    }
}

# ============================================================
# Reset release -> audio: the reset counter (reset_hold_cnt) runs at full
# clk_sys but its release is a one-shot, so these paths need not close in a
# single cycle. Multicycle to relieve them.
# ============================================================
set_multicycle_path -setup -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*GundamSD_audio_z80*}] 4
set_multicycle_path -hold  -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*GundamSD_audio_z80*}] 3

# ============================================================
# Sprite renderer robustness: the sprite linebuffers / opaque / pri_code paths
# are ce_pix-gated (8 cycles) but the fitter can place them tightly and they
# become fragile across refits (visible sprite glitches). Give the reset->sprite
# and sprite-internal paths explicit multicycle headroom so placement always
# closes with margin, immune to refit variance.
# ============================================================
set_multicycle_path -setup -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*GundamSD_sprite_renderer*}] 4
set_multicycle_path -hold  -from [get_registers {*reset_hold_cnt*}] -to [get_registers {*GundamSD_sprite_renderer*}] 3
