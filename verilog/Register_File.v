module Register_File (
    input wire clk, reset_n, start, wr,
    input wire [3:0] addr,
    input wire [15:0] wdata,
    output reg done,
    output reg [15:0] result
);
    reg [15:0] regs [0:15];
    integer i;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            for (i = 0; i < 16; i = i + 1)
                regs[i] <= 16'd0;
            result <= 0;
            done <= 0;
        end else begin
            done <= start;
            if (start) begin
                if (wr) begin
                    regs[addr] <= wdata;
                    result <= 0;
                end else begin
                    result <= regs[addr];
                end
            end
        end
    end
endmodule
