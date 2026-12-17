// OpenRaster3D - PL DDR3 -> ADV7511 720p60 Asynchronous Scanout Engine (Step 2.2 / 2.3)
//
// - ui_clk (200 MHz): Reads 720 lines x 40 beats (512-bit = 32 RGB565 pixels/beat)
//   from active front_fb_base into xpm_fifo_async (512 -> 64 bit, 8:1 ratio, 128 write depth = 4096 px).
// - pix_clk (74.250 MHz): Pops 64-bit word every 4 active pixels, shifts out RGB565 -> RGB888.
// - VSYNC double-buffer handoff: samples front_fb_sel at VSYNC rising edge.
// - Monitors sticky FIFO underrun for hardware verification.
module ddr_hdmi_scanout #(
    parameter logic [29:0] FB0_BASE     = 30'h0000_0000,
    parameter logic [29:0] FB1_BASE     = 30'h002D_0000,
    parameter int          STRIDE_BYTES = 4096,
    parameter int          BEATS_PER_LN = 40,
    parameter int          NUM_LINES    = 720
) (
    // DDR3 UI clock domain (200 MHz)
    input  logic         ui_clk,
    input  logic         ui_rst_n,
    input  logic         scan_enable,
    input  logic         front_fb_sel,   // Sampled tear-free at each VSYNC

    // 512-bit AXI4 Read Master -> MIG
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
    output logic         m_axi_rready,

    // HDMI pixel clock domain (74.250 MHz)
    input  logic         pix_clk,
    input  logic         pix_rst_n,
    output logic         hdmi_hsync,
    output logic         hdmi_vsync,
    output logic         hdmi_de,
    output logic [23:0]  hdmi_rgb888,
    output logic         underrun_sticky
);

    // =========================================================================
    // 1. CEA-861 720p60 Timing Generator (pix_clk = 74.250 MHz)
    // =========================================================================
    localparam int H_ACTIVE = 1280;
    localparam int H_FP     = 110;
    localparam int H_SYNC   = 40;
    localparam int H_BP     = 220;
    localparam int H_TOTAL  = 1650;

    localparam int V_ACTIVE = 720;
    localparam int V_FP     = 5;
    localparam int V_SYNC   = 5;
    localparam int V_BP     = 20;
    localparam int V_TOTAL  = 750;

    logic [11:0] h_cnt, v_cnt;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            h_cnt <= 12'd0;
            v_cnt <= 12'd0;
        end else begin
            if (h_cnt == 12'(H_TOTAL - 1)) begin
                h_cnt <= 12'd0;
                v_cnt <= (v_cnt == 12'(V_TOTAL - 1)) ? 12'd0 : (v_cnt + 12'd1);
            end else begin
                h_cnt <= h_cnt + 12'd1;
            end
        end
    end

    wire de_c    = (h_cnt < H_ACTIVE) && (v_cnt < V_ACTIVE);
    wire hsync_c = (h_cnt >= (H_ACTIVE + H_FP)) && (h_cnt < (H_ACTIVE + H_FP + H_SYNC));
    wire vsync_c = (v_cnt >= (V_ACTIVE + V_FP)) && (v_cnt < (V_ACTIVE + V_FP + V_SYNC));

    // Synchronize scan_enable into pix_clk and arm only on VSYNC rising edge
    logic [2:0] en_pix_sync;
    logic       pix_active;
    logic       vsync_d1;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            en_pix_sync <= 3'b000;
            vsync_d1    <= 1'b0;
            pix_active  <= 1'b0;
        end else begin
            en_pix_sync <= {en_pix_sync[1:0], scan_enable};
            vsync_d1    <= vsync_c;
            if (vsync_c && !vsync_d1) begin
                pix_active <= en_pix_sync[2];
            end
        end
    end

    // Toggle a bit on VSYNC rising edge to notify ui_clk to start prefetching next frame
    logic vsync_tog_pix;
    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n)
            vsync_tog_pix <= 1'b0;
        else if (vsync_c && !vsync_d1)
            vsync_tog_pix <= ~vsync_tog_pix;
    end

    // =========================================================================
    // 2. Async FIFO (512-bit write @ ui_clk -> 64-bit read @ pix_clk, 8:1)
    //    128 x 512b = 4096 pixels (~3.2 full 720p scanlines)
    // =========================================================================
    logic        fifo_wr_en, fifo_full, fifo_wr_rst_busy;
    logic [7:0]  fifo_wr_count;
    logic        fifo_rd_en, fifo_empty, fifo_rd_rst_busy;
    logic [63:0] fifo_dout;
    logic        fifo_rst_ui;

    xpm_fifo_async #(
        .CDC_SYNC_STAGES     (2),
        .DOUT_RESET_VALUE    ("0"),
        .ECC_MODE            ("no_ecc"),
        .FIFO_MEMORY_TYPE    ("block"),
        .FIFO_READ_LATENCY   (0),
        .FIFO_WRITE_DEPTH    (128),
        .FULL_RESET_VALUE    (0),
        .PROG_EMPTY_THRESH   (10),
        .PROG_FULL_THRESH    (96),
        .RD_DATA_COUNT_WIDTH (11),
        .READ_DATA_WIDTH     (64),
        .READ_MODE           ("fwft"),
        .RELATED_CLOCKS      (0),
        .USE_ADV_FEATURES    ("0404"), // wr_data_count + rd_data_count
        .WAKEUP_TIME         (0),
        .WRITE_DATA_WIDTH    (512),
        .WR_DATA_COUNT_WIDTH (8)
    ) u_scan_fifo (
        .rst           (fifo_rst_ui),
        .wr_clk        (ui_clk),
        .wr_en         (fifo_wr_en),
        .din           (m_axi_rdata),
        .full          (fifo_full),
        .wr_data_count (fifo_wr_count),
        .wr_rst_busy   (fifo_wr_rst_busy),
        .rd_clk        (pix_clk),
        .rd_en         (fifo_rd_en),
        .dout          (fifo_dout),
        .empty         (fifo_empty),
        .rd_rst_busy   (fifo_rd_rst_busy),
        .sleep         (1'b0),
        .injectsbiterr (1'b0),
        .injectdbiterr (1'b0),
        .prog_full     (),
        .overflow      (),
        .almost_full   (),
        .wr_ack        (),
        .prog_empty    (),
        .underflow     (),
        .almost_empty  (),
        .data_valid    (),
        .rd_data_count (),
        .sbiterr       (),
        .dbiterr       ()
    );

    // =========================================================================
    // 3. AXI4 Read DMA FSM (ui_clk = 200 MHz)
    // =========================================================================
    logic [2:0] vsync_tog_ui;
    logic [2:0] fb_sel_ui;
    always_ff @(posedge ui_clk or negedge ui_rst_n) begin
        if (!ui_rst_n) begin
            vsync_tog_ui <= 3'b000;
            fb_sel_ui    <= 3'b000;
        end else begin
            vsync_tog_ui <= {vsync_tog_ui[1:0], vsync_tog_pix};
            fb_sel_ui    <= {fb_sel_ui[1:0], front_fb_sel};
        end
    end
    wire frame_start_ui = vsync_tog_ui[2] ^ vsync_tog_ui[1];

    typedef enum logic [2:0] {
        RD_IDLE,
        RD_WAIT_FIFO,
        RD_AR,
        RD_R
    } rd_state_t;

    rd_state_t   rd_state;
    logic [29:0] cur_araddr;
    logic [9:0]  rd_line;

    assign fifo_rst_ui   = !ui_rst_n;
    assign m_axi_arid    = 6'd1;
    assign m_axi_arlen   = 8'(BEATS_PER_LN - 1);
    assign m_axi_arsize  = 3'b110; // 64 bytes/beat
    assign m_axi_arburst = 2'b01;  // INCR
    assign m_axi_araddr  = cur_araddr;
    assign m_axi_arvalid = (rd_state == RD_AR);

    assign m_axi_rready  = (rd_state == RD_R) && !fifo_full && !fifo_wr_rst_busy;
    assign fifo_wr_en    = (rd_state == RD_R) && m_axi_rvalid && m_axi_rready;

    always_ff @(posedge ui_clk or negedge ui_rst_n) begin
        if (!ui_rst_n) begin
            rd_state   <= RD_IDLE;
            cur_araddr <= FB0_BASE;
            rd_line    <= 10'd0;
        end else begin
            case (rd_state)
                RD_IDLE: begin
                    if (scan_enable && frame_start_ui) begin
                        cur_araddr <= fb_sel_ui[2] ? FB1_BASE : FB0_BASE;
                        rd_line    <= 10'd0;
                        rd_state   <= RD_WAIT_FIFO;
                    end
                end
                RD_WAIT_FIFO: begin
                    // Wait until FIFO has space for a full 40-beat scanline
                    if (!fifo_wr_rst_busy && (fifo_wr_count < 8'd80)) begin
                        rd_state <= RD_AR;
                    end
                end
                RD_AR: begin
                    if (m_axi_arready) begin
                        rd_state <= RD_R;
                    end
                end
                RD_R: begin
                    if (m_axi_rvalid && m_axi_rready && m_axi_rlast) begin
                        if (rd_line == 10'(NUM_LINES - 1)) begin
                            rd_state <= RD_IDLE;
                        end else begin
                            rd_line    <= rd_line + 10'd1;
                            cur_araddr <= cur_araddr + 30'(STRIDE_BYTES);
                            rd_state   <= RD_WAIT_FIFO;
                        end
                    end
                end
                default: rd_state <= RD_IDLE;
            endcase
        end
    end

    // =========================================================================
    // 4. 64-bit -> 4 x RGB565 Pixel Unpacker & RGB565 -> RGB888 Expander (pix_clk)
    // =========================================================================
    logic [63:0] pix_word_reg;
    wire  [1:0]  sub_idx = h_cnt[1:0];

    // Pop a fresh 64-bit word on pixel 0 of every 4-pixel group
    assign fifo_rd_en = pix_active && de_c && (sub_idx == 2'd0) && !fifo_empty && !fifo_rd_rst_busy;

    logic [15:0] cur_rgb565;
    always_comb begin
        if (!pix_active || !de_c) begin
            cur_rgb565 = 16'h0000;
        end else begin
            case (sub_idx)
                2'd0: cur_rgb565 = fifo_dout[15:0];
                2'd1: cur_rgb565 = pix_word_reg[31:16];
                2'd2: cur_rgb565 = pix_word_reg[47:32];
                2'd3: cur_rgb565 = pix_word_reg[63:48];
            endcase
        end
    end

    // Expand RGB565 -> 24-bit RGB888 (replicate top bits into LSBs)
    wire [7:0] exp_r = {cur_rgb565[15:11], cur_rgb565[15:13]};
    wire [7:0] exp_g = {cur_rgb565[10:5],  cur_rgb565[10:9]};
    wire [7:0] exp_b = {cur_rgb565[4:0],   cur_rgb565[4:2]};

    always_ff @(posedge pix_clk or negedge pix_rst_n) begin
        if (!pix_rst_n) begin
            pix_word_reg    <= 64'd0;
            hdmi_hsync      <= 1'b0;
            hdmi_vsync      <= 1'b0;
            hdmi_de         <= 1'b0;
            hdmi_rgb888     <= 24'd0;
            underrun_sticky <= 1'b0;
        end else begin
            if (pix_active && de_c && (sub_idx == 2'd0)) begin
                pix_word_reg <= fifo_dout;
                if (fifo_empty) begin
                    underrun_sticky <= 1'b1;
                end
            end
            hdmi_hsync  <= hsync_c;
            hdmi_vsync  <= vsync_c;
            hdmi_de     <= de_c;
            hdmi_rgb888 <= de_c ? {exp_r, exp_g, exp_b} : 24'd0;
        end
    end

endmodule
