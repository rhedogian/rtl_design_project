module Baseline_Adder (
    input wire clk, reset_n, start,
    input wire [63:0] a, b,
    input wire cin,
    output reg done,
    output reg [64:0] result
);
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            done <= 0;
            result <= 0;
        end else begin
            done <= start;
            if (start)
                result <= {1'b0, a} + {1'b0, b} + {{64{1'b0}}, cin};
        end
    end
endmodule
