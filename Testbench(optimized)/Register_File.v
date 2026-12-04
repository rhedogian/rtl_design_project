module Register_File (
    input wire clk, reset_n, start, wr,
    input wire [3:0] addr,
    input wire [15:0] wdata,
    output reg done,
    output reg [15:0] result
);

    reg [15:0] regs [0:15];
    reg [15:0] valid;

    // Data storage without asynchronous reset
    always @(posedge clk) begin
        if (reset_n && start && wr)
            regs[addr] <= wdata;
    end

    // Valid bits, result, and completion control
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            valid <= 16'd0;
            result <= 16'd0;
            done <= 1'b0;
        end else begin
            done <= start;

            if (start) begin
                if (wr) begin
                    valid[addr] <= 1'b1;
                    result <= 16'd0;
                end else begin
                    if (valid[addr])
                        result <= regs[addr];
                    else
                        result <= 16'd0;
                end
            end
        end
    end

endmodule
