// OpenRaster3D - Xilinx ZC706 Phase 2 Step 1: ADV7511 720p60 Color-Bar Top
// Generates exact 74.250 MHz pixel clock from ZC706 200 MHz SYSCLK (H9/G9) via MMCME2_BASE:
//   f_VCO = 200 MHz / 10 * 37.125 = 742.5 MHz (within XC7Z045-2 [600, 1440] MHz range)
//   f_PIX = 742.5 MHz / 10.0 = 74.250 MHz (0 ppm error)
module zc706_hdmi_colorbar_top (
    input  logic        sysclk_p,     // H9  (DIFF_SSTL15, 200 MHz)
    input  logic        sysclk_n,     // G9  (DIFF_SSTL15, 200 MHz)
    input  logic        cpu_reset,    // A8  (active-high push button)

    // ADV7511 24-bit RGB 4:4:4 video bus (HR banks 11/12/13, LVCMOS25)
    output logic        hdmi_clk,
    output logic        hdmi_hsync,
    output logic        hdmi_vsync,
    output logic        hdmi_de,
    output logic [23:0] hdmi_d,

    // Status LEDs (Y21/W21 LVCMOS25, G2/A17 LVCMOS15)
    output logic [3:0]  led
);

    logic sysclk_ibuf, sysclk_bufg;
    IBUFDS u_ibufds_sysclk (
        .I  (sysclk_p),
        .IB (sysclk_n),
        .O  (sysclk_ibuf)
    );
    BUFG u_bufg_sysclk (
        .I (sysclk_ibuf),
        .O (sysclk_bufg)
    );

    logic mmcm_fb, mmcm_clk0, pix_clk, mmcm_locked;
    MMCME2_BASE #(
        .BANDWIDTH          ("OPTIMIZED"),
        .CLKIN1_PERIOD      (5.000),      // 200 MHz
        .DIVCLK_DIVIDE      (10),         // 20 MHz PFD
        .CLKFBOUT_MULT_F    (37.125),     // 742.5 MHz VCO
        .CLKOUT0_DIVIDE_F   (10.000),     // 74.250 MHz pixel clock
        .STARTUP_WAIT       ("FALSE")
    ) u_mmcm_pix (
        .CLKIN1   (sysclk_bufg),
        .CLKFBIN  (mmcm_fb),
        .CLKFBOUT (mmcm_fb),
        .CLKOUT0  (mmcm_clk0),
        .LOCKED   (mmcm_locked),
        .PWRDWN   (1'b0),
        .RST      (cpu_reset)
    );

    BUFG u_bufg_pix (
        .I (mmcm_clk0),
        .O (pix_clk)
    );

    // Synchronized active-low reset in pix_clk domain
    logic [2:0] rst_sync;
    always_ff @(posedge pix_clk or negedge mmcm_locked) begin
        if (!mmcm_locked) rst_sync <= 3'b000;
        else              rst_sync <= {rst_sync[1:0], 1'b1};
    end
    wire pix_rst_n = rst_sync[2];

    // Forward 74.25 MHz pixel clock cleanly via ODDR
    ODDR #(
        .DDR_CLK_EDGE ("SAME_EDGE")
    ) u_oddr_hdmi_clk (
        .Q  (hdmi_clk),
        .C  (pix_clk),
        .CE (1'b1),
        .D1 (1'b1),
        .D2 (1'b0),
        .R  (1'b0),
        .S  (1'b0)
    );

    logic [11:0] px, py;
    video_timing_720p u_timing (
        .pix_clk (pix_clk),
        .rst_n   (pix_rst_n),
        .hsync   (hdmi_hsync),
        .vsync   (hdmi_vsync),
        .de      (hdmi_de),
        .px      (px),
        .py      (py),
        .rgb888  (hdmi_d)
    );

    // Heartbeat counter (~1.1 Hz blink on led[0])
    logic [25:0] hb_cnt;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) hb_cnt <= 26'd0;
        else            hb_cnt <= hb_cnt + 26'd1;
    end

    assign led = {mmcm_locked, hdmi_vsync, hdmi_de, hb_cnt[25]};

endmodule
