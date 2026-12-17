// OpenRaster3D - PL DDR3 Dual-Frame Test Pattern Writer (Step 2.2 / 2.3)
// Writes two 1280x720 RGB565 frames into PL DDR3 via 512-bit AXI4 @ ui_clk (200 MHz):
//   Frame 0 @ 0x0000_0000: 8 color bars + white border + diagonal cross
//   Frame 1 @ 0x002D_0000: RGB565 gradient + checkerboard (for VSYNC swap verification)
// Stride = 4096 bytes/line (align_up(1280*2, 4096)), 40 beats (512-bit = 32 px/beat) per line.
module ddr_pattern_writer #(
    parameter logic [29:0] FB0_BASE     = 30'h0000_0000,
    parameter logic [29:0] FB1_BASE     = 30'h002D_0000, // 720 * 4096
    parameter int          STRIDE_BYTES = 4096,
    parameter int          BEATS_PER_LN = 40,            // 1280 px / 32 px per beat
    parameter int          NUM_LINES    = 720
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         calib_done,
    output logic         init_done,

    // 512-bit AXI4 Write Master -> MIG
    output logic [5:0]   m_axi_awid,
    output logic [29:0]  m_axi_awaddr,
    output logic [7:0]   m_axi_awlen,
    output logic [2:0]   m_axi_awsize,
    output logic [1:0]   m_axi_awburst,
    output logic         m_axi_awvalid,
    input  logic         m_axi_awready,

    output logic [511:0] m_axi_wdata,
    output logic [63:0]  m_axi_wstrb,
    output logic         m_axi_wlast,
    output logic         m_axi_wvalid,
    input  logic         m_axi_wready,

    input  logic [5:0]   m_axi_bid,
    input  logic [1:0]   m_axi_bresp,
    input  logic         m_axi_bvalid,
    output logic         m_axi_bready
);

    typedef enum logic [2:0] {
        ST_WAIT_CAL,
        ST_AW,
        ST_W,
        ST_B,
        ST_DONE
    } state_t;

    state_t state;
    logic        frame_sel;
    logic [9:0]  line_cnt;
    logic [5:0]  beat_cnt;

    assign m_axi_awid    = 6'd0;
    assign m_axi_awlen   = 8'(BEATS_PER_LN - 1); // 39 -> 40 beats
    assign m_axi_awsize  = 3'b110;               // 64 bytes/beat
    assign m_axi_awburst = 2'b01;                // INCR
    assign m_axi_awaddr  = (frame_sel ? FB1_BASE : FB0_BASE) + (30'(line_cnt) * 30'(STRIDE_BYTES));
    assign m_axi_awvalid = (state == ST_AW);

    assign m_axi_wstrb   = 64'hFFFF_FFFF_FFFF_FFFF;
    assign m_axi_wlast   = (beat_cnt == 6'(BEATS_PER_LN - 1));
    assign m_axi_wvalid  = (state == ST_W);
    assign m_axi_bready  = (state == ST_B);
    assign init_done     = (state == ST_DONE);

    // Pack 32 RGB565 pixels for current (frame_sel, line_cnt, beat_cnt)
    always_comb begin
        for (int p = 0; p < 32; p++) begin
            automatic int x = (int'(beat_cnt) << 5) + p;
            automatic int y = int'(line_cnt);
            automatic logic [15:0] pix;

            if (!frame_sel) begin
                // Frame 0: White border + diagonal cross over 8 color bars
                if (x < 4 || x >= 1276 || y < 4 || y >= 716 ||
                    (x == y) || (x + y == 719)) begin
                    pix = 16'hFFFF; // White
                end else if (x < 160)  pix = 16'hFFFF; // White
                else if (x < 320)      pix = 16'hFFE0; // Yellow
                else if (x < 480)      pix = 16'h07FF; // Cyan
                else if (x < 640)      pix = 16'h07E0; // Green
                else if (x < 800)      pix = 16'hF81F; // Magenta
                else if (x < 960)      pix = 16'hF800; // Red
                else if (x < 1120)     pix = 16'h001F; // Blue
                else                   pix = 16'h1082; // Dark gray
            end else begin
                // Frame 1: Checkerboard + RGB565 horizontal gradient bands
                if (y < 240) begin
                    pix = {5'(x >> 6), 6'd0, 5'd0};          // Red gradient
                end else if (y < 480) begin
                    pix = {5'd0, 6'(x >> 5), 5'd0};          // Green gradient
                end else if (y < 600) begin
                    pix = {5'd0, 6'd0, 5'(x >> 6)};          // Blue gradient
                end else begin
                    pix = (((x >> 5) ^ (y >> 5)) & 1) ? 16'hFFFF : 16'h001F; // Blue/White checker
                end
            end

            m_axi_wdata[p*16 +: 16] = pix;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= ST_WAIT_CAL;
            frame_sel <= 1'b0;
            line_cnt  <= 10'd0;
            beat_cnt  <= 6'd0;
        end else begin
            case (state)
                ST_WAIT_CAL: begin
                    if (calib_done) begin
                        frame_sel <= 1'b0;
                        line_cnt  <= 10'd0;
                        beat_cnt  <= 6'd0;
                        state     <= ST_AW;
                    end
                end
                ST_AW: begin
                    if (m_axi_awready) begin
                        beat_cnt <= 6'd0;
                        state    <= ST_W;
                    end
                end
                ST_W: begin
                    if (m_axi_wready) begin
                        if (m_axi_wlast) begin
                            state <= ST_B;
                        end else begin
                            beat_cnt <= beat_cnt + 6'd1;
                        end
                    end
                end
                ST_B: begin
                    if (m_axi_bvalid) begin
                        if (line_cnt == 10'(NUM_LINES - 1)) begin
                            line_cnt <= 10'd0;
                            if (frame_sel) begin
                                state <= ST_DONE;
                            end else begin
                                frame_sel <= 1'b1;
                                state     <= ST_AW;
                            end
                        end else begin
                            line_cnt <= line_cnt + 10'd1;
                            state    <= ST_AW;
                        end
                    end
                end
                ST_DONE: ;
                default: state <= ST_WAIT_CAL;
            endcase
        end
    end

endmodule
