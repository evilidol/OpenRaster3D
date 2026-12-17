// OpenRaster3D - Triangle Edge Setup Unit (v0.1)
// Computes overflow-free 35-bit signed 2*Area, 17-bit edge deltas,
// Top-Left fill rule biases, clamped bounding box, and initial E0/E1/E2 at (min_x, min_y).
module edge_setup #(
    parameter int SCREEN_W = 64,
    parameter int SCREEN_H = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    // Fault-injection config: 1 disables Top-Left tie-breaking rule
    input  logic        cfg_bug_no_topleft,

    // Input triangle from cmd_parser
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] in_tri_id,
    input  logic signed [15:0] v0_x, v0_y,
    input  logic [15:0]        v0_z, v0_rgb,
    input  logic signed [15:0] v1_x, v1_y,
    input  logic [15:0]        v1_z, v1_rgb,
    input  logic signed [15:0] v2_x, v2_y,
    input  logic [15:0]        v2_z, v2_rgb,

    // Setup output to pixel_walker
    output logic        out_valid,
    input  logic        out_ready,
    output logic [31:0] out_tri_id,
    output logic signed [34:0] out_area2,
    output logic signed [16:0] out_dx0, out_dy0,
    output logic signed [16:0] out_dx1, out_dy1,
    output logic signed [16:0] out_dx2, out_dy2,
    output logic signed [34:0] out_e0_init, out_e1_init, out_e2_init,
    output logic [2:0]         out_tl_mask,
    output logic signed [1:0]  out_bias0, out_bias1, out_bias2,
    output logic [15:0]        out_min_x, out_max_x, out_min_y, out_max_y,
    output logic [15:0]        out_z0, out_z1, out_z2,
    output logic [15:0]        out_c0, out_c1, out_c2,
    output logic               busy
);

    localparam logic [15:0] DEPTH_MAX_VALID = 16'hFFFE;

    // 17-bit widened vertex coords
    logic signed [16:0] x0, y0, x1, y1, x2, y2;
    assign x0 = {v0_x[15], v0_x};
    assign y0 = {v0_y[15], v0_y};
    assign x1 = {v1_x[15], v1_x};
    assign y1 = {v1_y[15], v1_y};
    assign x2 = {v2_x[15], v2_x};
    assign y2 = {v2_y[15], v2_y};

    // Edge deltas: e0=(v1->v2), e1=(v2->v0), e2=(v0->v1)
    logic signed [16:0] dx0, dy0, dx1, dy1, dx2, dy2;
    assign dx0 = x2 - x1; assign dy0 = y2 - y1;
    assign dx1 = x0 - x2; assign dy1 = y0 - y2;
    assign dx2 = x1 - x0; assign dy2 = y1 - y0;

    // 35-bit signed 2*Area = (x1-x0)*(y2-y0) - (y1-y0)*(x2-x0)
    logic signed [16:0] ax, ay, bx, by;
    assign ax = x1 - x0;
    assign ay = y1 - y0;
    assign bx = x2 - x0;
    assign by = y2 - y0;

    logic signed [34:0] area2_c;
    assign area2_c = (35'(ax) * 35'(by)) - (35'(ay) * 35'(bx));

    // Top-Left predicate: (dy < 0) || (dy == 0 && dx > 0)
    logic tl0_c, tl1_c, tl2_c;
    assign tl0_c = (dy0 < 0) || ((dy0 == 0) && (dx0 > 0));
    assign tl1_c = (dy1 < 0) || ((dy1 == 0) && (dx1 > 0));
    assign tl2_c = (dy2 < 0) || ((dy2 == 0) && (dx2 > 0));

    // Bounding box in Q12.4 -> integer pixels clamped to [0, SCREEN-1]
    function automatic logic signed [15:0] min3_s16(
        input logic signed [15:0] a, b, c
    );
        logic signed [15:0] m;
        m = (a < b) ? a : b;
        return (m < c) ? m : c;
    endfunction

    function automatic logic signed [15:0] max3_s16(
        input logic signed [15:0] a, b, c
    );
        logic signed [15:0] m;
        m = (a > b) ? a : b;
        return (m > c) ? m : c;
    endfunction

    // Exact arithmetic floor/ceil division by 16 matching C++ Golden Model
    function automatic logic signed [15:0] floor_div16(input logic signed [15:0] val);
        return val >>> 4;
    endfunction

    function automatic logic signed [15:0] ceil_div16(input logic signed [15:0] val);
        logic signed [16:0] tmp;
        tmp = 17'(val) + 17'sd15;
        return 16'(tmp >>> 4);
    endfunction

    logic signed [15:0] bb_min_x_raw, bb_max_x_raw, bb_min_y_raw, bb_max_y_raw;
    logic signed [15:0] bb_min_x_c, bb_max_x_c, bb_min_y_c, bb_max_y_c;
    logic               bbox_valid_c;

    always_comb begin
        bb_min_x_raw = floor_div16(min3_s16(v0_x, v1_x, v2_x));
        bb_max_x_raw = ceil_div16 (max3_s16(v0_x, v1_x, v2_x));
        bb_min_y_raw = floor_div16(min3_s16(v0_y, v1_y, v2_y));
        bb_max_y_raw = ceil_div16 (max3_s16(v0_y, v1_y, v2_y));

        bb_min_x_c = (bb_min_x_raw < 16'sd0) ? 16'sd0 : bb_min_x_raw;
        bb_max_x_c = (bb_max_x_raw > 16'(SCREEN_W - 1)) ? 16'(SCREEN_W - 1) : bb_max_x_raw;
        bb_min_y_c = (bb_min_y_raw < 16'sd0) ? 16'sd0 : bb_min_y_raw;
        bb_max_y_c = (bb_max_y_raw > 16'(SCREEN_H - 1)) ? 16'(SCREEN_H - 1) : bb_max_y_raw;

        bbox_valid_c = (area2_c > 35'sd0) && (bb_min_x_c <= bb_max_x_c) && (bb_min_y_c <= bb_max_y_c);
    end

    // Initial sample center (sx0, sy0) = (min_x << 4) + 8
    logic signed [16:0] sx0_c, sy0_c;
    assign sx0_c = (17'(bb_min_x_c) <<< 4) + 17'sd8;
    assign sy0_c = (17'(bb_min_y_c) <<< 4) + 17'sd8;

    logic signed [34:0] e0_init_c, e1_init_c, e2_init_c;
    assign e0_init_c = ((35'(sy0_c) - 35'(y1)) * 35'(dx0)) - ((35'(sx0_c) - 35'(x1)) * 35'(dy0));
    assign e1_init_c = ((35'(sy0_c) - 35'(y2)) * 35'(dx1)) - ((35'(sx0_c) - 35'(x2)) * 35'(dy1));
    assign e2_init_c = ((35'(sy0_c) - 35'(y0)) * 35'(dx2)) - ((35'(sx0_c) - 35'(x0)) * 35'(dy2));

    assign in_ready = !out_valid || out_ready;
    assign busy     = out_valid;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid   <= 1'b0;
            out_tri_id  <= '0;
            out_area2   <= '0;
            out_dx0 <= '0; out_dy0 <= '0;
            out_dx1 <= '0; out_dy1 <= '0;
            out_dx2 <= '0; out_dy2 <= '0;
            out_e0_init <= '0; out_e1_init <= '0; out_e2_init <= '0;
            out_tl_mask <= '0;
            out_bias0 <= '0; out_bias1 <= '0; out_bias2 <= '0;
            out_min_x <= '0; out_max_x <= '0; out_min_y <= '0; out_max_y <= '0;
            out_z0 <= '0; out_z1 <= '0; out_z2 <= '0;
            out_c0 <= '0; out_c1 <= '0; out_c2 <= '0;
        end else begin
            if (in_valid && in_ready) begin
                if (bbox_valid_c) begin
                    out_valid   <= 1'b1;
                    out_tri_id  <= in_tri_id;
                    out_area2   <= area2_c;
                    out_dx0 <= dx0; out_dy0 <= dy0;
                    out_dx1 <= dx1; out_dy1 <= dy1;
                    out_dx2 <= dx2; out_dy2 <= dy2;
                    out_e0_init <= e0_init_c;
                    out_e1_init <= e1_init_c;
                    out_e2_init <= e2_init_c;
                    out_tl_mask <= {tl2_c, tl1_c, tl0_c};
                    out_bias0   <= (cfg_bug_no_topleft || tl0_c) ? 2'sd0 : -2'sd1;
                    out_bias1   <= (cfg_bug_no_topleft || tl1_c) ? 2'sd0 : -2'sd1;
                    out_bias2   <= (cfg_bug_no_topleft || tl2_c) ? 2'sd0 : -2'sd1;
                    out_min_x   <= 16'(bb_min_x_c);
                    out_max_x   <= 16'(bb_max_x_c);
                    out_min_y   <= 16'(bb_min_y_c);
                    out_max_y   <= 16'(bb_max_y_c);
                    out_z0      <= (v0_z > DEPTH_MAX_VALID) ? DEPTH_MAX_VALID : v0_z;
                    out_z1      <= (v1_z > DEPTH_MAX_VALID) ? DEPTH_MAX_VALID : v1_z;
                    out_z2      <= (v2_z > DEPTH_MAX_VALID) ? DEPTH_MAX_VALID : v2_z;
                    out_c0      <= v0_rgb;
                    out_c1      <= v1_rgb;
                    out_c2      <= v2_rgb;
                end else begin
                    // Culled degenerate / back-facing / off-screen triangle
                    out_valid <= 1'b0;
                end
            end else if (out_valid && out_ready) begin
                out_valid <= 1'b0;
            end
        end
    end

endmodule
