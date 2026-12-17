// OpenRaster3D - GPU (92.8 MHz) <-> MIG PL-DDR3 (200 MHz) Bridge + Read Arbiter (Step 2.4)
//
// Tightly packed 720p memory map (stride = 2560 B = 40 x 64B beats; plane = 1,843,200 B):
//   FB0 = 0x0000_0000
//   FB1 = 0x0020_0000
//   ZB  = 0x0040_0000
//
// Read arbitration: HDMI scanout has STRICT priority over GPU Z-reads (zero underruns!).
// Write channel: owned exclusively by GPU (512-bit 40-beat burst CLEAR + single-pixel Z/FB writes).
module gpu_ddr_bridge #(
    parameter logic [29:0] FB0_BASE     = 30'h0000_0000,
    parameter logic [29:0] FB1_BASE     = 30'h0020_0000,
    parameter logic [29:0] ZB_BASE      = 30'h0040_0000,
    parameter int          BEATS_PER_LN = 40,
    parameter int          NUM_LINES    = 720
) (
    // GPU clock domain (92.8125 MHz)
    input  logic         gpu_clk,
    input  logic         gpu_rst_n,

    input  logic         clear_fb_valid,
    output logic         clear_fb_ready,
    input  logic [15:0]  clear_fb_color,

    input  logic         clear_zb_valid,
    output logic         clear_zb_ready,
    input  logic [15:0]  clear_zb_val,

    input  logic         swap_valid,
    output logic         swap_ready,

    input  logic         gpu_mem_req,
    output logic         gpu_mem_ready,
    input  logic [31:0]  gpu_mem_addr,
    output logic [15:0]  gpu_zb_rdata,
    output logic [15:0]  gpu_fb_rdata,
    input  logic         gpu_zb_we,
    input  logic [15:0]  gpu_zb_wdata,
    input  logic         gpu_fb_we,
    input  logic [15:0]  gpu_fb_wdata,

    // MIG UI clock domain (200 MHz)
    input  logic         ui_clk,
    input  logic         ui_rst_n,
    input  logic         calib_done,
    output logic         scan_enable,
    output logic         front_fb_sel,
    input  logic         hdmi_vsync_ui,   // VSYNC level synchronized or raw from pix_clk

    // High-priority HDMI scanout AXI4 Read Slave (from ddr_hdmi_scanout, ui_clk)
    input  logic [5:0]   scan_arid,
    input  logic [29:0]  scan_araddr,
    input  logic [7:0]   scan_arlen,
    input  logic [2:0]   scan_arsize,
    input  logic [1:0]   scan_arburst,
    input  logic         scan_arvalid,
    output logic         scan_arready,
    output logic [5:0]   scan_rid,
    output logic [511:0] scan_rdata,
    output logic [1:0]   scan_rresp,
    output logic         scan_rlast,
    output logic         scan_rvalid,
    input  logic         scan_rready,

    // Combined 512-bit AXI4 Master -> MIG (ui_clk)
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
    output logic         m_axi_bready,

    output logic [5:0]   m_axi_arid,
    output logic [29:0]  m_axi_araddr,
    output logic [7:0]   m_axi_arlen,
    output logic [2:0]   m_axi_arsize,
    output logic [1:0]   m_axi_arburst,
    output logic         m_axi_arvalid,
    input  logic         m_axi_arready,

    input  logic [5:0]   m_axi_rid,
    input  logic [511:0] m_axi_rdata,
    input  logic [1:0]   m_axi_rresp,
    input  logic         m_axi_rlast,
    input  logic         m_axi_rvalid,
    output logic         m_axi_rready
);

    // =========================================================================
    // 1. GPU-Domain Request FSM (gpu_clk) <-> UI-Domain Worker (ui_clk)
    //    Uses clean 2-phase toggle handshake (req_tog / ack_tog)
    // =========================================================================
    localparam logic [2:0] OP_NONE     = 3'd0;
    localparam logic [2:0] OP_ZREAD    = 3'd1;
    localparam logic [2:0] OP_PWRITE   = 3'd2;
    localparam logic [2:0] OP_CLEAR_FB = 3'd3;
    localparam logic [2:0] OP_CLEAR_ZB = 3'd4;
    localparam logic [2:0] OP_SWAP     = 3'd5;

    typedef enum logic [2:0] {
        G_IDLE,
        G_WAIT_ZREAD,
        G_COMMIT_PULSE,
        G_WAIT_OP
    } g_state_t;

    g_state_t     g_state;
    logic         req_tog_gpu;
    logic [2:0]   req_op_gpu;
    logic [31:0]  req_addr_gpu;
    logic [15:0]  req_zb_val_gpu;
    logic [15:0]  req_fb_val_gpu;

    logic         ack_tog_ui;
    logic [15:0]  ack_zdata_ui;

    // Synchronize ack_tog_ui -> gpu_clk
    logic [2:0]   ack_sync_gpu;
    always_ff @(posedge gpu_clk or negedge gpu_rst_n) begin
        if (!gpu_rst_n) ack_sync_gpu <= 3'b000;
        else            ack_sync_gpu <= {ack_sync_gpu[1:0], ack_tog_ui};
    end
    wire ui_done_gpu = (ack_sync_gpu[2] == req_tog_gpu);

    assign gpu_fb_rdata   = 16'd0;
    assign gpu_mem_ready  = (g_state == G_COMMIT_PULSE) || ((g_state == G_IDLE) && !gpu_mem_req);
    assign clear_fb_ready = (g_state == G_WAIT_OP) && (req_op_gpu == OP_CLEAR_FB) && ui_done_gpu;
    assign clear_zb_ready = (g_state == G_WAIT_OP) && (req_op_gpu == OP_CLEAR_ZB) && ui_done_gpu;
    assign swap_ready     = (g_state == G_WAIT_OP) && (req_op_gpu == OP_SWAP)     && ui_done_gpu;

    always_ff @(posedge gpu_clk or negedge gpu_rst_n) begin
        if (!gpu_rst_n) begin
            g_state        <= G_IDLE;
            req_tog_gpu    <= 1'b0;
            req_op_gpu     <= OP_NONE;
            req_addr_gpu   <= 32'd0;
            req_zb_val_gpu <= 16'd0;
            req_fb_val_gpu <= 16'd0;
            gpu_zb_rdata   <= 16'hFFFF;
        end else begin
            case (g_state)
                G_IDLE: begin
                    if (ui_done_gpu) begin
                        if (gpu_mem_req) begin
                            req_op_gpu   <= OP_ZREAD;
                            req_addr_gpu <= gpu_mem_addr;
                            req_tog_gpu  <= ~req_tog_gpu;
                            g_state      <= G_WAIT_ZREAD;
                        end else if (clear_fb_valid) begin
                            req_op_gpu     <= OP_CLEAR_FB;
                            req_fb_val_gpu <= clear_fb_color;
                            req_tog_gpu    <= ~req_tog_gpu;
                            g_state        <= G_WAIT_OP;
                        end else if (clear_zb_valid) begin
                            req_op_gpu     <= OP_CLEAR_ZB;
                            req_zb_val_gpu <= clear_zb_val;
                            req_tog_gpu    <= ~req_tog_gpu;
                            g_state        <= G_WAIT_OP;
                        end else if (swap_valid) begin
                            req_op_gpu  <= OP_SWAP;
                            req_tog_gpu <= ~req_tog_gpu;
                            g_state     <= G_WAIT_OP;
                        end
                    end
                end

                G_WAIT_ZREAD: begin
                    if (ui_done_gpu) begin
                        gpu_zb_rdata <= ack_zdata_ui;
                        g_state      <= G_COMMIT_PULSE;
                    end
                end

                G_COMMIT_PULSE: begin
                    // gpu_mem_ready == 1 this cycle: latch conditional Z/FB writes from zbuffer_unit
                    if (gpu_zb_we || gpu_fb_we) begin
                        req_op_gpu     <= OP_PWRITE;
                        req_addr_gpu   <= gpu_mem_addr;
                        req_zb_val_gpu <= gpu_zb_wdata;
                        req_fb_val_gpu <= gpu_fb_wdata;
                        req_tog_gpu    <= ~req_tog_gpu;
                    end
                    g_state <= G_IDLE;
                end

                G_WAIT_OP: begin
                    if (ui_done_gpu) begin
                        g_state <= G_IDLE;
                    end
                end

                default: g_state <= G_IDLE;
            endcase
        end
    end

    // =========================================================================
    // 2. UI-Domain Worker FSM (ui_clk = 200 MHz)
    // =========================================================================
    logic [2:0] req_sync_ui;
    logic [2:0] vsync_sync_ui;
    always_ff @(posedge ui_clk or negedge ui_rst_n) begin
        if (!ui_rst_n) begin
            req_sync_ui   <= 3'b000;
            vsync_sync_ui <= 3'b000;
        end else begin
            req_sync_ui   <= {req_sync_ui[1:0], req_tog_gpu};
            vsync_sync_ui <= {vsync_sync_ui[1:0], hdmi_vsync_ui};
        end
    end
    wire new_req_ui    = (req_sync_ui[2] != ack_tog_ui);
    wire vsync_rise_ui = vsync_sync_ui[1] && !vsync_sync_ui[2];

    typedef enum logic [3:0] {
        U_IDLE,
        U_ZRD_AR,
        U_ZRD_R,
        U_PWR_Z_AW,
        U_PWR_Z_W,
        U_PWR_Z_B,
        U_PWR_F_AW,
        U_PWR_F_W,
        U_PWR_F_B,
        U_CLR_AW,
        U_CLR_W,
        U_CLR_B,
        U_SWAP_WAIT
    } u_state_t;

    u_state_t     u_state;
    logic [2:0]   u_op;
    logic [31:0]  u_addr;
    logic [15:0]  u_zb_val, u_fb_val;
    logic [9:0]   clr_line;
    logic [5:0]   clr_beat;
    logic [29:0]  clr_awaddr;
    logic         clr_is_zb;

    wire [29:0] back_fb_base = front_fb_sel ? FB0_BASE : FB1_BASE;
    wire [29:0] pix_word_off = {4'd0, u_addr[19:5], 6'd0};
    wire [4:0]  pix_lane     = u_addr[4:0];

    // Internal GPU AXI4 Read request (goes into strict-priority arbiter below)
    logic        gpu_arvalid, gpu_arready;
    logic [29:0] gpu_araddr;
    logic        gpu_rvalid, gpu_rready, gpu_rlast;
    logic [511:0] gpu_rdata;

    assign gpu_arvalid = (u_state == U_ZRD_AR);
    assign gpu_araddr  = ZB_BASE + pix_word_off;
    assign gpu_rready  = (u_state == U_ZRD_R);

    // AXI4 Write outputs -> MIG
    assign m_axi_awid    = 6'd0;
    assign m_axi_awsize  = 3'b110; // 64 B/beat
    assign m_axi_awburst = 2'b01;  // INCR

    always_comb begin
        m_axi_awvalid = 1'b0;
        m_axi_awaddr  = 30'd0;
        m_axi_awlen   = 8'd0;
        m_axi_wvalid  = 1'b0;
        m_axi_wlast   = 1'b1;
        m_axi_wdata   = 512'd0;
        m_axi_wstrb   = 64'd0;
        m_axi_bready  = 1'b0;

        case (u_state)
            U_PWR_Z_AW: begin
                m_axi_awvalid = 1'b1;
                m_axi_awaddr  = ZB_BASE + pix_word_off;
                m_axi_awlen   = 8'd0;
            end
            U_PWR_Z_W: begin
                m_axi_wvalid  = 1'b1;
                m_axi_wlast   = 1'b1;
                m_axi_wdata   = {32{u_zb_val}};
                m_axi_wstrb   = 64'h3 << {pix_lane, 1'b0};
            end
            U_PWR_Z_B: m_axi_bready = 1'b1;

            U_PWR_F_AW: begin
                m_axi_awvalid = 1'b1;
                m_axi_awaddr  = back_fb_base + pix_word_off;
                m_axi_awlen   = 8'd0;
            end
            U_PWR_F_W: begin
                m_axi_wvalid  = 1'b1;
                m_axi_wlast   = 1'b1;
                m_axi_wdata   = {32{u_fb_val}};
                m_axi_wstrb   = 64'h3 << {pix_lane, 1'b0};
            end
            U_PWR_F_B: m_axi_bready = 1'b1;

            U_CLR_AW: begin
                m_axi_awvalid = 1'b1;
                m_axi_awaddr  = clr_awaddr;
                m_axi_awlen   = 8'(BEATS_PER_LN - 1);
            end
            U_CLR_W: begin
                m_axi_wvalid  = 1'b1;
                m_axi_wlast   = (clr_beat == 6'(BEATS_PER_LN - 1));
                m_axi_wdata   = {32{clr_is_zb ? u_zb_val : u_fb_val}};
                m_axi_wstrb   = 64'hFFFF_FFFF_FFFF_FFFF;
            end
            U_CLR_B: m_axi_bready = 1'b1;

            default: ;
        endcase
    end

    always_ff @(posedge ui_clk or negedge ui_rst_n) begin
        if (!ui_rst_n) begin
            u_state      <= U_IDLE;
            ack_tog_ui   <= 1'b0;
            ack_zdata_ui <= 16'hFFFF;
            u_op         <= OP_NONE;
            u_addr       <= 32'd0;
            u_zb_val     <= 16'hFFFF;
            u_fb_val     <= 16'd0;
            clr_line     <= 10'd0;
            clr_beat     <= 6'd0;
            clr_awaddr   <= 30'd0;
            clr_is_zb    <= 1'b0;
            front_fb_sel <= 1'b0;
            scan_enable  <= 1'b0;
        end else begin
            case (u_state)
                U_IDLE: begin
                    if (calib_done && new_req_ui) begin
                        u_op     <= req_op_gpu;
                        u_addr   <= req_addr_gpu;
                        u_zb_val <= req_zb_val_gpu;
                        u_fb_val <= req_fb_val_gpu;
                        case (req_op_gpu)
                            OP_ZREAD:    u_state <= U_ZRD_AR;
                            OP_PWRITE:   u_state <= U_PWR_Z_AW;
                            OP_CLEAR_FB: begin clr_is_zb <= 1'b0; clr_line <= 10'd0; clr_awaddr <= back_fb_base; u_state <= U_CLR_AW; end
                            OP_CLEAR_ZB: begin clr_is_zb <= 1'b1; clr_line <= 10'd0; clr_awaddr <= ZB_BASE;      u_state <= U_CLR_AW; end
                            OP_SWAP:     begin
                                front_fb_sel <= ~front_fb_sel;
                                scan_enable  <= 1'b1;
                                u_state      <= U_SWAP_WAIT;
                            end
                            default:     ack_tog_ui <= req_sync_ui[2];
                        endcase
                    end
                end

                U_ZRD_AR: if (gpu_arready) u_state <= U_ZRD_R;
                U_ZRD_R: begin
                    if (gpu_rvalid) begin
                        ack_zdata_ui <= gpu_rdata[{pix_lane, 4'd0} +: 16];
                        ack_tog_ui   <= req_sync_ui[2];
                        u_state      <= U_IDLE;
                    end
                end

                U_PWR_Z_AW: if (m_axi_awready) u_state <= U_PWR_Z_W;
                U_PWR_Z_W:  if (m_axi_wready)  u_state <= U_PWR_Z_B;
                U_PWR_Z_B:  if (m_axi_bvalid)  u_state <= U_PWR_F_AW;

                U_PWR_F_AW: if (m_axi_awready) u_state <= U_PWR_F_W;
                U_PWR_F_W:  if (m_axi_wready)  u_state <= U_PWR_F_B;
                U_PWR_F_B: begin
                    if (m_axi_bvalid) begin
                        ack_tog_ui <= req_sync_ui[2];
                        u_state    <= U_IDLE;
                    end
                end

                U_CLR_AW: begin
                    if (m_axi_awready) begin
                        clr_beat <= 6'd0;
                        u_state  <= U_CLR_W;
                    end
                end
                U_CLR_W: begin
                    if (m_axi_wready) begin
                        if (m_axi_wlast) u_state <= U_CLR_B;
                        else             clr_beat <= clr_beat + 6'd1;
                    end
                end
                U_CLR_B: begin
                    if (m_axi_bvalid) begin
                        if (clr_line == 10'(NUM_LINES - 1)) begin
                            ack_tog_ui <= req_sync_ui[2];
                            u_state    <= U_IDLE;
                        end else begin
                            clr_line   <= clr_line + 10'd1;
                            clr_awaddr <= clr_awaddr + 30'd2560;
                            u_state    <= U_CLR_AW;
                        end
                    end
                end

                U_SWAP_WAIT: begin
                    // Wait for VSYNC so old front buffer is guaranteed released before next CLEAR_FB
                    if (vsync_rise_ui) begin
                        ack_tog_ui <= req_sync_ui[2];
                        u_state    <= U_IDLE;
                    end
                end

                default: u_state <= U_IDLE;
            endcase
        end
    end

    // =========================================================================
    // 3. Strict-Priority 2-to-1 AXI4 Read Arbiter (Scanout > GPU Z-Read)
    // =========================================================================
    typedef enum logic [1:0] {
        ARB_IDLE,
        ARB_SCAN,
        ARB_GPU
    } arb_t;

    arb_t arb_state;

    always_comb begin
        m_axi_arid    = 6'd0;
        m_axi_araddr  = 30'd0;
        m_axi_arlen   = 8'd0;
        m_axi_arsize  = 3'b110;
        m_axi_arburst = 2'b01;
        m_axi_arvalid = 1'b0;
        scan_arready  = 1'b0;
        gpu_arready   = 1'b0;

        if (arb_state == ARB_IDLE) begin
            if (scan_arvalid) begin
                m_axi_arid    = scan_arid;
                m_axi_araddr  = scan_araddr;
                m_axi_arlen   = scan_arlen;
                m_axi_arsize  = scan_arsize;
                m_axi_arburst = scan_arburst;
                m_axi_arvalid = 1'b1;
                scan_arready  = m_axi_arready;
            end else if (gpu_arvalid) begin
                m_axi_arid    = 6'd2;
                m_axi_araddr  = gpu_araddr;
                m_axi_arlen   = 8'd0;
                m_axi_arsize  = 3'b110;
                m_axi_arburst = 2'b01;
                m_axi_arvalid = 1'b1;
                gpu_arready   = m_axi_arready;
            end
        end
    end

    assign scan_rid     = m_axi_rid;
    assign scan_rdata   = m_axi_rdata;
    assign scan_rresp   = m_axi_rresp;
    assign scan_rlast   = m_axi_rlast;
    assign scan_rvalid  = (arb_state == ARB_SCAN) && m_axi_rvalid;

    assign gpu_rdata    = m_axi_rdata;
    assign gpu_rlast    = m_axi_rlast;
    assign gpu_rvalid   = (arb_state == ARB_GPU) && m_axi_rvalid;

    assign m_axi_rready = (arb_state == ARB_SCAN) ? scan_rready :
                          (arb_state == ARB_GPU)  ? gpu_rready  : 1'b0;

    always_ff @(posedge ui_clk or negedge ui_rst_n) begin
        if (!ui_rst_n) begin
            arb_state <= ARB_IDLE;
        end else begin
            case (arb_state)
                ARB_IDLE: begin
                    if (scan_arvalid && m_axi_arready)
                        arb_state <= ARB_SCAN;
                    else if (!scan_arvalid && gpu_arvalid && m_axi_arready)
                        arb_state <= ARB_GPU;
                end
                ARB_SCAN: begin
                    if (m_axi_rvalid && scan_rready && m_axi_rlast)
                        arb_state <= ARB_IDLE;
                end
                ARB_GPU: begin
                    if (m_axi_rvalid && gpu_rready && m_axi_rlast)
                        arb_state <= ARB_IDLE;
                end
                default: arb_state <= ARB_IDLE;
            endcase
        end
    end

endmodule
