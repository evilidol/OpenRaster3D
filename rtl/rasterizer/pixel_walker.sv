// OpenRaster3D - Incremental Bounding-Box Pixel Walker (v0.1)
// Zero multipliers in inner loop: steps E0/E1/E2 via pure 35-bit additions.
// Emits every candidate pixel inside the bounding box (with covered flag)
// so both coverage counts and single-pixel trace match C++ Golden Model exactly.
module pixel_walker (
    input  logic        clk,
    input  logic        rst_n,

    // Setup input from edge_setup
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [31:0] in_tri_id,
    input  logic signed [34:0] in_area2,
    input  logic signed [16:0] in_dx0, in_dy0,
    input  logic signed [16:0] in_dx1, in_dy1,
    input  logic signed [16:0] in_dx2, in_dy2,
    input  logic signed [34:0] in_e0_init, in_e1_init, in_e2_init,
    input  logic [2:0]         in_tl_mask,
    input  logic signed [1:0]  in_bias0, in_bias1, in_bias2,
    input  logic [15:0]        in_min_x, in_max_x, in_min_y, in_max_y,
    input  logic [15:0]        in_z0, in_z1, in_z2,
    input  logic [15:0]        in_c0, in_c1, in_c2,

    // Candidate pixel output to zbuffer_unit
    output logic        frag_valid,
    input  logic        frag_ready,
    output logic [31:0] frag_tri_id,
    output logic [15:0] frag_x, frag_y,
    output logic signed [34:0] frag_area2,
    output logic signed [34:0] frag_e0, frag_e1, frag_e2,
    output logic [2:0]         frag_tl_mask,
    output logic               frag_covered,
    output logic [15:0]        frag_z0, frag_z1, frag_z2,
    output logic [15:0]        frag_c0, frag_c1, frag_c2,
    output logic               busy
);

    logic active;
    logic [31:0] r_tri_id;
    logic signed [34:0] r_area2;
    logic signed [34:0] step_x0, step_x1, step_x2;
    logic signed [34:0] step_y0, step_y1, step_y2;
    logic signed [34:0] e0_row, e1_row, e2_row;
    logic signed [34:0] e0_cur, e1_cur, e2_cur;
    logic [2:0]         r_tl_mask;
    logic signed [1:0]  r_bias0, r_bias1, r_bias2;
    logic [15:0]        r_min_x, r_max_x, r_max_y;
    logic [15:0]        cur_x, cur_y;
    logic [15:0]        r_z0, r_z1, r_z2, r_c0, r_c1, r_c2;

    assign in_ready = !active;
    assign busy     = active;

    assign frag_valid   = active;
    assign frag_tri_id  = r_tri_id;
    assign frag_x       = cur_x;
    assign frag_y       = cur_y;
    assign frag_area2   = r_area2;
    assign frag_e0      = e0_cur;
    assign frag_e1      = e1_cur;
    assign frag_e2      = e2_cur;
    assign frag_tl_mask = r_tl_mask;
    assign frag_z0      = r_z0;
    assign frag_z1      = r_z1;
    assign frag_z2      = r_z2;
    assign frag_c0      = r_c0;
    assign frag_c1      = r_c1;
    assign frag_c2      = r_c2;

    // Coverage check: (E + bias >= 0) for all 3 edges
    assign frag_covered = ((e0_cur + 35'(r_bias0)) >= 35'sd0) &&
                          ((e1_cur + 35'(r_bias1)) >= 35'sd0) &&
                          ((e2_cur + 35'(r_bias2)) >= 35'sd0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active <= 1'b0;
            r_tri_id <= '0; r_area2 <= '0;
            step_x0 <= '0; step_x1 <= '0; step_x2 <= '0;
            step_y0 <= '0; step_y1 <= '0; step_y2 <= '0;
            e0_row <= '0; e1_row <= '0; e2_row <= '0;
            e0_cur <= '0; e1_cur <= '0; e2_cur <= '0;
            r_tl_mask <= '0;
            r_bias0 <= '0; r_bias1 <= '0; r_bias2 <= '0;
            r_min_x <= '0; r_max_x <= '0; r_max_y <= '0;
            cur_x <= '0; cur_y <= '0;
            r_z0 <= '0; r_z1 <= '0; r_z2 <= '0; r_c0 <= '0; r_c1 <= '0; r_c2 <= '0;
        end else begin
            if (!active) begin
                if (in_valid) begin
                    active    <= 1'b1;
                    r_tri_id  <= in_tri_id;
                    r_area2   <= in_area2;
                    // +1 pixel in X => +16 in Q12.4 => E += -16 * dy
                    step_x0   <= -(35'(in_dy0) <<< 4);
                    step_x1   <= -(35'(in_dy1) <<< 4);
                    step_x2   <= -(35'(in_dy2) <<< 4);
                    // +1 pixel in Y => +16 in Q12.4 => E += +16 * dx
                    step_y0   <=  (35'(in_dx0) <<< 4);
                    step_y1   <=  (35'(in_dx1) <<< 4);
                    step_y2   <=  (35'(in_dx2) <<< 4);
                    e0_row    <= in_e0_init;
                    e1_row    <= in_e1_init;
                    e2_row    <= in_e2_init;
                    e0_cur    <= in_e0_init;
                    e1_cur    <= in_e1_init;
                    e2_cur    <= in_e2_init;
                    r_tl_mask <= in_tl_mask;
                    r_bias0   <= in_bias0;
                    r_bias1   <= in_bias1;
                    r_bias2   <= in_bias2;
                    r_min_x   <= in_min_x;
                    r_max_x   <= in_max_x;
                    r_max_y   <= in_max_y;
                    cur_x     <= in_min_x;
                    cur_y     <= in_min_y;
                    r_z0      <= in_z0;
                    r_z1      <= in_z1;
                    r_z2      <= in_z2;
                    r_c0      <= in_c0;
                    r_c1      <= in_c1;
                    r_c2      <= in_c2;
                end
            end else if (frag_ready) begin
                if (cur_x == r_max_x) begin
                    if (cur_y == r_max_y) begin
                        active <= 1'b0;
                    end else begin
                        cur_x  <= r_min_x;
                        cur_y  <= cur_y + 16'd1;
                        e0_row <= e0_row + step_y0;
                        e1_row <= e1_row + step_y1;
                        e2_row <= e2_row + step_y2;
                        e0_cur <= e0_row + step_y0;
                        e1_cur <= e1_row + step_y1;
                        e2_cur <= e2_row + step_y2;
                    end
                end else begin
                    cur_x  <= cur_x + 16'd1;
                    e0_cur <= e0_cur + step_x0;
                    e1_cur <= e1_cur + step_x1;
                    e2_cur <= e2_cur + step_x2;
                end
            end
        end
    end

endmodule
