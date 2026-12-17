// OpenRaster3D - Synthesizable Z16 Depth Test, Parallel Gouraud RGB565 & Z16 Divider (v0.2)
//
// Zero extra latency for Gouraud shading:
// - Uncovered pixels bypass the divider in 1 cycle.
// - Covered pixels compute Z16 (16 cycles), R5 (5 cycles), G6 (6 cycles), and B5 (5 cycles)
//   in parallel inside the same 16-cycle restoring divider window, 100% bit-exact with Golden.
module zbuffer_unit #(
    parameter int SCREEN_W = 64
) (
    input  logic        clk,
    input  logic        rst_n,

    // Trace config & global cycle counter
    input  logic        cfg_trace_en,
    input  logic [15:0] cfg_trace_x,
    input  logic [15:0] cfg_trace_y,
    input  logic [63:0] cycle_cnt,

    // Candidate pixel input from pixel_walker
    input  logic        frag_valid,
    output logic        frag_ready,
    input  logic [31:0] frag_tri_id,
    input  logic [15:0] frag_x, frag_y,
    input  logic signed [34:0] frag_area2,
    input  logic signed [34:0] frag_e0, frag_e1, frag_e2,
    input  logic [2:0]         frag_tl_mask,
    input  logic               frag_covered,
    input  logic [15:0]        frag_z0, frag_z1, frag_z2,
    input  logic [15:0]        frag_c0, frag_c1, frag_c2,

    // Simple synchronous memory interface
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

    // Single-pixel trace output pulse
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

    output logic        busy
);

    localparam logic [15:0] DEPTH_EMPTY     = 16'hFFFF;
    localparam logic [15:0] DEPTH_MAX_VALID = 16'hFFFE;

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_MUL,
        ST_DIV,
        ST_COMMIT
    } state_t;

    state_t state;

    // Latched fragment registers
    logic [31:0]        r_tri_id;
    logic [15:0]        r_x, r_y;
    logic [34:0]        r_denom;
    logic signed [34:0] r_area2, r_e0, r_e1, r_e2;
    logic [2:0]         r_tl_mask;
    logic [15:0]        r_z0, r_z1, r_z2;
    logic [15:0]        r_c0, r_c1, r_c2;
    logic [31:0]        r_addr;

    // Parallel restoring dividers: Z (16b), R (5b), G (6b), B (5b)
    logic [50:0] div_rem_z;
    logic [15:0] div_quot_z;
    logic [39:0] div_rem_r;
    logic [4:0]  div_quot_r;
    logic [40:0] div_rem_g;
    logic [5:0]  div_quot_g;
    logic [39:0] div_rem_b;
    logic [4:0]  div_quot_b;
    logic [3:0]  div_cnt;

    // Combinational divider steps
    logic [51:0] rem_z_sh;
    logic [34:0] sub_z_res;
    logic        sub_z_ge;
    assign rem_z_sh  = {div_rem_z, 1'b0};
    assign sub_z_ge  = (rem_z_sh[51:16] >= {1'b0, r_denom});
    assign sub_z_res = 35'(rem_z_sh[51:16] - {1'b0, r_denom});

    logic [40:0] rem_r_sh;
    logic [34:0] sub_r_res;
    logic        sub_r_ge;
    assign rem_r_sh  = {div_rem_r, 1'b0};
    assign sub_r_ge  = (rem_r_sh[40:5] >= {1'b0, r_denom});
    assign sub_r_res = 35'(rem_r_sh[40:5] - {1'b0, r_denom});

    logic [41:0] rem_g_sh;
    logic [34:0] sub_g_res;
    logic        sub_g_ge;
    assign rem_g_sh  = {div_rem_g, 1'b0};
    assign sub_g_ge  = (rem_g_sh[41:6] >= {1'b0, r_denom});
    assign sub_g_res = 35'(rem_g_sh[41:6] - {1'b0, r_denom});

    logic [40:0] rem_b_sh;
    logic [34:0] sub_b_res;
    logic        sub_b_ge;
    assign rem_b_sh  = {div_rem_b, 1'b0};
    assign sub_b_ge  = (rem_b_sh[40:5] >= {1'b0, r_denom});
    assign sub_b_res = 35'(rem_b_sh[40:5] - {1'b0, r_denom});

    wire uncovered_pass = (state == ST_IDLE) && frag_valid && !frag_covered;
    wire covered_start  = (state == ST_IDLE) && frag_valid && frag_covered;

    assign frag_ready = (state == ST_IDLE) && (frag_covered ? 1'b1 : mem_ready);
    assign busy       = (state != ST_IDLE);
    assign mem_req    = (state == ST_COMMIT);

    wire [31:0] live_addr = (32'(frag_y) * 32'(SCREEN_W)) + 32'(frag_x);
    assign mem_addr = (state == ST_COMMIT) ? r_addr : live_addr;

    wire [15:0] z_new_clamped = (div_quot_z > DEPTH_MAX_VALID) ? DEPTH_MAX_VALID : div_quot_z;
    wire        z_pass_commit = (z_new_clamped < zb_rdata);
    wire [15:0] shaded_rgb565 = {div_quot_r, div_quot_g, div_quot_b};

    assign cov_inc_en = (state == ST_COMMIT) && mem_ready;
    assign zb_we      = (state == ST_COMMIT) && mem_ready && z_pass_commit;
    assign zb_wdata   = z_new_clamped;
    assign fb_we      = (state == ST_COMMIT) && mem_ready && z_pass_commit;
    assign fb_wdata   = shaded_rgb565;

    // Numerators for ST_MUL
    logic [50:0] num_z_c;
    logic [39:0] num_r_c, num_b_c;
    logic [40:0] num_g_c;

    assign num_z_c = (51'(unsigned'(r_e0)) * 51'(r_z0)) +
                     (51'(unsigned'(r_e1)) * 51'(r_z1)) +
                     (51'(unsigned'(r_e2)) * 51'(r_z2));
    assign num_r_c = (40'(unsigned'(r_e0)) * 40'(r_c0[15:11])) +
                     (40'(unsigned'(r_e1)) * 40'(r_c1[15:11])) +
                     (40'(unsigned'(r_e2)) * 40'(r_c2[15:11]));
    assign num_g_c = (41'(unsigned'(r_e0)) * 41'(r_c0[10:5])) +
                     (41'(unsigned'(r_e1)) * 41'(r_c1[10:5])) +
                     (41'(unsigned'(r_e2)) * 41'(r_c2[10:5]));
    assign num_b_c = (40'(unsigned'(r_e0)) * 40'(r_c0[4:0])) +
                     (40'(unsigned'(r_e1)) * 40'(r_c1[4:0])) +
                     (40'(unsigned'(r_e2)) * 40'(r_c2[4:0]));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_IDLE;
            r_tri_id      <= '0;
            r_x <= '0; r_y <= '0; r_denom <= '0;
            r_area2 <= '0; r_e0 <= '0; r_e1 <= '0; r_e2 <= '0;
            r_tl_mask <= '0;
            r_z0 <= '0; r_z1 <= '0; r_z2 <= '0;
            r_c0 <= '0; r_c1 <= '0; r_c2 <= '0;
            r_addr <= '0;
            div_rem_z <= '0; div_quot_z <= '0;
            div_rem_r <= '0; div_quot_r <= '0;
            div_rem_g <= '0; div_quot_g <= '0;
            div_rem_b <= '0; div_quot_b <= '0;
            div_cnt <= '0;
            trace_valid <= 1'b0;
            trace_tri_id <= '0; trace_area2 <= '0;
            trace_e0 <= '0; trace_e1 <= '0; trace_e2 <= '0;
            trace_tl_mask <= '0; trace_covered <= 1'b0;
            trace_z_old <= DEPTH_EMPTY; trace_z_new <= DEPTH_EMPTY;
            trace_z_pass <= 1'b0; trace_rgb565 <= '0; trace_cycle <= '0;
        end else begin
            trace_valid <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (uncovered_pass && mem_ready) begin
                        if (cfg_trace_en && (frag_x == cfg_trace_x) && (frag_y == cfg_trace_y)) begin
                            trace_valid   <= 1'b1;
                            trace_tri_id  <= frag_tri_id;
                            trace_area2   <= frag_area2;
                            trace_e0      <= frag_e0;
                            trace_e1      <= frag_e1;
                            trace_e2      <= frag_e2;
                            trace_tl_mask <= frag_tl_mask;
                            trace_covered <= 1'b0;
                            trace_z_old   <= zb_rdata;
                            trace_z_new   <= DEPTH_EMPTY;
                            trace_z_pass  <= 1'b0;
                            trace_rgb565  <= fb_rdata;
                            trace_cycle   <= cycle_cnt;
                        end
                    end else if (covered_start) begin
                        r_tri_id  <= frag_tri_id;
                        r_x       <= frag_x;
                        r_y       <= frag_y;
                        r_denom   <= unsigned'(frag_area2);
                        r_area2   <= frag_area2;
                        r_e0      <= frag_e0;
                        r_e1      <= frag_e1;
                        r_e2      <= frag_e2;
                        r_tl_mask <= frag_tl_mask;
                        r_z0      <= frag_z0;
                        r_z1      <= frag_z1;
                        r_z2      <= frag_z2;
                        r_c0      <= frag_c0;
                        r_c1      <= frag_c1;
                        r_c2      <= frag_c2;
                        r_addr    <= live_addr;
                        state     <= ST_MUL;
                    end
                end

                ST_MUL: begin
                    div_rem_z  <= num_z_c;  div_quot_z <= 16'd0;
                    div_rem_r  <= num_r_c;  div_quot_r <= 5'd0;
                    div_rem_g  <= num_g_c;  div_quot_g <= 6'd0;
                    div_rem_b  <= num_b_c;  div_quot_b <= 5'd0;
                    div_cnt    <= 4'd15;
                    state      <= ST_DIV;
                end

                ST_DIV: begin
                    // Z16 runs all 16 cycles (div_cnt = 15..0)
                    if (sub_z_ge) begin
                        div_rem_z  <= {sub_z_res, rem_z_sh[15:0]};
                        div_quot_z <= {div_quot_z[14:0], 1'b1};
                    end else begin
                        div_rem_z  <= rem_z_sh[50:0];
                        div_quot_z <= {div_quot_z[14:0], 1'b0};
                    end

                    // R5 & B5 run 5 cycles (div_cnt = 15..11)
                    if (div_cnt >= 4'd11) begin
                        if (sub_r_ge) begin
                            div_rem_r  <= {sub_r_res, rem_r_sh[4:0]};
                            div_quot_r <= {div_quot_r[3:0], 1'b1};
                        end else begin
                            div_rem_r  <= rem_r_sh[39:0];
                            div_quot_r <= {div_quot_r[3:0], 1'b0};
                        end
                        if (sub_b_ge) begin
                            div_rem_b  <= {sub_b_res, rem_b_sh[4:0]};
                            div_quot_b <= {div_quot_b[3:0], 1'b1};
                        end else begin
                            div_rem_b  <= rem_b_sh[39:0];
                            div_quot_b <= {div_quot_b[3:0], 1'b0};
                        end
                    end

                    // G6 runs 6 cycles (div_cnt = 15..10)
                    if (div_cnt >= 4'd10) begin
                        if (sub_g_ge) begin
                            div_rem_g  <= {sub_g_res, rem_g_sh[5:0]};
                            div_quot_g <= {div_quot_g[4:0], 1'b1};
                        end else begin
                            div_rem_g  <= rem_g_sh[40:0];
                            div_quot_g <= {div_quot_g[4:0], 1'b0};
                        end
                    end

                    if (div_cnt == 4'd0) state <= ST_COMMIT;
                    else                 div_cnt <= div_cnt - 4'd1;
                end

                ST_COMMIT: begin
                    if (mem_ready) begin
                        if (cfg_trace_en && (r_x == cfg_trace_x) && (r_y == cfg_trace_y)) begin
                            trace_valid   <= 1'b1;
                            trace_tri_id  <= r_tri_id;
                            trace_area2   <= r_area2;
                            trace_e0      <= r_e0;
                            trace_e1      <= r_e1;
                            trace_e2      <= r_e2;
                            trace_tl_mask <= r_tl_mask;
                            trace_covered <= 1'b1;
                            trace_z_old   <= zb_rdata;
                            trace_z_new   <= z_new_clamped;
                            trace_z_pass  <= z_pass_commit;
                            trace_rgb565  <= z_pass_commit ? shaded_rgb565 : fb_rdata;
                            trace_cycle   <= cycle_cnt;
                        end
                        state <= ST_IDLE;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
