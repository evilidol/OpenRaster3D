// OpenRaster3D - CEA-861 720p60 (1280x720 @ 60Hz, 74.25 MHz) Timing & Color-Bar Generator
// Drives 24-bit RGB 4:4:4 for Xilinx ZC706 onboard ADV7511 HDMI transmitter.
module video_timing_720p (
    input  logic        pix_clk,     // 74.25 MHz
    input  logic        rst_n,
    output logic        hsync,
    output logic        vsync,
    output logic        de,
    output logic [11:0] px,
    output logic [11:0] py,
    output logic [23:0] rgb888       // {R[7:0], G[7:0], B[7:0]}
);

    // CEA-861 720p60 timing parameters (active-high HSYNC & VSYNC)
    localparam int H_ACTIVE = 1280;
    localparam int H_FP     = 110;
    localparam int H_SYNC   = 40;
    localparam int H_BP     = 220;
    localparam int H_TOTAL  = H_ACTIVE + H_FP + H_SYNC + H_BP;  // 1650

    localparam int V_ACTIVE = 720;
    localparam int V_FP     = 5;
    localparam int V_SYNC   = 5;
    localparam int V_BP     = 20;
    localparam int V_TOTAL  = V_ACTIVE + V_FP + V_SYNC + V_BP;  // 750

    logic [11:0] h_cnt, v_cnt;

    always_ff @(posedge pix_clk or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt <= 12'd0;
            v_cnt <= 12'd0;
        end else begin
            if (h_cnt == 12'(H_TOTAL - 1)) begin
                h_cnt <= 12'd0;
                if (v_cnt == 12'(V_TOTAL - 1))
                    v_cnt <= 12'd0;
                else
                    v_cnt <= v_cnt + 12'd1;
            end else begin
                h_cnt <= h_cnt + 12'd1;
            end
        end
    end

    wire de_c    = (h_cnt < H_ACTIVE) && (v_cnt < V_ACTIVE);
    wire hsync_c = (h_cnt >= (H_ACTIVE + H_FP)) && (h_cnt < (H_ACTIVE + H_FP + H_SYNC));
    wire vsync_c = (v_cnt >= (V_ACTIVE + V_FP)) && (v_cnt < (V_ACTIVE + V_FP + V_SYNC));

    // 8 vertical color bars (160 px each) to verify RGB channel ordering on ADV7511
    logic [23:0] bar_rgb;
    always_comb begin
        if (!de_c) begin
            bar_rgb = 24'h000000;
        end else if (h_cnt < 160) begin
            bar_rgb = 24'hFFFFFF; // White
        end else if (h_cnt < 320) begin
            bar_rgb = 24'hFFFF00; // Yellow
        end else if (h_cnt < 480) begin
            bar_rgb = 24'h00FFFF; // Cyan
        end else if (h_cnt < 640) begin
            bar_rgb = 24'h00FF00; // Green
        end else if (h_cnt < 800) begin
            bar_rgb = 24'hFF00FF; // Magenta
        end else if (h_cnt < 960) begin
            bar_rgb = 24'hFF0000; // Red
        end else if (h_cnt < 1120) begin
            bar_rgb = 24'h0000FF; // Blue
        end else begin
            bar_rgb = 24'h101018; // Near-Black
        end
    end

    always_ff @(posedge pix_clk or negedge rst_n) begin
        if (!rst_n) begin
            hsync  <= 1'b0;
            vsync  <= 1'b0;
            de     <= 1'b0;
            px     <= 12'd0;
            py     <= 12'd0;
            rgb888 <= 24'd0;
        end else begin
            hsync  <= hsync_c;
            vsync  <= vsync_c;
            de     <= de_c;
            px     <= de_c ? h_cnt : 12'd0;
            py     <= de_c ? v_cnt : 12'd0;
            rgb888 <= bar_rgb;
        end
    end

endmodule
