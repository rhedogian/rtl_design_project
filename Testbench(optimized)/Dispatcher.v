
module Dispatcher (
    input wire clk, reset_n, empty,
    input wire [138:0] head,
    output wire pop,
    output wire [2:0] wake_req, sleep_req, start,
    input wire [2:0] active, done,
    output wire [63:0] a, b,
    output wire [2:0] opcode,
    output wire [3:0] addr,
    output wire cin, wr,
    input wire [15:0] alu_result, reg_result,
    input wire [64:0] add_result,
    output reg resp_valid,
    output reg [64:0] resp_data,
    output reg [1:0] resp_unit
);

    localparam IDLE = 2'd0,
               WAIT_ACTIVE = 2'd1,
               WAIT_DONE = 2'd2;

    reg [1:0] state;
    reg [138:0] current;

    wire [1:0] unit_id;
    wire [2:0] selected;

    assign {unit_id, opcode, a, b, addr, cin, wr} = current;

    assign selected = 3'b001 << unit_id;

    assign pop = reset_n && (state == IDLE) && !empty;

    assign wake_req = pop ?
                      (3'b001 << head[138:137]) : 3'b000;

    assign start = (state == WAIT_ACTIVE) ?
                   (selected & active) : 3'b000;

    assign sleep_req = (state == WAIT_DONE) ?
                       (selected & done) : 3'b000;

    // Current request storage
    always @(posedge clk) begin
        if (pop)
            current <= head;
    end

    // Optimized response registers:
    // No asynchronous reset required
    always @(posedge clk) begin
        if (reset_n && (|sleep_req)) begin
            case (unit_id)
                2'd0: resp_data <= {49'd0, alu_result};
                2'd1: resp_data <= add_result;
                2'd2: resp_data <= {49'd0, reg_result};
                default: resp_data <= 0;
            endcase

            resp_unit <= unit_id;
        end
    end

    // FSM and response-valid control
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            resp_valid <= 0;
        end else begin
            resp_valid <= 0;

            case (state)
                IDLE:
                    if (pop)
                        state <= WAIT_ACTIVE;

                WAIT_ACTIVE:
                    if (|start)
                        state <= WAIT_DONE;

                WAIT_DONE:
                    if (|sleep_req) begin
                        resp_valid <= 1;
                        state <= IDLE;
                    end

                default:
                    state <= IDLE;
            endcase
        end
    end

endmodule

