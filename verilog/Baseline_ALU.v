module Baseline_ALU (
    input wire clk, reset_n, start,
    input wire [7:0] a, b,
    input wire [2:0] opcode,
    output reg done,
    output reg [15:0] result
);
    wire [15:0] diff;
    assign diff = {8'd0, a} - {8'd0, b};
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            done <= 0;
            result <= 0;
        end else begin
            done <= start;
            if (start) begin
                case (opcode)
                    3'b000: result <= {8'd0, a} + {8'd0, b};
                    3'b001: result <= diff;
                    3'b010: result <= a * b;
                    3'b011: result <= {8'd0, (a & b)};
                    3'b100: result <= {8'd0, (a ^ b)};
                    3'b110: result <= diff << 2;
                    default: result <= 16'd0;  // 101 and 111
                endcase
            end
        end
    end
endmodule
