module Power_Controller (
    input wire clk, reset_n,
    input wire [2:0] wake_req, sleep_req,
    output reg [2:0] active
);
    // For each FU, waking=active=0 means SLEEP. Only one wake can be
    // outstanding, so the three FUs can use the same ten-cycle timer.
    reg [2:0] waking;
    reg [3:0] cycles_left;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            waking <= 0;
            active <= 0;
            cycles_left <= 0;
        end else if (|wake_req) begin
            waking <= wake_req;
            cycles_left <= 4'd10;
        end else if (|waking) begin
            cycles_left <= cycles_left - 1'b1;
            if (cycles_left == 1) begin
                active <= waking;
                waking <= 0;
            end
        end else if (|sleep_req) begin
            active <= active & ~sleep_req;
        end
    end
endmodule
