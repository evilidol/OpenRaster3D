// OpenRaster3D - Autonomous 32-Frame 720p Rotating 3D Cube Command Feeder (BRAM ROM)
module gpu_demo_feeder #(
    parameter int ROM_WORDS = 3936
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        enable,
    output logic        cmd_valid,
    input  logic        cmd_ready,
    output logic [31:0] cmd_data
);

    (* rom_style = "block" *) logic [31:0] rom [0:ROM_WORDS-1];
    initial begin
        $readmemh("cube_720p_rom.mem", rom);
    end

    logic [11:0] pc;
    logic [31:0] rdata;
    logic        vld;

    assign cmd_valid = vld;
    assign cmd_data  = rdata;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc    <= 12'd0;
            rdata <= 32'd0;
            vld   <= 1'b0;
        end else if (enable) begin
            if (!vld || cmd_ready) begin
                rdata <= rom[pc];
                vld   <= 1'b1;
                if (pc == 12'(ROM_WORDS - 1))
                    pc <= 12'd0;
                else
                    pc <= pc + 12'd1;
            end
        end
    end

endmodule
