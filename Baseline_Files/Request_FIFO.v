module Request_FIFO (
    input wire clk, reset_n, push, pop,
    input wire [138:0] data_in,
    output wire [138:0] head,
    output wire full, empty
);
    reg [138:0] entries [0:2];
    reg [1:0] rd_ptr, wr_ptr, count;
    assign full = (count == 3);
    assign empty = (count == 0);
    assign head = entries[rd_ptr];

    // Only count and pointers need reset. Empty entries are never dispatched.
    // On a full pop+push the dispatcher samples the old head at the write edge.
    always @(posedge clk) begin
        if (push)
            entries[wr_ptr] <= data_in;
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rd_ptr <= 0;
            wr_ptr <= 0;
            count <= 0;
        end else begin
            if (pop)
                rd_ptr <= (rd_ptr == 2) ? 0 : rd_ptr + 1'b1;
            if (push)
                wr_ptr <= (wr_ptr == 2) ? 0 : wr_ptr + 1'b1;
            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end
endmodule
