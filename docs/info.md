<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

This design is a real-time, 8-iteration recursive complex-plane fractal generator outputting 640×480 @ 60 Hz VGA video (RGB222) with zero framebuffers or external memory.

* **Time-Multiplexed 8-Iteration Pipeline:** To fit inside a single Tiny Tapeout tile without excessive multiplier area, the pixel datapath computes two complex fixed-point (`Q3.6`) iterations per clock cycle across a 4-clock (`hpos[1:0]`) pipeline, achieving 8 recursive iterations for every 4-pixel horizontal block. Real-part squaring uses the factored form $(r + i)(r - i)$ to minimize multiplier count, while a sticky escape guard halts iteration once $|Re(z)| + |Im(z)| \ge 3.0$ to prevent fixed-point overflow.
* **Multiple Recursive Formulas & Orbit Trapping:** Depending on `ui_in[4:3]`, the engine evaluates the classic Julia set ($z \leftarrow z^2 + c$), Burning Ship ($z \leftarrow (|Re(z)| + i|Im(z)|)^2 + c$), Tricorn ($z \leftarrow \bar{z}^2 + c$), or a multiplier-free Kali box-fold fractal while smoothly morphing the complex parameter $c$ along dual triangle-wave oscillators. An orbit-trap accumulator tracks the closest approach of $z_n$ to the coordinate axes blended with radial escape distance to render continuous interior filaments and exterior halos.
* **Horizontal Interpolation & Bayer Dithering:** A 4-tap shift-and-add linear interpolator smooths transitions across 4-pixel computation blocks, followed by triangle-wave RGB palette mapping and a 2×2 spatial Bayer dither matrix (`{hpos[0] ^ vpos[0], vpos[0]}`) to expand the 6-bit RGB222 output into smooth multi-level gradients.

## How to test

1. **Connect Hardware:** Attach a **TinyVGA PMOD** to the dedicated output port (`uo_out[7:0]`) and connect it to a VGA monitor (or run the design directly in the Tiny Tapeout VGA Playground).
2. **Clock & Reset:** Apply a **25.175 MHz** (or 25 MHz) system clock to `clk` and pulse `rst_n` low to initialize the sync generator and frame counter. With all input switches (`ui_in[7:0]`) set to `0`, the display immediately renders an animated, breathing-zoom Julia set in the Electric Bioluminescence palette.
3. **Interactive Controls (`ui_in[7:0]`):** All switch updates are synchronized during the vertical blanking interval (`vpos == 480`) to prevent mid-frame screen tearing:
   * **`ui_in[0]` — Animation Speed:** `0` = smooth morph speed, `1` = 2× fast morph speed.
   * **`ui_in[1]` — Breathing Zoom:** `0` = continuous breathing zoom enabled, `1` = fixed zoom scale.
   * **`ui_in[2]` — Orbit Trap Filaments:** `0` = orbit-trap tendrils + radial halo enabled, `1` = classic escape-iteration bands only.
   * **`ui_in[4:3]` — Fractal Formula:**
     * `00`: Animated Julia Set ($z \leftarrow z^2 + c$)
     * `01`: Burning Ship Fractal
     * `10`: Tricorn (Mandelbar) Fractal
     * `11`: Kali / Mandelbox Fold Fractal
   * **`ui_in[7:6]` — Color Palette:**
     * `00`: Electric Bioluminescence (cyan/indigo/white)
     * `01`: Solar Corona (crimson/amber/gold)
     * `10`: Synthwave Violet & Magenta
     * `11`: Emerald Abyss

## External hardware

* **TinyVGA PMOD** connected to `uo_out[7:0]` (`uo_out[0]=R1`, `uo_out[1]=G1`, `uo_out[2]=B1`, `uo_out[3]=VSYNC`, `uo_out[4]=R0`, `uo_out[5]=G0`, `uo_out[6]=B0`, `uo_out[7]=HSYNC`) and a standard VGA display.
* **DIP switches / RP2040 GPIO inputs** on `ui_in[7:0]` to toggle speed, zoom, orbit-trap mode, fractal formula, and color palettes.
