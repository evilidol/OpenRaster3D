// OpenRaster3D - Board-Agnostic GPU Top Module (v0.1)
// Connects cmd_parser -> edge_setup -> pixel_walker -> zbuffer_unit.
module gpu_top #(
    parameter int SCREEN_W = 64,
    parameter int SCREEN_H = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    // Configuration & fault injection
    input  logic        cfg_bug_no_topleft,
    input  logic        cfg_trace_en,
    input  logic [15:0] cfg_trace_x,
    input  logic [15:0] cfg_trace_y,

    // 32-bit binary command stream
    input  logic        cmd_valid,
    output logic        cmd_ready,
    input  logic [31:0] cmd_data,

    // Clear / Swap handshake to memory subsystem
    output logic        clear_fb_valid,
    input  logic        clear_fb_ready,
    output logic [15:0] clear_fb_color,

    output logic        clear_zb_valid,
    input  logic        clear_zb_ready,
    output logic [15:0] clear_zb_val,

    output logic        swap_valid,
    input  logic        swap_ready,

    // Pixel memory interface
    output logic        mem_req,
    input  logic        mem_ready,
    output logic [31:0] mem_addr,
    input  logic [15:0] zb_rdata,
    input  logic [15:0] fb_rdata,
    output logic        cov_inc_en,
    output logic        zb_we,
    output logic [15:0] zb_wdata,
    output logic        fb_we,
    output logic [15:0] fb_wdata,

    // Single-pixel trace output
    output logic        trace_valid,
    output logic [31:0] trace_tri_id,
    output logic signed [34:0] trace_area2,
    output logic signed [34:0] trace_e0, trace_e1, trace_e2,
    output logic [2:0]         trace_tl_mask,
    output logic               trace_covered,
    output logic [15:0]        trace_z_old,
    output logic [15:0]        trace_z_new,
    output logic               trace_z_pass,
    output logic [15:0]        trace_rgb565,
    output logic [63:0]        trace_cycle,

    // Status & performance counters
    output logic        pipe_idle,
    output logic        err_invalid_op,
    output logic [63:0] cycle_cnt
);

    // Cycle counter
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) cycle_cnt <= 64'd0;
        else        cycle_cnt <= cycle_cnt + 64'd1;
    end

    // cmd_parser -> edge_setup
    logic        tri_valid, tri_ready;
    logic [31:0] tri_id;
    logic signed [15:0] v0_x, v0_y, v1_x, v1_y, v2_x, v2_y;
    logic [15:0] v0_z, v0_rgb, v1_z, v1_rgb, v2_z, v2_rgb;

    // edge_setup -> pixel_walker
    logic        es_valid, es_ready, es_busy;
    logic [31:0] es_tri_id;
    logic signed [34:0] es_area2;
    logic signed [16:0] es_dx0, es_dy0, es_dx1, es_dy1, es_dx2, es_dy2;
    logic signed [34:0] es_e0, es_e1, es_e2;
    logic [2:0]         es_tl_mask;
    logic signed [1:0]  es_bias0, es_bias1, es_bias2;
    logic [15:0]        es_min_x, es_max_x, es_min_y, es_max_y;
    logic [15:0]        es_z0, es_z1, es_z2, es_c0, es_c1, es_c2;

    // pixel_walker -> zbuffer_unit
    logic        pw_valid, pw_ready, pw_busy, zb_busy;
    logic [31:0] pw_tri_id;
    logic [15:0] pw_x, pw_y;
    logic signed [34:0] pw_area2, pw_e0, pw_e1, pw_e2;
    logic [2:0]         pw_tl_mask;
    logic               pw_covered;
    logic [15:0]        pw_z0, pw_z1, pw_z2, pw_c0, pw_c1, pw_c2;

    assign pipe_idle = !es_busy && !pw_busy && !zb_busy;

    cmd_parser u_parser (
        .clk            (clk),
        .rst_n          (rst_n),
        .cmd_valid      (cmd_valid),
        .cmd_ready      (cmd_ready),
        .cmd_data       (cmd_data),
        .clear_fb_valid (clear_fb_valid),
        .clear_fb_ready (clear_fb_ready),
        .clear_fb_color (clear_fb_color),
        .clear_zb_valid (clear_zb_valid),
        .clear_zb_ready (clear_zb_ready),
        .clear_zb_val   (clear_zb_val),
        .swap_valid     (swap_valid),
        .swap_ready     (swap_ready),
        .tri_valid      (tri_valid),
        .tri_ready      (tri_ready),
        .tri_id         (tri_id),
        .v0_x(v0_x), .v0_y(v0_y), .v0_z(v0_z), .v0_rgb(v0_rgb),
        .v1_x(v1_x), .v1_y(v1_y), .v1_z(v1_z), .v1_rgb(v1_rgb),
        .v2_x(v2_x), .v2_y(v2_y), .v2_z(v2_z), .v2_rgb(v2_rgb),
        .pipe_idle      (pipe_idle),
        .err_invalid_op (err_invalid_op)
    );

    edge_setup #(
        .SCREEN_W (SCREEN_W),
        .SCREEN_H (SCREEN_H)
    ) u_edge_setup (
        .clk                (clk),
        .rst_n              (rst_n),
        .cfg_bug_no_topleft (cfg_bug_no_topleft),
        .in_valid           (tri_valid),
        .in_ready           (tri_ready),
        .in_tri_id          (tri_id),
        .v0_x(v0_x), .v0_y(v0_y), .v0_z(v0_z), .v0_rgb(v0_rgb),
        .v1_x(v1_x), .v1_y(v1_y), .v1_z(v1_z), .v1_rgb(v1_rgb),
        .v2_x(v2_x), .v2_y(v2_y), .v2_z(v2_z), .v2_rgb(v2_rgb),
        .out_valid          (es_valid),
        .out_ready          (es_ready),
        .out_tri_id         (es_tri_id),
        .out_area2          (es_area2),
        .out_dx0(es_dx0), .out_dy0(es_dy0),
        .out_dx1(es_dx1), .out_dy1(es_dy1),
        .out_dx2(es_dx2), .out_dy2(es_dy2),
        .out_e0_init(es_e0), .out_e1_init(es_e1), .out_e2_init(es_e2),
        .out_tl_mask        (es_tl_mask),
        .out_bias0(es_bias0), .out_bias1(es_bias1), .out_bias2(es_bias2),
        .out_min_x(es_min_x), .out_max_x(es_max_x),
        .out_min_y(es_min_y), .out_max_y(es_max_y),
        .out_z0(es_z0), .out_z1(es_z1), .out_z2(es_z2),
        .out_c0(es_c0), .out_c1(es_c1), .out_c2(es_c2),
        .busy               (es_busy)
    );

    pixel_walker u_walker (
        .clk          (clk),
        .rst_n        (rst_n),
        .in_valid     (es_valid),
        .in_ready     (es_ready),
        .in_tri_id    (es_tri_id),
        .in_area2     (es_area2),
        .in_dx0(es_dx0), .in_dy0(es_dy0),
        .in_dx1(es_dx1), .in_dy1(es_dy1),
        .in_dx2(es_dx2), .in_dy2(es_dy2),
        .in_e0_init(es_e0), .in_e1_init(es_e1), .in_e2_init(es_e2),
        .in_tl_mask   (es_tl_mask),
        .in_bias0(es_bias0), .in_bias1(es_bias1), .in_bias2(es_bias2),
        .in_min_x(es_min_x), .in_max_x(es_max_x),
        .in_min_y(es_min_y), .in_max_y(es_max_y),
        .in_z0(es_z0), .in_z1(es_z1), .in_z2(es_z2),
        .in_c0(es_c0), .in_c1(es_c1), .in_c2(es_c2),
        .frag_valid   (pw_valid),
        .frag_ready   (pw_ready),
        .frag_tri_id  (pw_tri_id),
        .frag_x       (pw_x),
        .frag_y       (pw_y),
        .frag_area2   (pw_area2),
        .frag_e0(pw_e0), .frag_e1(pw_e1), .frag_e2(pw_e2),
        .frag_tl_mask (pw_tl_mask),
        .frag_covered (pw_covered),
        .frag_z0(pw_z0), .frag_z1(pw_z1), .frag_z2(pw_z2),
        .frag_c0(pw_c0), .frag_c1(pw_c1), .frag_c2(pw_c2),
        .busy         (pw_busy)
    );

    zbuffer_unit #(
        .SCREEN_W (SCREEN_W)
    ) u_zbuffer (
        .clk          (clk),
        .rst_n        (rst_n),
        .cfg_trace_en (cfg_trace_en),
        .cfg_trace_x  (cfg_trace_x),
        .cfg_trace_y  (cfg_trace_y),
        .cycle_cnt    (cycle_cnt),
        .frag_valid   (pw_valid),
        .frag_ready   (pw_ready),
        .frag_tri_id  (pw_tri_id),
        .frag_x       (pw_x),
        .frag_y       (pw_y),
        .frag_area2   (pw_area2),
        .frag_e0(pw_e0), .frag_e1(pw_e1), .frag_e2(pw_e2),
        .frag_tl_mask (pw_tl_mask),
        .frag_covered (pw_covered),
        .frag_z0(pw_z0), .frag_z1(pw_z1), .frag_z2(pw_z2),
        .frag_c0(pw_c0), .frag_c1(pw_c1), .frag_c2(pw_c2),
        .mem_req      (mem_req),
        .mem_ready    (mem_ready),
        .mem_addr     (mem_addr),
        .zb_rdata     (zb_rdata),
        .fb_rdata     (fb_rdata),
        .cov_inc_en   (cov_inc_en),
        .zb_we        (zb_we),
        .zb_wdata     (zb_wdata),
        .fb_we        (fb_we),
        .fb_wdata     (fb_wdata),
        .trace_valid  (trace_valid),
        .trace_tri_id (trace_tri_id),
        .trace_area2  (trace_area2),
        .trace_e0(trace_e0), .trace_e1(trace_e1), .trace_e2(trace_e2),
        .trace_tl_mask(trace_tl_mask),
        .trace_covered(trace_covered),
        .trace_z_old  (trace_z_old),
        .trace_z_new  (trace_z_new),
        .trace_z_pass (trace_z_pass),
        .trace_rgb565 (trace_rgb565),
        .trace_cycle  (trace_cycle),
        .busy         (zb_busy)
    );

endmodule
