`timescale 1ps/1ps

// Compile with iverilog -g2012 for the $fatal system task.
// Default: functional regression. +POWER: independent fixed 300-request workload.
// +WAVES: debug VCD for the regression. The +POWER VCD excludes reset.
module Project_tb;
    localparam [1:0] ALU = 2'b00, ADD = 2'b01, REGFILE = 2'b10;
    reg clk = 0, reset_n = 1, req_valid = 0;
    reg [1:0] req_unit = 0;
    reg [2:0] req_opcode = 0;
    reg [63:0] req_a = 0, req_b = 0;
    reg [3:0] req_addr = 0;
    reg req_cin = 0, req_write = 0;
    wire req_ready, resp_valid;
    wire [1:0] resp_unit;
    wire [64:0] resp_data;

    Project_Top dut (
        .clk(clk), .reset_n(reset_n), .req_valid(req_valid), .req_ready(req_ready),
        .req_unit(req_unit), .req_opcode(req_opcode), .req_a(req_a), .req_b(req_b),
        .req_addr(req_addr), .req_cin(req_cin), .req_write(req_write),
        .resp_valid(resp_valid), .resp_unit(resp_unit), .resp_data(resp_data)
    );
    always #300 clk = ~clk;

    // Baseline probe map. If the optimized RTL renames internal signals, map
    // these wires to its equivalent events/status. External tests stay the same.
    wire pop = dut.pop, fifo_full = dut.full, fifo_empty = dut.empty;
    wire [2:0] wake = dut.wake_req, waking = dut.power_ctrl.waking;
    wire [2:0] active = dut.active, start = dut.start, done = dut.done;

    // The scoreboard stores expected responses independently of DUT results.
    // Eight slots cover the three waiting entries, the request in service,
    // and a response crossing the output interface.
    reg [64:0] expected_data [0:7];
    reg [1:0] expected_unit [0:7];
    reg [15:0] model_regs [0:15];
    integer issued, returned, woken, occupancy, cycles = 0;
    integer accepted_total = 0, returned_total = 0, canceled_total = 0;
    integer stalls = 0, full_swaps = 0, read_wraps = 0, write_wraps = 0;
    integer pushes_since_reset, pops_since_reset, back_to_back = 0;
    integer same_unit = 0, different_unit = 0, wake_checks = 0;
    integer wake_resets = 0, execution_resets = 0;
    integer wake_edge, service_stage, check_index;
    // service_stage: 0 idle, 1 waking/awaiting start, 2 executing, 3 done.
    reg [2:0] selected;
    reg [7:0] opcode_hits = 0;
    reg [3:0] occupancy_hits = 0;
    reg last_accept, have_previous;
    reg [1:0] previous_unit;
    wire push = req_valid && req_ready;

    function [15:0] alu_answer;
        input [2:0] op;
        input [7:0] a, b;
        integer av, bv;
        begin
            av = a; bv = b;
            case (op)
                0: alu_answer = av + bv;
                1: alu_answer = av - bv;
                2: alu_answer = av * bv;
                3: alu_answer = av & bv;
                4: alu_answer = av ^ bv;
                6: alu_answer = 4 * (av - bv);
                default: alu_answer = 0;
            endcase
        end
    endfunction

    task fail;
        input [8*112-1:0] message;
        begin
            $display("FAIL cycle=%0d accepted=%0d returned=%0d: %0s",
                     cycles, accepted_total, returned_total, message);
            $fatal(1);
        end
    endtask

    // Sample each handshake before the DUT's rising-edge register updates.
    always @(posedge clk) begin
        cycles = cycles + 1;
        if (!reset_n) begin
            if ({req_ready,resp_valid} !== 2'b00) fail("request/response during reset");
            if ({waking,active,start,done} !== 12'd0) fail("unit not reset");
            issued = 0; returned = 0; woken = 0; occupancy = 0;
            selected = 0; service_stage = 0; wake_edge = -100;
            have_previous = 0; last_accept = 0;
            pushes_since_reset = 0; pops_since_reset = 0;
            for (check_index=0; check_index<16; check_index=check_index+1)
                model_regs[check_index] = 0;
        end else begin
            if ((^{req_ready,resp_valid,pop,fifo_full,fifo_empty,wake,waking,active,start,done}) === 1'bx)
                fail("unknown control signal");
            occupancy_hits[occupancy] = 1'b1;
            if ((fifo_full !== (occupancy==3)) || (fifo_empty !== (occupancy==0)))
                fail("FIFO full/empty disagrees with modeled occupancy");
            if (pop && occupancy==0) fail("empty FIFO popped / input bypassed FIFO");
            if (req_ready !== ((occupancy<3) || pop)) fail("incorrect FIFO backpressure");
            if (req_valid && !req_ready) stalls = stalls + 1;
            if (push && pop && occupancy==3) full_swaps = full_swaps + 1;

            // The start edge may be later than the ten-cycle wake interval.
            if (start != 0) begin
                if (service_stage!=1 || start!==selected || cycles-wake_edge<10)
                    fail("wrong unit started, duplicate start, or start before ten cycles");
                service_stage = 2;
            end
            if (done != 0) begin
                if (service_stage!=2 || done!==selected) fail("unexpected completion");
                service_stage = 3;
            end

            // Check the response BEFORE adding this edge's newly accepted request.
            if (resp_valid) begin
                if (returned==issued) fail("unexpected or duplicated response");
                if (service_stage!=3) fail("response before functional unit completed");
                if (resp_unit!==expected_unit[returned%8] || resp_data!==expected_data[returned%8]) begin
                    $display("response #%0d expected unit=%b data=%h; got unit=%b data=%h",
                             returned+1, expected_unit[returned%8], expected_data[returned%8],
                             resp_unit, resp_data);
                    fail("wrong unit, wrong data, or wrong response order");
                end
                returned = returned + 1; returned_total = returned_total + 1;
                service_stage = 0;
            end

            if (pop) begin
                pops_since_reset = pops_since_reset + 1;
                if (pops_since_reset%3==0) read_wraps = read_wraps + 1;
            end
            if (wake != 0) begin
                if (service_stage!=0 || woken>=pops_since_reset || woken>=issued)
                    fail("wake without an available dequeued request or two in service");
                selected = 3'b001 << expected_unit[woken%8];
                if (wake!==selected) fail("wrong unit selected for wake-up");
                if ((active | waking) != 0) fail("new wake did not begin from sleep");
                wake_edge = cycles;
                service_stage = 1; woken = woken + 1;
            end
            if (push) begin
                if (issued-returned>=8) fail("too many outstanding requests");
                expected_unit[issued%8] = req_unit;
                case (req_unit)
                    ALU: begin
                        expected_data[issued%8] = {49'd0,alu_answer(req_opcode,req_a[7:0],req_b[7:0])};
                        opcode_hits[req_opcode] = 1;
                    end
                    ADD: expected_data[issued%8] = {1'b0,req_a} + {1'b0,req_b} + req_cin;
                    REGFILE: begin
                        if (req_write) begin
                            model_regs[req_addr] = req_a[15:0];
                            expected_data[issued%8] = 0;
                        end else expected_data[issued%8] = {49'd0,model_regs[req_addr]};
                    end
                    default: fail("test driver issued reserved unit");
                endcase
                if (last_accept) back_to_back = back_to_back + 1;
                if (have_previous && previous_unit==req_unit) same_unit = same_unit + 1;
                if (have_previous && previous_unit!=req_unit) different_unit = different_unit + 1;
                previous_unit = req_unit; have_previous = 1;
                issued = issued + 1; accepted_total = accepted_total + 1;
                pushes_since_reset = pushes_since_reset + 1;
                if (pushes_since_reset%3==0) write_wraps = write_wraps + 1;
            end
            last_accept = push;
            occupancy = occupancy + (push ? 1 : 0) - (pop ? 1 : 0);
            if (occupancy<0 || occupancy>3) fail("FIFO depth outside 0..3");

            // Inspect settled state in the interval FOLLOWING this edge.
            #1;
            if (cycles-wake_edge < 10) begin
                if (waking!==selected || active!==0) fail("WAKING interval too short or wrong unit awake");
            end else begin
                if (waking!==0) fail("WAKING interval exceeded ten complete cycles");
                if (cycles-wake_edge==10) begin
                    if (active!==selected) fail("unit did not become active at end of wake-up");
                    wake_checks = wake_checks + 1;
                end
                if (service_stage==1 || service_stage==2)
                    if (active!==selected) fail("wrong unit active during service");
                if (service_stage==0 && (active!==0)) fail("unit stayed active after response");
            end
        end
    end

    // Drive on falling edges so inputs are stable at the next rising edge.
    // Successive calls present requests on consecutive cycles when ready is high.
    task send_request;
        input [1:0] unit_id;
        input [2:0] op;
        input [63:0] a,b;
        input carry,wr;
        input [3:0] addr;
        begin
            @(negedge clk);
            req_valid=1; req_unit=unit_id; req_opcode=op; req_a=a; req_b=b;
            req_cin=carry; req_write=wr; req_addr=addr;
            @(posedge clk);
            while (req_ready !== 1'b1) @(posedge clk);
        end
    endtask

    task drain;
        begin
            @(negedge clk);
            req_valid=0;
            while (issued!=returned) @(negedge clk);
        end
    endtask

    // Caller is on a falling edge. Check asynchronous outputs before the next clock.
    task apply_reset;
        begin
            req_valid=0; reset_n=0;
            #1;
            if ({req_ready,resp_valid,active,waking,done} !== 11'd0)
                fail("asynchronous reset failed");
            repeat (2) @(negedge clk);
            reset_n=1;
        end
    endtask

    // Use an explicit generator so pausing under backpressure never changes operands.
    function [31:0] next_word;
        input [31:0] s;
        reg [31:0] x;
        begin
            x=s^(s<<13); x=x^(x>>17); next_word=x^(x<<5);
        end
    endfunction
    reg [31:0] seed, word0,word1,word2,word3;
    task draw_operands;
        begin
            word0=next_word(seed); word1=next_word(word0);
            word2=next_word(word1); word3=next_word(word2); seed=word3;
        end
    endtask

    integer i, measure_start;
    reg [1:0] random_unit;
    reg power_only;
    initial begin
        power_only=$test$plusargs("POWER");
        if (!power_only && $test$plusargs("WAVES")) begin
            $dumpfile("verification.vcd"); $dumpvars(0,dut);
        end
        // Generate an explicit falling reset edge after all blocks have started.
        #1; reset_n=0;
        repeat (3) @(negedge clk);
        reset_n=1;

        if (power_only) begin
            // One uninterrupted, reproducible power measurement. 100 per FU.
            // Start on reset release; end after the last response is sampled.
            measure_start=cycles;
            $dumpfile("workload.vcd"); $dumpvars(0,dut);
            seed=32'h216A2026;
            for (i=0; i<100; i=i+1) begin
                draw_operands;
                send_request(ALU,i%8,{word0,word1},{word2,word3},0,0,0);
                draw_operands;
                send_request(ADD,0,{word0,word1},{word2,word3},word0[0],0,0);
                draw_operands;
                send_request(REGFILE,0,{word0,word1},{word2,word3},0,(i%2)==0,word2[3:0]);
            end
            drain;
            $dumpoff;
            if (accepted_total!=300 || returned_total!=300) fail("incorrect power workload counts");
            $display("POWER PASS seed=216A2026 requests=%0d cycles=%0d duration_ps=%0d",
                     returned_total,cycles-measure_start,(cycles-measure_start)*600);
        end else begin
            seed=32'h216A2026;
            // Arithmetic boundaries; every reserved opcode must also return zero.
            send_request(ADD,0,5,3,0,0,0);
            send_request(ADD,0,0,0,1,0,0);
            send_request(ADD,0,64'hffff_ffff_ffff_ffff,0,1,0,0);
            send_request(ADD,0,64'h7fff_ffff_ffff_ffff,1,0,0,0);
            send_request(ADD,0,64'hffff_ffff_ffff_ffff,64'hffff_ffff_ffff_ffff,1,0,0);
            for (i=0; i<8; i=i+1) send_request(ALU,i,8'ha5,8'h3c,0,0,0);
            send_request(ALU,2,255,255,0,0,0); // FE01
            send_request(ALU,0,255,255,0,0,0); // 01FE
            send_request(ALU,1,0,255,0,0,0);   // FF01
            send_request(ALU,6,0,255,0,0,0);   // FC04
            send_request(ALU,6,255,0,0,0,0);   // 03FC
            drain;
            $display("PASS directed ALU and adder responses");

            for (i=0; i<16; i=i+1) send_request(REGFILE,0,0,0,0,0,i);
            for (i=0; i<16; i=i+1) send_request(REGFILE,0,16'h2100+i,0,0,1,i);
            send_request(REGFILE,0,16'hbeef,0,0,1,7); // Overwrite.
            drain;
            repeat (15) @(negedge clk); // Stored values must survive sleep.
            for (i=0; i<16; i=i+1) send_request(REGFILE,0,0,0,0,0,i);
            drain;
            $display("PASS register reset values, writes, overwrite and retention");

            // Hold the driver busy so all FIFO occupancies and full replacement occur.
            for (i=0; i<32; i=i+1) send_request(ADD,0,i,1000+i,0,0,0);
            drain;

            // Interrupt WAKING with queued work. A stale response fails the scoreboard.
            send_request(ADD,0,11,21,0,0,0);
            send_request(ADD,0,12,22,0,0,0);
            send_request(ADD,0,13,23,0,0,0);
            @(negedge clk); req_valid=0;
            if (waking==0 || occupancy==0) fail("did not reach wake reset with pending work");
            wake_resets=wake_resets+1; canceled_total=canceled_total+issued-returned;
            apply_reset;
            repeat (30) @(negedge clk);

            // Interrupt after the start edge, before the dispatcher consumes completion.
            send_request(ADD,0,31,41,0,0,0);
            send_request(REGFILE,0,16'hface,0,0,1,4);
            @(negedge clk); req_valid=0;
            while (service_stage!=2) @(negedge clk);
            if (occupancy==0) fail("execution reset missed queued request");
            execution_resets=execution_resets+1; canceled_total=canceled_total+issued-returned;
            apply_reset;
            repeat (30) @(negedge clk);
            for (i=0; i<16; i=i+1) send_request(REGFILE,0,0,0,0,0,i);

            // Fixed-seed mixed requests, including ignored upper and unused fields.
            for (i=0; i<300; i=i+1) begin
                draw_operands; random_unit=word0%3;
                send_request(random_unit,word1[2:0],{word0,word1},{word2,word3},
                             word3[16],word2[15],word1[11:8]);
            end
            drain;
            repeat (40) @(negedge clk); // Catch responses with no outstanding request.
            if (accepted_total!=returned_total+canceled_total) fail("request accounting mismatch");
            if (opcode_hits!==8'hff || occupancy_hits!==4'hf || full_swaps==0 || stalls==0 ||
                read_wraps==0 || write_wraps==0 || back_to_back==0 || wake_checks==0 ||
                same_unit==0 || different_unit==0 || wake_resets!=1 || execution_resets!=1)
                fail("a required coverage scenario was not exercised");
            $display("COVERAGE opcode_mask=%h occupancy_mask=%h full_push_pop=%0d stalls=%0d",
                     opcode_hits,occupancy_hits,full_swaps,stalls);
            $display("COVERAGE read/write wraps=%0d/%0d back_to_back=%0d same/different=%0d/%0d",
                     read_wraps,write_wraps,back_to_back,same_unit,different_unit);
            $display("COVERAGE ten_cycle_wakes=%0d reset_waking=%0d reset_executing=%0d",
                     wake_checks,wake_resets,execution_resets);
            $display("REGRESSION PASS accepted=%0d completed=%0d reset_canceled=%0d",
                     accepted_total,returned_total,canceled_total);
        end
        $finish;
    end
    // A missing response or permanently stalled request must end the run as a failure.
    initial begin
        repeat (100000) @(posedge clk);
        fail("global timeout: stalled acceptance, missing response, or missing state transition");
    end
endmodule
