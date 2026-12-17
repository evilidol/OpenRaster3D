// OpenRaster3D - Xilinx ZC706 Phase 2 Step 2.2/2.3: MIG PL-DDR3 720p60 Scanout + VSYNC Swap Top
//
// Features:
// - Proven ZC706 MIG DDR3 (512-bit AXI4 @ 200 MHz ui_clk, 1 GB SODIMM)
// - Auto-writes 2 native 1280x720 RGB565 frames into PL DDR3 (0x0000_0000 & 0x002D_0000)
// - Streams active front buffer over xpm_fifo_async to ADV7511 720p60 (74.250 MHz)
// - Auto-swaps front/back buffer every ~2.1s on VSYNC (tear-free double buffering demo)
// - LEDs: [3]=calib_done, [2]=underrun_sticky (should stay OFF!), [1]=init_done, [0]=heartbeat
module zc706_hdmi_ddr_top (
    input  logic        sysclk_p,
    input  logic        sysclk_n,
    input  logic        cpu_reset,

    // PL DDR3 SODIMM pins (managed by MIG 7-Series)
    inout  wire  [63:0] ddr3_dq,
    inout  wire  [7:0]  ddr3_dqs_p,
    inout  wire  [7:0]  ddr3_dqs_n,
    output wire  [13:0] ddr3_addr,
    output wire  [2:0]  ddr3_ba,
    output wire         ddr3_ras_n,
    output wire         ddr3_cas_n,
    output wire         ddr3_we_n,
    output wire         ddr3_reset_n,
    output wire  [0:0]  ddr3_ck_p,
    output wire  [0:0]  ddr3_ck_n,
    output wire  [0:0]  ddr3_cke,
    output wire  [0:0]  ddr3_cs_n,
    output wire  [7:0]  ddr3_dm,
    output wire  [0:0]  ddr3_odt,

    // ADV7511 24-bit RGB 4:4:4 video bus
    output logic        hdmi_clk,
    output logic        hdmi_hsync,
    output logic        hdmi_vsync,
    output logic        hdmi_de,
    output logic [23:0] hdmi_d,

    // Status LEDs
    output logic [3:0]  led
);

    // =========================================================================
    // 1. 200 MHz SYSCLK -> MIG sys_clk_i & 74.250 MHz HDMI pix_clk MMCM
    // =========================================================================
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
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (5.000),
        .DIVCLK_DIVIDE    (10),
        .CLKFBOUT_MULT_F  (37.125),  // 742.5 MHz VCO
        .CLKOUT0_DIVIDE_F (10.000),  // 74.250 MHz exact
        .STARTUP_WAIT     ("FALSE")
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

    logic [2:0] pix_rst_sync;
    always_ff @(posedge pix_clk or negedge mmcm_locked) begin
        if (!mmcm_locked) pix_rst_sync <= 3'b000;
        else              pix_rst_sync <= {pix_rst_sync[1:0], 1'b1};
    end
    wire pix_rst_n = pix_rst_sync[2];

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

    // =========================================================================
    // 2. Proven ZC706 MIG 7-Series PL DDR3 (512-bit AXI4 @ 200 MHz ui_clk)
    // =========================================================================
    wire         ui_clk, ui_rst, calib_done, mig_mmcm_locked;
    logic        mig_aresetn;
    always_ff @(posedge ui_clk) mig_aresetn <= ~ui_rst;

    // AXI4 Write (from ddr_pattern_writer)
    logic [5:0]   awid, bid;
    logic [29:0]  awaddr;
    logic [7:0]   awlen;
    logic [2:0]   awsize;
    logic [1:0]   awburst, bresp;
    logic         awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    logic [511:0] wdata;
    logic [63:0]  wstrb;

    // AXI4 Read (from ddr_hdmi_scanout)
    logic [5:0]   arid, rid;
    logic [29:0]  araddr;
    logic [7:0]   arlen;
    logic [2:0]   arsize;
    logic [1:0]   arburst, rresp;
    logic         arvalid, arready, rlast, rvalid, rready;
    logic [511:0] rdata;

    mig_ddr3 u_mig (
        .ddr3_addr           (ddr3_addr),
        .ddr3_ba             (ddr3_ba),
        .ddr3_cas_n          (ddr3_cas_n),
        .ddr3_ck_n           (ddr3_ck_n),
        .ddr3_ck_p           (ddr3_ck_p),
        .ddr3_cke            (ddr3_cke),
        .ddr3_ras_n          (ddr3_ras_n),
        .ddr3_reset_n        (ddr3_reset_n),
        .ddr3_we_n           (ddr3_we_n),
        .ddr3_dq             (ddr3_dq),
        .ddr3_dqs_n          (ddr3_dqs_n),
        .ddr3_dqs_p          (ddr3_dqs_p),
        .ddr3_cs_n           (ddr3_cs_n),
        .ddr3_dm             (ddr3_dm),
        .ddr3_odt            (ddr3_odt),
        .init_calib_complete (calib_done),
        .ui_clk              (ui_clk),
        .ui_clk_sync_rst     (ui_rst),
        .mmcm_locked         (mig_mmcm_locked),
        .aresetn             (mig_aresetn),
        .app_sr_req          (1'b0),
        .app_ref_req         (1'b0),
        .app_zq_req          (1'b0),
        .app_sr_active       (),
        .app_ref_ack         (),
        .app_zq_ack          (),
        .s_axi_awid          (awid),
        .s_axi_awaddr        (awaddr),
        .s_axi_awlen         (awlen),
        .s_axi_awsize        (awsize),
        .s_axi_awburst       (awburst),
        .s_axi_awlock        (1'b0),
        .s_axi_awcache       (4'b0011),
        .s_axi_awprot        (3'b000),
        .s_axi_awqos         (4'd0),
        .s_axi_awvalid       (awvalid),
        .s_axi_awready       (awready),
        .s_axi_wdata         (wdata),
        .s_axi_wstrb         (wstrb),
        .s_axi_wlast         (wlast),
        .s_axi_wvalid        (wvalid),
        .s_axi_wready        (wready),
        .s_axi_bid           (bid),
        .s_axi_bresp         (bresp),
        .s_axi_bvalid        (bvalid),
        .s_axi_bready        (bready),
        .s_axi_arid          (arid),
        .s_axi_araddr        (araddr),
        .s_axi_arlen         (arlen),
        .s_axi_arsize        (arsize),
        .s_axi_arburst       (arburst),
        .s_axi_arlock        (1'b0),
        .s_axi_arcache       (4'b0011),
        .s_axi_arprot        (3'b000),
        .s_axi_arqos         (4'd0),
        .s_axi_arvalid       (arvalid),
        .s_axi_arready       (arready),
        .s_axi_rid           (rid),
        .s_axi_rdata         (rdata),
        .s_axi_rresp         (rresp),
        .s_axi_rlast         (rlast),
        .s_axi_rvalid        (rvalid),
        .s_axi_rready        (rready),
        .sys_clk_i           (sysclk_bufg),
        .sys_rst             (cpu_reset)
    );

    // =========================================================================
    // 3. Test Frame Writer & Double-Buffer Scanout Engine
    // =========================================================================
    logic init_done;
    ddr_pattern_writer u_writer (
        .clk           (ui_clk),
        .rst_n         (mig_aresetn),
        .calib_done    (calib_done),
        .init_done     (init_done),
        .m_axi_awid    (awid),
        .m_axi_awaddr  (awaddr),
        .m_axi_awlen   (awlen),
        .m_axi_awsize  (awsize),
        .m_axi_awburst (awburst),
        .m_axi_awvalid (awvalid),
        .m_axi_awready (awready),
        .m_axi_wdata   (wdata),
        .m_axi_wstrb   (wstrb),
        .m_axi_wlast   (wlast),
        .m_axi_wvalid  (wvalid),
        .m_axi_wready  (wready),
        .m_axi_bid     (bid),
        .m_axi_bresp   (bresp),
        .m_axi_bvalid  (bvalid),
        .m_axi_bready  (bready)
    );

    // Auto-toggle front buffer every ~2.1s (200 MHz / 2^28) to demonstrate tear-free VSYNC swap
    logic [28:0] swap_timer;
    always_ff @(posedge ui_clk or negedge mig_aresetn) begin
        if (!mig_aresetn) swap_timer <= 29'd0;
        else if (init_done) swap_timer <= swap_timer + 29'd1;
    end

    logic underrun_sticky;
    ddr_hdmi_scanout u_scanout (
        .ui_clk          (ui_clk),
        .ui_rst_n        (mig_aresetn),
        .scan_enable     (init_done),
        .front_fb_sel    (swap_timer[28]),
        .m_axi_arid      (arid),
        .m_axi_araddr    (araddr),
        .m_axi_arlen     (arlen),
        .m_axi_arsize    (arsize),
        .m_axi_arburst   (arburst),
        .m_axi_arvalid   (arvalid),
        .m_axi_arready   (arready),
        .m_axi_rid       (rid),
        .m_axi_rdata     (rdata),
        .m_axi_rresp     (rresp),
        .m_axi_rlast     (rlast),
        .m_axi_rvalid    (rvalid),
        .m_axi_rready    (rready),
        .pix_clk         (pix_clk),
        .pix_rst_n       (pix_rst_n),
        .hdmi_hsync      (hdmi_hsync),
        .hdmi_vsync      (hdmi_vsync),
        .hdmi_de         (hdmi_de),
        .hdmi_rgb888     (hdmi_d),
        .underrun_sticky (underrun_sticky)
    );

    // Heartbeat LED (~1.1 Hz in pix_clk)
    logic [25:0] hb_cnt;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) hb_cnt <= 26'd0;
        else            hb_cnt <= hb_cnt + 26'd1;
    end

    assign led = {calib_done, underrun_sticky, init_done, hb_cnt[25]};

endmodule
