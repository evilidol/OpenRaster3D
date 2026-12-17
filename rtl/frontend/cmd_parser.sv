// OpenRaster3D - Binary Command Stream Parser (v0.1)
// Parses 32-bit little-endian command words:
//   0x01 CLEAR_FB : [15:0] rgb565
//   0x02 CLEAR_ZB : [15:0] z16
//   0x03 DRAW_TRI : 9 payload words (3 vertices x {xy, z, rgb565})
//   0x04 SWAP_FB  : wait pipeline idle, pulse swap_pulse
module cmd_parser (
    input  logic        clk,
    input  logic        rst_n,

    // 32-bit command stream input
    input  logic        cmd_valid,
    output logic        cmd_ready,
    input  logic [31:0] cmd_data,

    // Clear / Swap control outputs
    output logic        clear_fb_valid,
    input  logic        clear_fb_ready,
    output logic [15:0] clear_fb_color,

    output logic        clear_zb_valid,
    input  logic        clear_zb_ready,
    output logic [15:0] clear_zb_val,

    output logic        swap_valid,
    input  logic        swap_ready,

    // Parsed triangle output to edge_setup
    output logic        tri_valid,
    input  logic        tri_ready,
    output logic [31:0] tri_id,
    output logic signed [15:0] v0_x, v0_y,
    output logic [15:0]        v0_z, v0_rgb,
    output logic signed [15:0] v1_x, v1_y,
    output logic [15:0]        v1_z, v1_rgb,
    output logic signed [15:0] v2_x, v2_y,
    output logic [15:0]        v2_z, v2_rgb,

    // Pipeline idle status (needed before SWAP_FB / CLEAR)
    input  logic        pipe_idle,
    output logic        err_invalid_op
);

    localparam logic [7:0] OP_CLEAR_FB = 8'h01;
    localparam logic [7:0] OP_CLEAR_ZB = 8'h02;
    localparam logic [7:0] OP_DRAW_TRI = 8'h03;
    localparam logic [7:0] OP_SWAP_FB  = 8'h04;

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_RECV_TRI,
        ST_ISSUE_TRI,
        ST_ISSUE_CLEAR_FB,
        ST_ISSUE_CLEAR_ZB,
        ST_ISSUE_SWAP,
        ST_ERROR
    } state_t;

    state_t state;
    logic [3:0]  word_idx;
    logic [31:0] tri_cnt;

    assign cmd_ready = (state == ST_IDLE) || (state == ST_RECV_TRI);

    assign clear_fb_valid = (state == ST_ISSUE_CLEAR_FB) && pipe_idle;
    assign clear_zb_valid = (state == ST_ISSUE_CLEAR_ZB) && pipe_idle;
    assign swap_valid     = (state == ST_ISSUE_SWAP)     && pipe_idle;
    assign tri_valid      = (state == ST_ISSUE_TRI);
    assign tri_id         = tri_cnt;
    assign err_invalid_op = (state == ST_ERROR);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            word_idx       <= 4'd0;
            tri_cnt        <= 32'd0;
            clear_fb_color <= 16'd0;
            clear_zb_val   <= 16'hFFFF;
            v0_x <= '0; v0_y <= '0; v0_z <= '0; v0_rgb <= '0;
            v1_x <= '0; v1_y <= '0; v1_z <= '0; v1_rgb <= '0;
            v2_x <= '0; v2_y <= '0; v2_z <= '0; v2_rgb <= '0;
        end else begin
            case (state)
                ST_IDLE: begin
                    if (cmd_valid && cmd_ready) begin
                        case (cmd_data[31:24])
                            OP_CLEAR_FB: begin
                                clear_fb_color <= cmd_data[15:0];
                                state          <= ST_ISSUE_CLEAR_FB;
                            end
                            OP_CLEAR_ZB: begin
                                clear_zb_val <= cmd_data[15:0];
                                state        <= ST_ISSUE_CLEAR_ZB;
                            end
                            OP_DRAW_TRI: begin
                                word_idx <= 4'd0;
                                state    <= ST_RECV_TRI;
                            end
                            OP_SWAP_FB: begin
                                state <= ST_ISSUE_SWAP;
                            end
                            default: begin
                                state <= ST_ERROR;
                            end
                        endcase
                    end
                end

                ST_RECV_TRI: begin
                    if (cmd_valid && cmd_ready) begin
                        case (word_idx)
                            4'd0: begin v0_x <= signed'(cmd_data[15:0]); v0_y <= signed'(cmd_data[31:16]); end
                            4'd1: begin v0_z <= cmd_data[15:0]; end
                            4'd2: begin v0_rgb <= cmd_data[15:0]; end
                            4'd3: begin v1_x <= signed'(cmd_data[15:0]); v1_y <= signed'(cmd_data[31:16]); end
                            4'd4: begin v1_z <= cmd_data[15:0]; end
                            4'd5: begin v1_rgb <= cmd_data[15:0]; end
                            4'd6: begin v2_x <= signed'(cmd_data[15:0]); v2_y <= signed'(cmd_data[31:16]); end
                            4'd7: begin v2_z <= cmd_data[15:0]; end
                            4'd8: begin v2_rgb <= cmd_data[15:0]; end
                            default: ;
                        endcase
                        if (word_idx == 4'd8) begin
                            state <= ST_ISSUE_TRI;
                        end else begin
                            word_idx <= word_idx + 4'd1;
                        end
                    end
                end

                ST_ISSUE_TRI: begin
                    if (tri_ready) begin
                        tri_cnt <= tri_cnt + 32'd1;
                        state   <= ST_IDLE;
                    end
                end

                ST_ISSUE_CLEAR_FB: begin
                    if (clear_fb_valid && clear_fb_ready) begin
                        state <= ST_IDLE;
                    end
                end

                ST_ISSUE_CLEAR_ZB: begin
                    if (clear_zb_valid && clear_zb_ready) begin
                        state <= ST_IDLE;
                    end
                end

                ST_ISSUE_SWAP: begin
                    if (swap_valid && swap_ready) begin
                        state <= ST_IDLE;
                    end
                end

                ST_ERROR: begin
                    // Stay halted until reset
                end

                default: state <= ST_ERROR;
            endcase
        end
    end

endmodule
