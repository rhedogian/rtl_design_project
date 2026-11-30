// EC EM216A baseline RTL. Compile this file as Verilog-2001.
// Unit encoding: ALU=0, ADD=1, REG=2. Bit i of a control bus selects unit i.
module Project_Top (
    input wire clk, reset_n,
    input wire req_valid,
    output wire req_ready,
    input wire [1:0] req_unit,
    input wire [2:0] req_opcode,
    input wire [63:0] req_a, req_b,
    input wire [3:0] req_addr,
    input wire req_cin, req_write,
    output wire resp_valid,
    output wire [64:0] resp_data,
    output wire [1:0] resp_unit
);
    wire full, empty, pop;
    wire [138:0] head;
    wire [2:0] wake_req, sleep_req, active, start, done;
    wire [63:0] a, b;
    wire [2:0] opcode;
    wire [3:0] addr;
    wire cin, wr;
    wire [15:0] alu_result, reg_result;
    wire [64:0] add_result;

    assign req_ready = reset_n && (!full || pop);

    Request_FIFO fifo (
        .clk(clk), .reset_n(reset_n), .push(req_valid && req_ready), .pop(pop),
        .data_in({req_unit, req_opcode, req_a, req_b, req_addr, req_cin, req_write}),
        .head(head), .full(full), .empty(empty)
    );
    Dispatcher dispatcher (
        .clk(clk), .reset_n(reset_n), .empty(empty), .head(head), .pop(pop),
        .wake_req(wake_req), .sleep_req(sleep_req), .active(active), .start(start),
        .a(a), .b(b), .opcode(opcode), .addr(addr), .cin(cin), .wr(wr),
        .done(done), .alu_result(alu_result), .add_result(add_result),
        .reg_result(reg_result), .resp_valid(resp_valid),
        .resp_data(resp_data), .resp_unit(resp_unit)
    );
    Power_Controller power_ctrl (
        .clk(clk), .reset_n(reset_n), .wake_req(wake_req),
        .sleep_req(sleep_req), .active(active)
    );
    Baseline_ALU alu (
        .clk(clk), .reset_n(reset_n), .start(start[0]), .done(done[0]),
        .a(a[7:0]), .b(b[7:0]), .opcode(opcode), .result(alu_result)
    );
    Baseline_Adder adder (
        .clk(clk), .reset_n(reset_n), .start(start[1]), .done(done[1]),
        .a(a), .b(b), .cin(cin), .result(add_result)
    );
    Register_File regfile (
        .clk(clk), .reset_n(reset_n), .start(start[2]), .done(done[2]),
        .wr(wr), .addr(addr), .wdata(a[15:0]), .result(reg_result)
    );
endmodule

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
    localparam IDLE = 2'd0, WAIT_ACTIVE = 2'd1, WAIT_DONE = 2'd2;
    reg [1:0] state;
    reg [138:0] current;
    wire [1:0] unit_id;
    wire [2:0] selected;
    assign {unit_id, opcode, a, b, addr, cin, wr} = current;
    assign selected = 3'b001 << unit_id;
    assign pop = reset_n && (state == IDLE) && !empty;
    assign wake_req = pop ? (3'b001 << head[138:137]) : 3'b000;
    assign start = (state == WAIT_ACTIVE) ? (selected & active) : 3'b000;
    assign sleep_req = (state == WAIT_DONE) ? (selected & done) : 3'b000;

    always @(posedge clk) begin
        if (pop)
            current <= head;
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state <= IDLE;
            resp_valid <= 0;
            resp_data <= 0;
            resp_unit <= 0;
        end else begin
            resp_valid <= 0;
            case (state)
                IDLE: if (pop) state <= WAIT_ACTIVE;
                WAIT_ACTIVE: if (|start) state <= WAIT_DONE;
                WAIT_DONE: if (|sleep_req) begin
                    case (unit_id)
                        2'd0: resp_data <= {49'd0, alu_result};
                        2'd1: resp_data <= add_result;
                        2'd2: resp_data <= {49'd0, reg_result};
                        default: resp_data <= 0;
                    endcase
                    resp_unit <= unit_id;
                    resp_valid <= 1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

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
