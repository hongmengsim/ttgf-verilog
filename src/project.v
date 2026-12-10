`default_nettype none

module tt_um_hongmengsim_gds (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

    wire hsync, vsync, display_on;
    wire [9:0] hpos, vpos;

    hvsync_generator hvsync_gen (
        .clk(clk),
        .reset(~rst_n),
        .hsync(hsync),
        .vsync(vsync),
        .display_on(display_on),
        .hpos(hpos),
        .vpos(vpos)
    );

    reg [10:0] frame;
    reg [7:0]  ui_sync;

    // Controls (coolest defaults active when switches are 0)
    wire       speed      = ui_sync[0];
    wire       zoom_en    = ~ui_sync[1];     // 1 = smooth breathing zoom
    wire       trap_en    = ~ui_sync[2];     // 1 = smooth orbit-trap filaments
    wire [1:0] formula    = ui_sync[4:3];    // 00 = Classic Julia Set by default
    wire [1:0] palette    = ui_sync[7:6];    // 00 = Electric Biolume by default

    // 1. Smooth triangle-wave oscillators for morphing Julia constant c = (c_r, c_i)
    wire [7:0] tri_a = frame[8] ? ~frame[7:0] : frame[7:0];
    wire [7:0] tri_b = frame[9] ? ~frame[8:1] : frame[8:1];

    // Fixed-point Q3.6 format (64 = 1.0)
    wire signed [9:0] c_r = $signed({4'b0000, tri_a[7:2]}) - 10'sd68; // -1.06 .. -0.06
    wire signed [9:0] c_i = $signed({4'b0000, tri_b[7:2]}) - 10'sd20; // -0.31 .. +0.69

    // 2. Pre-charged 4-pixel look-ahead (hpos 796..799 pre-computes block 0 of the next scanline)
    wire [9:0] hpos_ahead = (hpos >= 10'd796) ? (hpos - 10'd796) : (hpos + 10'd4);
    wire [9:0] vpos_ahead = (hpos >= 10'd796) ? ((vpos >= 10'd524) ? 10'd0 : (vpos + 10'd1)) : vpos;

    wire signed [10:0] raw_x = $signed({1'b0, hpos_ahead[9:2], 2'b00}) - 11'sd320; // -320 .. +316
    wire signed [10:0] raw_y = $signed({1'b0, vpos_ahead}) - 11'sd240;             // -240 .. +239

    // Explicit sign-extended 3/8 zoom scale (zero >>> operator ambiguity!)
    wire signed [9:0] qtr_x = $signed({raw_x[10], raw_x[10:2]}); // raw_x / 4
    wire signed [9:0] eth_x = $signed({{2{raw_x[10]}}, raw_x[10:3]}); // raw_x / 8
    wire signed [9:0] zoom_x = qtr_x + eth_x; // -120 .. +118

    wire signed [9:0] qtr_y = $signed({raw_y[10], raw_y[10:2]}); // raw_y / 4
    wire signed [9:0] eth_y = $signed({{2{raw_y[10]}}, raw_y[10:3]}); // raw_y / 8
    wire signed [9:0] zoom_y = qtr_y + eth_y; // -90 .. +89

    // Gentle breathing zoom offset
    wire [5:0] zoom_wave = tri_b[6] ? ~tri_b[5:0] : tri_b[5:0];
    wire signed [9:0] z_offset = $signed({6'b000000, zoom_wave[5:2]});

    wire signed [9:0] z0_r = zoom_en ? (zoom_x - z_offset) : zoom_x;
    wire signed [9:0] z0_i = zoom_en ? (zoom_y - z_offset) : zoom_y;

    // 3. 4-Clock Time-Multiplexed 8-Iteration Pipeline
    reg signed [9:0] z_pipe_r, z_pipe_i;
    reg [7:0]        trap_pipe;
    reg [3:0]        iter_pipe;
    reg              esc_pipe;

    wire is_first_cycle = (hpos[1:0] == 2'b00);
    wire is_last_cycle  = (hpos[1:0] == 2'b11);

    wire signed [9:0] in_r   = is_first_cycle ? z0_r : z_pipe_r;
    wire signed [9:0] in_i   = is_first_cycle ? z0_i : z_pipe_i;
    wire [3:0]        in_it  = is_first_cycle ? 4'd0 : iter_pipe;
    wire              in_esc = is_first_cycle ? 1'b0 : esc_pipe;

    // Pre-iteration fold for Burning Ship (|Re|, |Im|) or Tricorn (Re, -Im)
    wire signed [9:0] a0_r = (formula == 2'b01 && in_r[9]) ? -in_r : in_r;
    wire signed [9:0] a0_i = (formula == 2'b01 && in_i[9]) ? -in_i :
                             (formula == 2'b10)            ? -in_i : in_i;

    // --- Iteration Step A ---
    wire signed [10:0] sum0   = a0_r + a0_i;
    wire signed [10:0] diff0  = a0_r - a0_i;
    wire signed [21:0] sq1_r  = sum0 * diff0;
    wire signed [19:0] prod1  = a0_r * a0_i;

    wire signed [9:0] box1_r  = (a0_r > 10'sd48) ? (10'sd96 - a0_r) : (a0_r < -10'sd48) ? (-10'sd96 - a0_r) : a0_r;
    wire signed [9:0] box1_i  = (a0_i > 10'sd48) ? (10'sd96 - a0_i) : (a0_i < -10'sd48) ? (-10'sd96 - a0_i) : a0_i;

    // Note: (2 * a0_r * a0_i) >> 6 == (a0_r * a0_i) >> 5 -> prod1[19:5]!
    wire signed [15:0] raw1_r = (formula == 2'b11) ? $signed({{5{box1_r[9]}}, box1_r, 1'b0}) : $signed(sq1_r[21:6]);
    wire signed [15:0] raw1_i = (formula == 2'b11) ? $signed({{5{box1_i[9]}}, box1_i, 1'b0}) : $signed({prod1[19], prod1[19:5]});

    wire signed [15:0] full1_r = raw1_r + $signed({{6{c_r[9]}}, c_r});
    wire signed [15:0] full1_i = raw1_i + $signed({{6{c_i[9]}}, c_i});

    wire [15:0] abs1_r = full1_r[15] ? $unsigned(-full1_r) : $unsigned(full1_r);
    wire [15:0] abs1_i = full1_i[15] ? $unsigned(-full1_i) : $unsigned(full1_i);
    wire        esc1   = in_esc || ((abs1_r + abs1_i) >= 16'd192);

    wire signed [9:0] z1_r  = esc1 ? in_r : $signed(full1_r[9:0]);
    wire signed [9:0] z1_i  = esc1 ? in_i : $signed(full1_i[9:0]);
    wire [3:0]        iter1 = esc1 ? in_it : (in_it + 4'd1);

    // Pre-iteration fold for Step B
    wire signed [9:0] a1_r = (formula == 2'b01 && z1_r[9]) ? -z1_r : z1_r;
    wire signed [9:0] a1_i = (formula == 2'b01 && z1_i[9]) ? -z1_i :
                             (formula == 2'b10)            ? -z1_i : z1_i;

    // --- Iteration Step B ---
    wire signed [10:0] sum1   = a1_r + a1_i;
    wire signed [10:0] diff1  = a1_r - a1_i;
    wire signed [21:0] sq2_r  = sum1 * diff1;
    wire signed [19:0] prod2  = a1_r * a1_i;

    wire signed [9:0] box2_r  = (a1_r > 10'sd48) ? (10'sd96 - a1_r) : (a1_r < -10'sd48) ? (-10'sd96 - a1_r) : a1_r;
    wire signed [9:0] box2_i  = (a1_i > 10'sd48) ? (10'sd96 - a1_i) : (a1_i < -10'sd48) ? (-10'sd96 - a1_i) : a1_i;

    wire signed [15:0] raw2_r = (formula == 2'b11) ? $signed({{5{box2_r[9]}}, box2_r, 1'b0}) : $signed(sq2_r[21:6]);
    wire signed [15:0] raw2_i = (formula == 2'b11) ? $signed({{5{box2_i[9]}}, box2_i, 1'b0}) : $signed({prod2[19], prod2[19:5]});

    wire signed [15:0] full2_r = raw2_r + $signed({{6{c_r[9]}}, c_r});
    wire signed [15:0] full2_i = raw2_i + $signed({{6{c_i[9]}}, c_i});

    wire [15:0] abs2_r = full2_r[15] ? $unsigned(-full2_r) : $unsigned(full2_r);
    wire [15:0] abs2_i = full2_i[15] ? $unsigned(-full2_i) : $unsigned(full2_i);
    wire        esc2   = esc1 || ((abs2_r + abs2_i) >= 16'd192);

    wire signed [9:0] z2_r  = esc2 ? z1_r : $signed(full2_r[9:0]);
    wire signed [9:0] z2_i  = esc2 ? z1_i : $signed(full2_i[9:0]);
    wire [3:0]        iter2 = esc2 ? iter1 : (iter1 + 4'd1);

    // Smooth radial + cross-axis orbit trap (curved exterior halos)
    wire [9:0] abs_z2_r  = z2_r[9] ? $unsigned(-z2_r) : $unsigned(z2_r);
    wire [9:0] abs_z2_i  = z2_i[9] ? $unsigned(-z2_i) : $unsigned(z2_i);
    wire [9:0] l1_mag    = abs_z2_r + abs_z2_i;
    wire [7:0] rad_dist  = (l1_mag > 10'd255) ? 8'd255 : l1_mag[7:0];
    wire [7:0] cross_raw = (abs_z2_r < abs_z2_i) ?
                           ((abs_z2_r > 10'd127) ? 8'd255 : {abs_z2_r[6:0], 1'b0}) :
                           ((abs_z2_i > 10'd127) ? 8'd255 : {abs_z2_i[6:0], 1'b0});

    wire [7:0] step_metric = trap_en ? (esc2 ? rad_dist : ({1'b0, cross_raw[7:1]} + {1'b0, rad_dist[7:1]}))
                                     : rad_dist;

    wire [7:0] min_orbit = is_first_cycle ? step_metric :
                           (!esc2 && (step_metric < trap_pipe)) ? step_metric : trap_pipe;

    wire [7:0] final_metric = trap_en ? (min_orbit + {iter2, 4'b0000}) : {iter2, 4'b0000};

    reg [7:0] prev_val, fractal_val;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            z_pipe_r    <= 10'sd0;
            z_pipe_i    <= 10'sd0;
            trap_pipe   <= 8'd255;
            iter_pipe   <= 4'd0;
            esc_pipe    <= 1'b0;
            prev_val    <= 8'd0;
            fractal_val <= 8'd0;
        end else begin
            z_pipe_r  <= z2_r;
            z_pipe_i  <= z2_i;
            trap_pipe <= min_orbit;
            iter_pipe <= iter2;
            esc_pipe  <= esc2;
            if (is_last_cycle) begin
                prev_val    <= (hpos == 10'd799) ? final_metric : fractal_val;
                fractal_val <= final_metric;
            end
        end
    end

    // 4. 4-Tap Horizontal Linear Interpolator
    reg [9:0] interp_sum;
    always @(*) begin
        case (hpos[1:0])
            2'b00: interp_sum = {prev_val, 2'b00};
            2'b01: interp_sum = ({prev_val, 1'b0} + prev_val) + fractal_val;
            2'b10: interp_sum = {prev_val, 1'b0} + {fractal_val, 1'b0};
            2'b11: interp_sum = prev_val + ({fractal_val, 1'b0} + fractal_val);
        endcase
    end
    wire [7:0] smooth_val = interp_sum[9:2];

    // 5. Smooth continuous triangle-wave color mapping
    wire [7:0] phase   = smooth_val + {frame[5:0], 2'b00};
    wire [7:0] wave_a  = phase[7] ? {~phase[6:0], 1'b0} : {phase[6:0], 1'b0};
    wire [7:0] phase_b = phase + 8'd85;
    wire [7:0] wave_b  = phase_b[7] ? {~phase_b[6:0], 1'b0} : {phase_b[6:0], 1'b0};

    reg [3:0] r4, g4, b4;
    always @(*) begin
        case (palette)
            2'b00: begin // Electric Bioluminescence
                r4 = (wave_a[7:4] > 4'd10) ? (wave_a[7:4] - 4'd8) : 4'd0;
                g4 = wave_a[7:4];
                b4 = 4'd4 + wave_b[7:4];
            end
            2'b01: begin // Solar Corona
                r4 = 4'd3 + wave_a[7:4];
                g4 = wave_b[7:4];
                b4 = (wave_a[7:4] > 4'd10) ? (wave_a[7:4] - 4'd8) : 4'd0;
            end
            2'b10: begin // Synthwave Violet & Magenta
                r4 = wave_a[7:4];
                g4 = wave_b[7:5];
                b4 = 4'd5 + wave_a[7:5];
            end
            2'b11: begin // Emerald Abyss
                r4 = (wave_a[7:4] > 4'd12) ? 4'd5 : 4'd0;
                g4 = wave_a[7:4];
                b4 = wave_b[7:5];
            end
        endcase
    end

    // 6. 2x2 Spatial Bayer Dithering
    wire [1:0] bayer  = {hpos[0] ^ vpos[0], vpos[0]};
    wire [1:0] r_dith = (r4[3:2] == 2'b11) ? 2'b11 : (r4[3:2] + ((r4[1:0] > bayer) ? 2'b01 : 2'b00));
    wire [1:0] g_dith = (g4[3:2] == 2'b11) ? 2'b11 : (g4[3:2] + ((g4[1:0] > bayer) ? 2'b01 : 2'b00));
    wire [1:0] b_dith = (b4[3:2] == 2'b11) ? 2'b11 : (b4[3:2] + ((b4[1:0] > bayer) ? 2'b01 : 2'b00));

    wire [1:0] r_out = r_dith & {2{display_on}};
    wire [1:0] g_out = g_dith & {2{display_on}};
    wire [1:0] b_out = b_dith & {2{display_on}};

    // TinyVGA PMOD pinout
    assign uo_out[0] = r_out[1];
    assign uo_out[4] = r_out[0];
    assign uo_out[1] = g_out[1];
    assign uo_out[5] = g_out[0];
    assign uo_out[2] = b_out[1];
    assign uo_out[6] = b_out[0];
    assign uo_out[3] = vsync;
    assign uo_out[7] = hsync;

    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    // Update animation & switches cleanly during vertical blanking (vpos == 480)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frame   <= 11'd0;
            ui_sync <= 8'd0;
        end else if (hpos == 10'd0 && vpos == 10'd480) begin
            frame   <= frame + (speed ? 11'd2 : 11'd1);
            ui_sync <= ui_in;
        end
    end

    wire _unused = &{ena, uio_in, ui_sync[5], frame[10], hpos_ahead[1:0],
                     raw_x[1:0], raw_y[1:0], zoom_wave[1:0], interp_sum[1:0],
                     sq1_r[5:0], prod1[4:0], sq2_r[5:0], prod2[4:0], 1'b0};

endmodule
