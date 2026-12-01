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
