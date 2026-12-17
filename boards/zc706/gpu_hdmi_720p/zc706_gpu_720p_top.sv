// OpenRaster3D - Xilinx ZC706 Phase 2 Step 2.4: Full Native 720p60 Real-Time 3D GPU Top
//
// Integrates:
//   - Board-agnostic OpenRaster3D gpu_top (1280x720, 92.8125 MHz)
//   - Autonomous 32-frame rotating 3D cube BRAM command feeder
//   - GPU <-> MIG 512-bit AXI4 bridge with strict-priority HDMI scanout arbiter
//   - Proven ZC706 MIG 7-Series PL DDR3 (1 GB, 200 MHz ui_clk)
//   - ADV7511 720p60 (74.250 MHz) tear-free double-buffered HDMI output
//
// LEDs: [3]=calib_done, [2]=underrun_sticky (must stay OFF), [1]=scan_enable, [0]=heartbeat
module zc706_gpu_720p_top (
    input  logic        sysclk_p,
    input  logic        sysclk_n,
    input  logic        cpu_reset,

    // PL DDR3 SODIMM pins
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

    // ADV7511 24-bit RGB 4:4:4 HDMI video bus
    output logic        hdmi_clk,
    output logic        hdmi_hsync,
    output logic        hdmi_vsync,
    output logic        hdmi_de,
    output logic [23:0] hdmi_d,

    output logic [3:0]  led
);

    // =========================================================================
    // 1. Clocks: 200 MHz SYSCLK -> pix_clk (74.250 MHz) & gpu_clk (92.8125 MHz)
    // =========================================================================
    logic sysclk_ibuf, sysclk_bufg;
    IBUFDS u_ibufds_sysclk (.I(sysclk_p), .IB(sysclk_n), .O(sysclk_ibuf));
    BUFG   u_bufg_sysclk   (.I(sysclk_ibuf), .O(sysclk_bufg));

    logic mmcm_fb, mmcm_clk0, mmcm_clk1, pix_clk, gpu_clk, mmcm_locked;
    MMCME2_BASE #(
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (5.000),
        .DIVCLK_DIVIDE    (10),
        .CLKFBOUT_MULT_F  (37.125),  // 742.5 MHz VCO
        .CLKOUT0_DIVIDE_F (10.000),  // 74.250 MHz HDMI pixel clock
        .CLKOUT1_DIVIDE   (8),       // 92.8125 MHz OpenRaster3D GPU core clock
        .STARTUP_WAIT     ("FALSE")
    ) u_mmcm_pix (
        .CLKIN1   (sysclk_bufg),
        .CLKFBIN  (mmcm_fb),
        .CLKFBOUT (mmcm_fb),
        .CLKOUT0  (mmcm_clk0),
        .CLKOUT1  (mmcm_clk1),
        .LOCKED   (mmcm_locked),
        .PWRDWN   (1'b0),
        .RST      (cpu_reset)
    );
    BUFG u_bufg_pix (.I(mmcm_clk0), .O(pix_clk));
    BUFG u_bufg_gpu (.I(mmcm_clk1), .O(gpu_clk));

    logic [2:0] pix_rst_sync, gpu_rst_sync;
    always_ff @(posedge pix_clk or negedge mmcm_locked) begin
        if (!mmcm_locked) pix_rst_sync <= 3'b000;
        else              pix_rst_sync <= {pix_rst_sync[1:0], 1'b1};
    end
    always_ff @(posedge gpu_clk or negedge mmcm_locked) begin
        if (!mmcm_locked) gpu_rst_sync <= 3'b000;
        else              gpu_rst_sync <= {gpu_rst_sync[1:0], 1'b1};
    end
    wire pix_rst_n = pix_rst_sync[2];
    wire gpu_rst_n = gpu_rst_sync[2];

    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) u_oddr_hdmi_clk (
        .Q(hdmi_clk), .C(pix_clk), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0)
    );

    // =========================================================================
    // 2. Proven ZC706 MIG 7-Series PL DDR3 (512-bit AXI4 @ 200 MHz ui_clk)
    // =========================================================================
    wire  ui_clk, ui_rst, calib_done, mig_mmcm_locked;
    logic mig_aresetn;
    always_ff @(posedge ui_clk) mig_aresetn <= ~ui_rst;

    logic [5:0]   awid, bid, arid, rid;
    logic [29:0]  awaddr, araddr;
    logic [7:0]   awlen, arlen;
    logic [2:0]   awsize, arsize;
    logic [1:0]   awburst, arburst, bresp, rresp;
    logic         awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    logic         arvalid, arready, rlast, rvalid, rready;
    logic [511:0] wdata, rdata;
    logic [63:0]  wstrb;

    mig_ddr3 u_mig (
        .ddr3_addr(ddr3_addr), .ddr3_ba(ddr3_ba), .ddr3_cas_n(ddr3_cas_n),
        .ddr3_ck_n(ddr3_ck_n), .ddr3_ck_p(ddr3_ck_p), .ddr3_cke(ddr3_cke),
        .ddr3_ras_n(ddr3_ras_n), .ddr3_reset_n(ddr3_reset_n), .ddr3_we_n(ddr3_we_n),
        .ddr3_dq(ddr3_dq), .ddr3_dqs_n(ddr3_dqs_n), .ddr3_dqs_p(ddr3_dqs_p),
        .ddr3_cs_n(ddr3_cs_n), .ddr3_dm(ddr3_dm), .ddr3_odt(ddr3_odt),
        .init_calib_complete(calib_done),
        .ui_clk(ui_clk), .ui_clk_sync_rst(ui_rst), .mmcm_locked(mig_mmcm_locked), .aresetn(mig_aresetn),
        .app_sr_req(1'b0), .app_ref_req(1'b0), .app_zq_req(1'b0),
        .app_sr_active(), .app_ref_ack(), .app_zq_ack(),
        .s_axi_awid(awid), .s_axi_awaddr(awaddr), .s_axi_awlen(awlen), .s_axi_awsize(awsize), .s_axi_awburst(awburst),
        .s_axi_awlock(1'b0), .s_axi_awcache(4'b0011), .s_axi_awprot(3'b000), .s_axi_awqos(4'd0),
        .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wlast(wlast), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bid(bid), .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_arid(arid), .s_axi_araddr(araddr), .s_axi_arlen(arlen), .s_axi_arsize(arsize), .s_axi_arburst(arburst),
        .s_axi_arlock(1'b0), .s_axi_arcache(4'b0011), .s_axi_arprot(3'b000), .s_axi_arqos(4'd0),
        .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rid(rid), .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .sys_clk_i(sysclk_bufg),
        .sys_rst(cpu_reset)
    );

    // =========================================================================
    // 3. Autonomous 32-Frame 720p Cube Feeder + Board-Agnostic gpu_top (1280x720)
    // =========================================================================
    logic [2:0] calib_gpu_sync;
    always_ff @(posedge gpu_clk or negedge gpu_rst_n) begin
        if (!gpu_rst_n) calib_gpu_sync <= 3'b000;
        else            calib_gpu_sync <= {calib_gpu_sync[1:0], calib_done};
    end

    logic        cmd_valid, cmd_ready;
    logic [31:0] cmd_data;

    gpu_demo_feeder #(.ROM_WORDS(3936)) u_feeder (
        .clk       (gpu_clk),
        .rst_n     (gpu_rst_n),
        .enable    (calib_gpu_sync[2]),
        .cmd_valid (cmd_valid),
        .cmd_ready (cmd_ready),
        .cmd_data  (cmd_data)
    );

    logic        clear_fb_valid, clear_fb_ready, clear_zb_valid, clear_zb_ready, swap_valid, swap_ready;
    logic [15:0] clear_fb_color, clear_zb_val;
    logic        gpu_mem_req, gpu_mem_ready, gpu_zb_we, gpu_fb_we;
    logic [31:0] gpu_mem_addr;
    logic [15:0] gpu_zb_rdata, gpu_fb_rdata, gpu_zb_wdata, gpu_fb_wdata;

    gpu_top #(
        .SCREEN_W (1280),
        .SCREEN_H (720)
    ) u_gpu (
        .clk                (gpu_clk),
        .rst_n              (gpu_rst_n),
        .cfg_bug_no_topleft (1'b0),
        .cfg_trace_en       (1'b0),
        .cfg_trace_x        (16'd0),
        .cfg_trace_y        (16'd0),
        .cmd_valid          (cmd_valid),
        .cmd_ready          (cmd_ready),
        .cmd_data           (cmd_data),
        .clear_fb_valid     (clear_fb_valid),
        .clear_fb_ready     (clear_fb_ready),
        .clear_fb_color     (clear_fb_color),
        .clear_zb_valid     (clear_zb_valid),
        .clear_zb_ready     (clear_zb_ready),
        .clear_zb_val       (clear_zb_val),
        .swap_valid         (swap_valid),
        .swap_ready         (swap_ready),
        .mem_req            (gpu_mem_req),
        .mem_ready          (gpu_mem_ready),
        .mem_addr           (gpu_mem_addr),
        .zb_rdata           (gpu_zb_rdata),
        .fb_rdata           (gpu_fb_rdata),
        .cov_inc_en         (),
        .zb_we              (gpu_zb_we),
        .zb_wdata           (gpu_zb_wdata),
        .fb_we              (gpu_fb_we),
        .fb_wdata           (gpu_fb_wdata),
        .trace_valid        (),
        .trace_tri_id       (),
        .trace_area2        (),
        .trace_e0           (),
        .trace_e1           (),
        .trace_e2           (),
        .trace_tl_mask      (),
        .trace_covered      (),
        .trace_z_old        (),
        .trace_z_new        (),
        .trace_z_pass       (),
        .trace_rgb565       (),
        .trace_cycle        (),
        .pipe_idle          (),
        .err_invalid_op     (),
        .cycle_cnt          ()
    );

    // =========================================================================
    // 4. GPU <-> MIG Bridge & High-Priority 720p60 HDMI Scanout
    // =========================================================================
    logic         scan_enable, front_fb_sel, underrun_sticky;
    logic [5:0]   scan_arid, scan_rid;
    logic [29:0]  scan_araddr;
    logic [7:0]   scan_arlen;
    logic [2:0]   scan_arsize;
    logic [1:0]   scan_arburst, scan_rresp;
    logic         scan_arvalid, scan_arready, scan_rlast, scan_rvalid, scan_rready;
    logic [511:0] scan_rdata;

    gpu_ddr_bridge #(
        .FB0_BASE     (30'h0000_0000),
        .FB1_BASE     (30'h0020_0000),
        .ZB_BASE      (30'h0040_0000),
        .BEATS_PER_LN (40),
        .NUM_LINES    (720)
    ) u_bridge (
        .gpu_clk        (gpu_clk),
        .gpu_rst_n      (gpu_rst_n),
        .clear_fb_valid (clear_fb_valid),
        .clear_fb_ready (clear_fb_ready),
        .clear_fb_color (clear_fb_color),
        .clear_zb_valid (clear_zb_valid),
        .clear_zb_ready (clear_zb_ready),
        .clear_zb_val   (clear_zb_val),
        .swap_valid     (swap_valid),
        .swap_ready     (swap_ready),
        .gpu_mem_req    (gpu_mem_req),
        .gpu_mem_ready  (gpu_mem_ready),
        .gpu_mem_addr   (gpu_mem_addr),
        .gpu_zb_rdata   (gpu_zb_rdata),
        .gpu_fb_rdata   (gpu_fb_rdata),
        .gpu_zb_we      (gpu_zb_we),
        .gpu_zb_wdata   (gpu_zb_wdata),
        .gpu_fb_we      (gpu_fb_we),
        .gpu_fb_wdata   (gpu_fb_wdata),
        .ui_clk         (ui_clk),
        .ui_rst_n       (mig_aresetn),
        .calib_done     (calib_done),
        .scan_enable    (scan_enable),
        .front_fb_sel   (front_fb_sel),
        .hdmi_vsync_ui  (hdmi_vsync),
        .scan_arid      (scan_arid),
        .scan_araddr    (scan_araddr),
        .scan_arlen     (scan_arlen),
        .scan_arsize    (scan_arsize),
        .scan_arburst   (scan_arburst),
        .scan_arvalid   (scan_arvalid),
        .scan_arready   (scan_arready),
        .scan_rid       (scan_rid),
        .scan_rdata     (scan_rdata),
        .scan_rresp     (scan_rresp),
        .scan_rlast     (scan_rlast),
        .scan_rvalid    (scan_rvalid),
        .scan_rready    (scan_rready),
        .m_axi_awid     (awid),
        .m_axi_awaddr   (awaddr),
        .m_axi_awlen    (awlen),
        .m_axi_awsize   (awsize),
        .m_axi_awburst  (awburst),
        .m_axi_awvalid  (awvalid),
        .m_axi_awready  (awready),
        .m_axi_wdata    (wdata),
        .m_axi_wstrb    (wstrb),
        .m_axi_wlast    (wlast),
        .m_axi_wvalid   (wvalid),
        .m_axi_wready   (wready),
        .m_axi_bid      (bid),
        .m_axi_bresp    (bresp),
        .m_axi_bvalid   (bvalid),
        .m_axi_bready   (bready),
        .m_axi_arid     (arid),
        .m_axi_araddr   (araddr),
        .m_axi_arlen    (arlen),
        .m_axi_arsize   (arsize),
        .m_axi_arburst  (arburst),
        .m_axi_arvalid  (arvalid),
        .m_axi_arready  (arready),
        .m_axi_rid      (rid),
        .m_axi_rdata    (rdata),
        .m_axi_rresp    (rresp),
        .m_axi_rlast    (rlast),
        .m_axi_rvalid   (rvalid),
        .m_axi_rready   (rready)
    );

    ddr_hdmi_scanout #(
        .FB0_BASE     (30'h0000_0000),
        .FB1_BASE     (30'h0020_0000),
        .STRIDE_BYTES (2560),
        .BEATS_PER_LN (40),
        .NUM_LINES    (720)
    ) u_scanout (
        .ui_clk          (ui_clk),
        .ui_rst_n        (mig_aresetn),
        .scan_enable     (scan_enable),
        .front_fb_sel    (front_fb_sel),
        .m_axi_arid      (scan_arid),
        .m_axi_araddr    (scan_araddr),
        .m_axi_arlen     (scan_arlen),
        .m_axi_arsize    (scan_arsize),
        .m_axi_arburst   (scan_arburst),
        .m_axi_arvalid   (scan_arvalid),
        .m_axi_arready   (scan_arready),
        .m_axi_rid       (scan_rid),
        .m_axi_rdata     (scan_rdata),
        .m_axi_rresp     (scan_rresp),
        .m_axi_rlast     (scan_rlast),
        .m_axi_rvalid    (scan_rvalid),
        .m_axi_rready    (scan_rready),
        .pix_clk         (pix_clk),
        .pix_rst_n       (pix_rst_n),
        .hdmi_hsync      (hdmi_hsync),
        .hdmi_vsync      (hdmi_vsync),
        .hdmi_de         (hdmi_de),
        .hdmi_rgb888     (hdmi_d),
        .underrun_sticky (underrun_sticky)
    );

    logic [25:0] hb_cnt;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) hb_cnt <= 26'd0;
        else            hb_cnt <= hb_cnt + 26'd1;
    end

    assign led = {calib_done, underrun_sticky, scan_enable, hb_cnt[25]};

endmodule
