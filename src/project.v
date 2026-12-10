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
    wire       bands_en   = ~ui_sync[5];     // Travelling colour bands when switch 5 is low
    wire [1:0] palette    = ui_sync[7:6];    // 00 = Electric Biolume by default

    // 1. Smooth triangle-wave oscillators for morphing Julia constant c = (c_r, c_i)
    wire [7:0] tri_a = frame[8] ? ~frame[7:0] : frame[7:0];
    wire [7:0] tri_b = frame[9] ? ~frame[8:1] : frame[8:1];

    // Q4 coordinates: sample every 32 pixels and finish the next sample
    // during the current group. The final group of each line primes the next line.
    wire [4:0] group_ahead = (hpos[9:5] == 5'd24) ? 5'd0 : hpos[9:5] + 5'd1;
    wire [9:0] next_vpos = (vpos == 10'd524) ? 10'd0 : vpos + 10'd1;
    wire [9:0] sample_y = (hpos[9:5] == 5'd24) ? next_vpos : vpos;
    wire signed [7:0] x = $signed({1'b0, group_ahead, 2'b00}) - 8'sd40;
    wire signed [7:0] y = $signed({1'b0, sample_y[9:3]}) - 8'sd30;
    wire signed [6:0] zoom = zoom_en ? $signed({5'b0, tri_b[5:4]}) : 7'sd0;
    wire signed [6:0] quarter_x = $signed({x[7], x[7:2]});
    wire signed [6:0] quarter_y = $signed({y[7], y[7:2]});
    wire signed [6:0] seed_r = $signed(x[6:0]) - quarter_x - zoom;
    wire signed [6:0] seed_i = $signed(y[6:0]) - quarter_y - zoom;
    wire signed [6:0] c_r = $signed({3'b0, tri_a[7:4]}) - 7'sd17;
    wire signed [6:0] c_i = $signed({3'b0, tri_b[7:4]}) - 7'sd5;

    // Four iterations per 32 pixels. Register operands, products, and the
    // escape calculation separately to shorten the feedback path.
    wire [2:0] phase_index = hpos[2:0];
    reg signed [6:0] z_r, z_i;
    reg signed [6:0] operand_a, operand_b;
    wire signed [13:0] product = operand_a * operand_b;
    reg signed [13:0] product_q;
    reg signed [8:0] fold_q, fold_pipe;
    reg signed [9:0] real_next, imag_next;
    reg [5:0] abs_real, abs_imag;
    reg [6:0] magnitude;
    reg escaped;
    reg [2:0] iterations;
    reg [5:0] min_orbit;
    reg [7:0] fractal_val;

    wire signed [6:0] a = (formula == 2'b01 && z_r[6]) ? -z_r : z_r;
    wire signed [6:0] b = ((formula == 2'b01 && z_i[6]) || formula == 2'b10)
                        ? -z_i : z_i;
    wire signed [7:0] a_wide = $signed({a[6], a});
    wire signed [7:0] b_wide = $signed({b[6], b});
    // Halve the real operands before multiplying so both components can
    // share a 7x7 multiplier. The product scaling restores the factor of four.
    wire signed [7:0] real_sum = a_wide + b_wide;
    wire signed [7:0] real_diff = a_wide - b_wide;
    wire signed [7:0] fold_input = (phase_index == 3'd2) ?
        $signed({z_i[6], z_i}) : $signed({z_r[6], z_r});
    wire signed [7:0] folded = (fold_input > 8'sd12) ? 8'sd24 - fold_input :
                               (fold_input < -8'sd12) ? -8'sd24 - fold_input : fold_input;

    // The escape threshold bounds feedback to +/-47 in Q4. Even the
    // larger imaginary intermediate (47*47/8 + c_i) fits in ten bits.
    wire imag_phase = (phase_index == 3'd4);
    wire signed [9:0] scaled = imag_phase ? $signed(product_q[12:3]) : $signed(product_q[11:2]);
    wire signed [9:0] c_term = imag_phase ?
        $signed({{3{c_i[6]}}, c_i}) : $signed({{3{c_r[6]}}, c_r});
    wire signed [9:0] component = c_term + ((formula == 2'b11) ?
        $signed({fold_pipe[8], fold_pipe}) : scaled);

    wire escape_now = escaped || (magnitude >= 7'd48);
    wire [2:0] next_iterations = iterations + (escape_now ? 3'd0 : 3'd1);
    wire [5:0] next_orbit = (!escape_now && magnitude[5:0] < min_orbit) ?
                           magnitude[5:0] : min_orbit;

    // Each component can saturate at 63 because escape is tested at 48.
    function [5:0] abs_clipped;
        input [9:0] value;
        begin
            if (value[9])
                abs_clipped = (&value[8:6] && |value[5:0]) ? -value[5:0] : 6'd63;
            else
                abs_clipped = (|value[8:6]) ? 6'd63 : value[5:0];
        end
    endfunction

    always @(posedge clk) begin
        product_q <= product;
        fold_pipe <= fold_q;
        if (phase_index == 3'd1 || phase_index == 3'd2) begin
            operand_a <= (phase_index == 3'd2) ? a : $signed(real_sum[7:1]);
            operand_b <= (phase_index == 3'd2) ? b : $signed(real_diff[7:1]);
            fold_q <= {folded, 1'b0};
        end
        if (phase_index == 3'd3)
            real_next <= component;
        if (phase_index == 3'd4) begin
            imag_next <= component;
            abs_real <= abs_clipped(real_next);
        end
        if (phase_index == 3'd5)
            abs_imag <= abs_clipped(imag_next);
        if (phase_index == 3'd6)
            magnitude <= {1'b0, abs_real} + {1'b0, abs_imag};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            z_r <= 7'sd0;
            z_i <= 7'sd0;
            escaped <= 1'b0;
            iterations <= 3'd0;
            min_orbit <= 6'd63;
            fractal_val <= 8'd0;
        end else if (hpos[4:0] == 5'd0) begin
            z_r <= seed_r;
            z_i <= seed_i;
            escaped <= 1'b0;
            iterations <= 3'd0;
            min_orbit <= 6'd63;
        end else if (phase_index == 3'd7) begin
            escaped <= escape_now;
            iterations <= next_iterations;
            min_orbit <= next_orbit;
            if (!escape_now) begin
                z_r <= real_next[6:0];
                z_i <= imag_next[6:0];
            end
            if (hpos[4:0] == 5'd31)
                fractal_val <= {next_iterations, 5'b0} + (trap_en ? {2'b0, next_orbit} : 8'd0);
        end
    end

    // Four equally spaced blend levels use two small averaging adders.
    // Start each scanline from its own first sample to avoid a wrap seam.
    reg [6:0] previous_sample;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            previous_sample <= 7'd0;
        else if (hpos[4:0] == 5'd0)
            previous_sample <= fractal_val[7:1];
    end
    wire [6:0] current_sample = fractal_val[7:1];
    wire [7:0] middle_sum = {1'b0, previous_sample} + {1'b0, current_sample};
    wire [6:0] edge_sample = hpos[4] ? current_sample : previous_sample;
    wire [7:0] quarter_sum = {1'b0, middle_sum[7:1]} + {1'b0, edge_sample};
    wire [6:0] blend = hpos[3] ? quarter_sum[7:1] :
                       hpos[4] ? middle_sum[7:1] : previous_sample;

    // Shift the palette by scanline and frame to move colour through the
    // evolving contours. Switch 5 selects a spatially uniform palette phase.
    wire [7:0] row_phase = bands_en ? vpos[8:1] : 8'd0;
    wire [7:0] animation_phase = frame[7:0] + row_phase;
    wire [7:0] smooth_sample = (hpos == 10'd0) ? fractal_val : {blend, 1'b0};
    wire [7:0] phase = smooth_sample + animation_phase;
    wire [7:0] wave_a  = phase[7] ? {~phase[6:0], 1'b0} : {phase[6:0], 1'b0};
    wire [7:0] phase_b = phase + 8'd85;
    wire [7:0] wave_b  = phase_b[7] ? {~phase_b[6:0], 1'b0} : {phase_b[6:0], 1'b0};

    reg [3:0] r4, g4, b4;
    always @(*) begin
        case (palette)
            2'b00: begin // Electric Bioluminescence
                r4 = (wave_a[7:4] > 4'd10) ? (wave_a[7:4] - 4'd8) : 4'd0;
                g4 = wave_a[7:4];
                b4 = 4'd4 + {1'b0, wave_b[7:5]};
            end
            2'b01: begin // Solar Corona
                r4 = 4'd3 + {1'b0, wave_a[7:5]};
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

    wire _unused = &{ena, uio_in, frame[10], tri_a[3:0],
                     tri_b[3:0], sample_y[2:0], product_q[13], product_q[1:0], real_sum[0], real_diff[0], middle_sum[0], quarter_sum[0], 1'b0};

endmodule

