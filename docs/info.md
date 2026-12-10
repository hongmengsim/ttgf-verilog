<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

The design renders an animated complex-plane fractal at 640×480 and approximately 60 Hz with RGB222 VGA output. It uses one Tiny Tapeout tile and streams pixels without a framebuffer.

* A shared fixed-point multiplier computes four iterations per horizontal sample. Samples are 32 pixels apart, and four levels of linear blending soften transitions between adjacent samples.
* Julia, Burning Ship, Tricorn, and a Kali-style box fold use the same iteration pipeline. The complex parameter follows two triangle waves. The renderer combines the escape count with the closest orbit distance when orbit shading is enabled.
* Four palettes map the blended value into RGB. A phase offset that changes with the scanline and frame sends bands of colour through the contours. A 2×2 Bayer pattern softens quantization on the two-bit colour channels.

## How to test

1. **Connect Hardware:** Attach a **TinyVGA PMOD** to the dedicated output port (`uo_out[7:0]`) and connect it to a VGA monitor (or run the design directly in the Tiny Tapeout VGA Playground).
2. **Clock & Reset:** Apply a **25.175 MHz** (or 25 MHz) system clock to `clk` and pulse `rst_n` low to initialize the sync generator and frame counter. With all input switches (`ui_in[7:0]`) set to `0`, the display immediately renders an animated, breathing-zoom Julia set in the Electric Bioluminescence palette.
3. **Interactive Controls (`ui_in[7:0]`):** All switch updates are synchronized during the vertical blanking interval (`vpos == 480`) to prevent mid-frame screen tearing:
   * **`ui_in[0]` — Animation Speed:** `0` = smooth morph speed, `1` = 2× fast morph speed.
   * **`ui_in[1]` — Breathing Zoom:** `0` = continuous breathing zoom enabled, `1` = fixed zoom scale.
   * **`ui_in[2]` — Orbit Trap Filaments:** `0` = closest-orbit shading enabled, `1` = classic escape-iteration bands only.
   * **`ui_in[4:3]` — Fractal Formula:**
     * `00`: Animated Julia Set ($z \leftarrow z^2 + c$)
     * `01`: Burning Ship Fractal
     * `10`: Tricorn (Mandelbar) Fractal
     * `11`: Kali / Mandelbox Fold Fractal
   * **`ui_in[5]` — Travelling Colour Bands** — `0` enables bands, and `1` applies the same palette phase across all scanlines.
   * **`ui_in[7:6]` — Color Palette:**
     * `00`: Electric Bioluminescence (cyan/indigo/white)
     * `01`: Solar Corona (crimson/amber/gold)
     * `10`: Synthwave Violet & Magenta
     * `11`: Emerald Abyss

## External hardware

* **TinyVGA PMOD** connected to `uo_out[7:0]` (`uo_out[0]=R1`, `uo_out[1]=G1`, `uo_out[2]=B1`, `uo_out[3]=VSYNC`, `uo_out[4]=R0`, `uo_out[5]=G0`, `uo_out[6]=B0`, `uo_out[7]=HSYNC`) and a standard VGA display.
* **DIP switches / RP2040 GPIO inputs** on `ui_in[7:0]` to toggle speed, zoom, orbit-trap mode, fractal formula, travelling bands, and colour palettes.
