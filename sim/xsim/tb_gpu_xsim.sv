`timescale 1ns/1ps

// OpenRaster3D - Vivado xsim Differential Verification Testbench
// Loads binary command stream (<PREFIX>.cmd.bin) and compares RTL raw outputs
// against Golden C++ raw buffers (<PREFIX>.fb.bin, .zb.bin, .cov.bin).
//
// Plusargs:
//   +PREFIX=build/cube        (default: build/split_ok)
//   +BACKPRESSURE=1           (enable pseudo-random mem_ready stalls)
//   +RTL_BUG_NO_TOPLEFT=1     (inject Top-Left fault into RTL)
//   +TRACE_X=32 +TRACE_Y=32   (optional single-pixel RTL trace)
module tb_gpu_xsim;

    localparam int SCREEN_W   = 64;
    localparam int SCREEN_H   = 64;
    localparam int NUM_PIXELS = SCREEN_W * SCREEN_H;
    localparam int MAX_WORDS  = 16384;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic        rst_n;
    logic        cfg_bug_no_topleft;
    logic        cfg_trace_en;
    logic [15:0] cfg_trace_x, cfg_trace_y;

    logic        cmd_valid, cmd_ready;
    logic [31:0] cmd_data;

    logic        clear_fb_valid, clear_fb_ready;
    logic [15:0] clear_fb_color;
    logic        clear_zb_valid, clear_zb_ready;
    logic [15:0] clear_zb_val;
    logic        swap_valid, swap_ready;

    logic        mem_req, mem_ready;
    logic [31:0] mem_addr;
    logic [15:0] zb_rdata, fb_rdata;
    logic        cov_inc_en, zb_we, fb_we;
    logic [15:0] zb_wdata, fb_wdata;

    logic        trace_valid;
    logic [31:0] trace_tri_id;
    logic signed [34:0] trace_area2, trace_e0, trace_e1, trace_e2;
    logic [2:0]  trace_tl_mask;
    logic        trace_covered, trace_z_pass;
    logic [15:0] trace_z_old, trace_z_new, trace_rgb565;
    logic [63:0] trace_cycle;

    logic        pipe_idle, err_invalid_op;
    logic [63:0] cycle_cnt;

    gpu_top #(
        .SCREEN_W (SCREEN_W),
        .SCREEN_H (SCREEN_H)
    ) dut (.*);

    // Simulated pixel memories & Golden reference arrays
    logic [15:0] rtl_fb  [0:NUM_PIXELS-1];
    logic [15:0] rtl_zb  [0:NUM_PIXELS-1];
    logic [15:0] rtl_cov [0:NUM_PIXELS-1];

    logic [15:0] gld_fb  [0:NUM_PIXELS-1];
    logic [15:0] gld_zb  [0:NUM_PIXELS-1];
    logic [15:0] gld_cov [0:NUM_PIXELS-1];

    logic [31:0] cmd_mem [0:MAX_WORDS-1];
    int          cmd_len;

    // Combinational read for RTL
    always_comb begin
        if (mem_addr < NUM_PIXELS) begin
            zb_rdata = rtl_zb[mem_addr];
            fb_rdata = rtl_fb[mem_addr];
        end else begin
            zb_rdata = 16'hFFFF;
            fb_rdata = 16'h0000;
        end
    end

    // Synchronous memory updates on posedge
    always_ff @(posedge clk) begin
        if (rst_n) begin
            if (clear_fb_valid && clear_fb_ready) begin
                for (int i = 0; i < NUM_PIXELS; i++) begin
                    rtl_fb[i]  <= clear_fb_color;
                    rtl_cov[i] <= 16'd0;
                end
            end
            if (clear_zb_valid && clear_zb_ready) begin
                for (int i = 0; i < NUM_PIXELS; i++) begin
                    rtl_zb[i] <= clear_zb_val;
                end
            end
            if (mem_addr < NUM_PIXELS) begin
                if (cov_inc_en) rtl_cov[mem_addr] <= rtl_cov[mem_addr] + 16'd1;
                if (zb_we)      rtl_zb[mem_addr]  <= zb_wdata;
                if (fb_we)      rtl_fb[mem_addr]  <= fb_wdata;
            end
            if (trace_valid) begin
                $display("  [RTL TRACE] cyc=%0d tri=%0d area2=%0d E=(%0d,%0d,%0d) tl=3'b%03b cov=%0d Z=(%0d->%0d) zpass=%0d rgb=0x%04x",
                         trace_cycle, trace_tri_id, trace_area2,
                         trace_e0, trace_e1, trace_e2, trace_tl_mask,
                         trace_covered, trace_z_old, trace_z_new, trace_z_pass, trace_rgb565);
            end
        end
    end

    // Little-endian binary loaders
    function automatic int load_u32_le(input string path);
        int fd, n, idx;
        logic [7:0] b0, b1, b2, b3;
        fd = $fopen(path, "rb");
        if (fd == 0) begin
            $display("ERROR: Cannot open %s", path);
            $finish(2);
        end
        idx = 0;
        while (!$feof(fd) && idx < MAX_WORDS) begin
            n = $fread(b0, fd); if (n != 1) break;
            n = $fread(b1, fd); if (n != 1) break;
            n = $fread(b2, fd); if (n != 1) break;
            n = $fread(b3, fd); if (n != 1) break;
            cmd_mem[idx] = {b3, b2, b1, b0};
            idx++;
        end
        $fclose(fd);
        return idx;
    endfunction

    task automatic load_u16_le(input string path, output logic [15:0] dst [0:NUM_PIXELS-1]);
        int fd, n;
        logic [7:0] lo, hi;
        fd = $fopen(path, "rb");
        if (fd == 0) begin
            $display("ERROR: Cannot open %s", path);
            $finish(2);
        end
        for (int i = 0; i < NUM_PIXELS; i++) begin
            n = $fread(lo, fd);
            n = $fread(hi, fd);
            dst[i] = {hi, lo};
        end
        $fclose(fd);
    endtask

    initial begin
        automatic string prefix = "build/split_ok";
        automatic int    bp_en  = 0;
        automatic int    bug_en = 0;
        automatic int    tx = -1, ty = -1;
        automatic int    pc = 0;
        automatic int    drain = 0;
        automatic logic [15:0] lfsr = 16'hACE1;
        automatic int    fb_diffs = 0, zb_diffs = 0, cov_diffs = 0;
        automatic int    first_x = -1, first_y = -1;
        automatic int    pa_rc = 0;

        pa_rc = $value$plusargs("PREFIX=%s", prefix);
        pa_rc = $value$plusargs("BACKPRESSURE=%d", bp_en);
        pa_rc = $value$plusargs("RTL_BUG_NO_TOPLEFT=%d", bug_en);
        pa_rc = $value$plusargs("TRACE_X=%d", tx);
        pa_rc = $value$plusargs("TRACE_Y=%d", ty);
        if (pa_rc < 0) $display("");

        cmd_len = load_u32_le({prefix, ".cmd.bin"});
        load_u16_le({prefix, ".fb.bin"},  gld_fb);
        load_u16_le({prefix, ".zb.bin"},  gld_zb);
        load_u16_le({prefix, ".cov.bin"}, gld_cov);

        for (int i = 0; i < NUM_PIXELS; i++) begin
            rtl_fb[i]  = 16'h0000;
            rtl_zb[i]  = 16'hFFFF;
            rtl_cov[i] = 16'h0000;
        end

        rst_n              = 1'b0;
        cfg_bug_no_topleft = (bug_en != 0);
        cfg_trace_en       = (tx >= 0 && ty >= 0);
        cfg_trace_x        = (tx >= 0) ? 16'(tx) : 16'd0;
        cfg_trace_y        = (ty >= 0) ? 16'(ty) : 16'd0;
        cmd_valid          = 1'b0;
        cmd_data           = 32'd0;
        clear_fb_ready     = 1'b1;
        clear_zb_ready     = 1'b1;
        swap_ready         = 1'b1;
        mem_ready          = 1'b1;

        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        while (cycle_cnt < 64'd2000000) begin
            @(negedge clk);
            if (bp_en != 0) begin
                lfsr      = {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
                mem_ready = (lfsr[1:0] != 2'b00);
            end else begin
                mem_ready = 1'b1;
            end

            if (pc < cmd_len) begin
                cmd_valid = 1'b1;
                cmd_data  = cmd_mem[pc];
            end else begin
                cmd_valid = 1'b0;
                cmd_data  = 32'd0;
            end

            @(posedge clk);
            if (pc < cmd_len && cmd_valid && cmd_ready) begin
                pc++;
            end

            if (err_invalid_op) begin
                $display("ERROR: RTL flagged invalid opcode!");
                $fatal(1);
            end

            if (pc >= cmd_len && pipe_idle) begin
                drain++;
                if (drain >= 4) break;
            end else begin
                drain = 0;
            end
        end

        for (int y = 0; y < SCREEN_H; y++) begin
            for (int x = 0; x < SCREEN_W; x++) begin
                automatic int idx = y * SCREEN_W + x;
                automatic logic d_fb, d_zb, d_cov;
                d_fb  = (rtl_fb[idx]  !== gld_fb[idx]);
                d_zb  = (rtl_zb[idx]  !== gld_zb[idx]);
                d_cov = (rtl_cov[idx] !== gld_cov[idx]);
                if (d_fb)  fb_diffs++;
                if (d_zb)  zb_diffs++;
                if (d_cov) cov_diffs++;
                if ((d_fb || d_zb || d_cov) && first_x < 0) begin
                    first_x = x;
                    first_y = y;
                end
            end
        end

        $display("[OpenRaster3D xsim Diff] prefix=%s words=%0d cycles=%0d bp=%0d bug=%0d diffs=(fb:%0d, zb:%0d, cov:%0d)",
                 prefix, cmd_len, cycle_cnt, bp_en, bug_en, fb_diffs, zb_diffs, cov_diffs);

        if (first_x >= 0) begin
            $display("[FAIL] FIRST MISMATCH at pixel (%0d, %0d): RTL(fb=0x%04x, zb=%0d, cov=%0d) vs Golden(fb=0x%04x, zb=%0d, cov=%0d)",
                     first_x, first_y,
                     rtl_fb[first_y*SCREEN_W+first_x], rtl_zb[first_y*SCREEN_W+first_x], rtl_cov[first_y*SCREEN_W+first_x],
                     gld_fb[first_y*SCREEN_W+first_x], gld_zb[first_y*SCREEN_W+first_x], gld_cov[first_y*SCREEN_W+first_x]);
            $fatal(1);
        end else begin
            $display("[PASS] xsim RTL matches Golden Model with 0 diffs across color, Z16, and coverage buffers!");
        end
        $finish;
    end

endmodule
