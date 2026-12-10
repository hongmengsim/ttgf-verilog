import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

import os
import itertools
from PIL import Image, ImageChops


@cocotb.test()
async def test_project(dut):

    # Set clock period to 40 ns (25 MHz)
    CLOCK_PERIOD = 40

    # Set VGA timing parameters matching hvsync_generator.v
    H_DISPLAY = 640
    H_FRONT   =  16
    H_SYNC    =  96
    H_BACK    =  48
    V_DISPLAY = 480
    V_FRONT   =  10
    V_SYNC    =   2
    V_BACK    =  33

    # Number of frames to capture
    CAPTURE_FRAMES = 3

    # Derived constants
    H_SYNC_START = H_DISPLAY + H_FRONT
    H_SYNC_END = H_SYNC_START + H_SYNC
    H_TOTAL = H_SYNC_END + H_BACK
    V_SYNC_START = V_DISPLAY + V_FRONT
    V_SYNC_END = V_SYNC_START + V_SYNC
    V_TOTAL = V_SYNC_END + V_BACK

    # Palette mapping uo_out values to RGB color
    # uo_out = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]}
    palette = [bytes(3)] * 256
    for r1, r0, g1, g0, b1, b0 in itertools.product(range(2), repeat=6):
        red = 170*r1 + 85*r0
        green = 170*g1 + 85*g0
        blue = 170*b1 + 85*b0
        color_index = b0<<6|g0<<5|r0<<4|b1<<2|g1<<1|r1<<0
        for sync_bits in (0x00, 0x08, 0x80, 0x88):
            palette[color_index | sync_bits] = bytes((red, green, blue))

    # Set up the clock
    clock = Clock(dut.clk, CLOCK_PERIOD, unit="ns")
    cocotb.start_soon(clock.start())

    # Reset the design
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10, rising=False)
    dut.rst_n.value = 1

    # Prime the look-ahead renderer for one complete raster. This also
    # returns to (0, 0). Sample on falling edges, after the gate delays.
    await ClockCycles(dut.clk, H_TOTAL * V_TOTAL, rising=False)

    os.makedirs("output", exist_ok=True)
    first_frame = None
    animation_seen = False
    for frame_number in range(CAPTURE_FRAMES):
        framebuffer = bytearray(V_DISPLAY * H_DISPLAY * 3)
        for y in range(V_TOTAL):
            for x in range(H_TOTAL):
                pins = dut.uo_out.value
                assert pins.is_resolvable, f"Unknown VGA output at ({x}, {y}): {pins}"
                pixel = int(pins)

                # Sync outputs are registered from the previous pixel.
                sync_x = (x - 1) % H_TOTAL
                sync_y = y if x else (y - 1) % V_TOTAL
                expected_hsync = not (H_SYNC_START <= sync_x < H_SYNC_END)
                expected_vsync = not (V_SYNC_START <= sync_y < V_SYNC_END)
                assert bool(pixel & 0x80) == expected_hsync, f"HSYNC at ({x}, {y})"
                assert bool(pixel & 0x08) == expected_vsync, f"VSYNC at ({x}, {y})"

                if x < H_DISPLAY and y < V_DISPLAY:
                    offset = 3 * (y * H_DISPLAY + x)
                    framebuffer[offset:offset + 3] = palette[pixel]
                else:
                    assert pixel & 0x77 == 0, f"RGB not blanked at ({x}, {y})"
                await ClockCycles(dut.clk, 1, rising=False)

        frame = Image.frombytes("RGB", (H_DISPLAY, V_DISPLAY), bytes(framebuffer))
        frame.save(f"output/frame{frame_number}.png")
        if first_frame is None:
            first_frame = frame
            assert any(lo != hi for lo, hi in frame.getextrema()), "VGA frame is a flat colour"
        elif ImageChops.difference(first_frame, frame).getbbox() is not None:
            animation_seen = True

    assert animation_seen, "VGA frames did not change during animation"
