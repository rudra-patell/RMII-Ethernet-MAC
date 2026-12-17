`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: RUDRA (boilerplate, mostly done by AI)
// 
// Create Date: 16.12.2026
// Design Name: 
// Module Name: tb_frame_fifo
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: self checking TB for frame_fifo. needs tb_pkg.
// 
// Dependencies: frame_fifo.v, tb_pkg.sv
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module tb_frame_fifo;
    import tb_pkg::*;

    localparam DEPTH   = 2048;
    localparam MIN_LEN = 12;     // commits must be >= 4 rd_clk apart, so no shorter frames
    localparam MAX_LEN = 300;

    logic rd_clk = 0, wr_clk = 0, rst = 1;
    logic wr_en = 0, rd_en = 0, Rx_ER = 0;
    logic [8:0] D_in = 0;        // {last, data[7:0]}
    logic [8:0] D_out;           // {last, data[7:0]}
    logic rd_valid, full, empty, overflow;

    frame_fifo #(.DEPTH(DEPTH)) dut (.*);

    always #5    wr_clk = ~wr_clk;   // 100 MHz
    always #10.1 rd_clk = ~rd_clk;   // ~50 MHz, slightly off so the phase drifts

    initial begin #20ms; $fatal(1, "watchdog"); end

    bytes_t exp_q[$];            // frames that should come out
    bytes_t cur, e;
    bit     stall = 0;
    int     n_ovf = 0;

    always @(posedge wr_clk) if (!rst && overflow) n_ovf++;

    function automatic void check_frame(bytes_t exp, bytes_t got);
        int bad = -1;
        check(got.size() == exp.size(), $sformatf("length: exp %0d, got %0d", exp.size(), got.size()));
        if (got.size() != exp.size()) return;
        foreach (exp[i])
            if (got[i] !== exp[i]) begin bad = i; break; end
        if (bad < 0) check(1, "");
        else check(0, $sformatf("byte %0d of %0d: exp %02h, got %02h", bad, exp.size(), exp[bad], got[bad]));
    endfunction

    // reader + scoreboard
    always @(posedge rd_clk) if (!rst) begin
        check(rd_valid == !empty, "rd_valid and empty disagree");

        if (rd_en && !empty) begin
            cur.push_back(D_out[7:0]);
            if (D_out[8]) begin
                if (exp_q.size() == 0) check(0, "unexpected frame");
                else begin
                    e = exp_q.pop_front();      // pop first, don't compare the call result directly
                    check_frame(e, cur);
                end
                cur.delete();
            end
        end

        rd_en <= !stall && ($urandom_range(9) < 7);
    end

    // writer never waits on full (MAC RX can't stall)
    // err_at : byte index at which Rx_ER hits, -1 = good frame
    // keep   : 1 if the frame should come out on read side
    task automatic send_frame(bytes_t f, int err_at = -1, bit keep = 1);
        if (keep) exp_q.push_back(f);
        foreach (f[i]) begin
            if (i > 0 && $urandom_range(9) == 0) begin      // bubble, Rx_ER can hit here too
                wr_en <= 0;
                Rx_ER <= (i == err_at);
                @(posedge wr_clk);
            end
            wr_en <= 1;
            D_in  <= {i == f.size()-1, f[i]};
            Rx_ER <= (i == err_at);
            @(posedge wr_clk);
        end
        wr_en <= 0;
        Rx_ER <= 0;
    endtask

    task automatic drain();
        stall = 0;
        for (int t = 0; t < 20000 && exp_q.size() != 0; t++) @(posedge rd_clk);
        check(exp_q.size() == 0, $sformatf("%0d frames never came out", exp_q.size()));
        repeat (10) @(posedge rd_clk);
        check(empty, "not empty after drain");
        check(cur.size() == 0, "partial frame on read side");
        @(posedge wr_clk);
    endtask

    initial begin
        repeat (10) @(posedge wr_clk);
        rst <= 0;
        repeat (10) @(posedge wr_clk);
        check(empty && !full && !rd_valid, "bad state after reset");

        // 1. random frames, ~20% with Rx_ER. reader is slower than writer so wait for space
        repeat (500) begin
            bytes_t f = rand_frame(MIN_LEN, MAX_LEN);
            bit err = ($urandom_range(4) == 0);
            while (exp_q.size() > 3) @(posedge wr_clk);     // max 5*300 bytes inside, never overflows
            send_frame(f, err ? $urandom_range(f.size()-1) : -1, !err);
        end
        drain();
        check(n_ovf == 0, "overflow without being full");

        // 2. Rx_ER on first and on last byte, good frame right after
        send_frame(rand_frame(20, 20),  0, 0);
        send_frame(rand_frame(20, 20), 19, 0);
        send_frame(rand_frame(20, 20));
        drain();

        // 3. fill exactly DEPTH with reader stalled, next two frames must drop
        stall = 1;
        repeat (DEPTH/256) send_frame(rand_frame(256, 256));
        repeat (2) @(posedge wr_clk);
        check(full, "full not set");
        check(n_ovf == 0, "overflow before FIFO was full");
        repeat (2) send_frame(rand_frame(256, 256), -1, 0);
        repeat (2) @(posedge wr_clk);
        check(n_ovf == 2, $sformatf("expected 2 overflow pulses, got %0d", n_ovf));
        drain();

        // 4. frame bigger than FIFO is dropped, FIFO still works after
        send_frame(rand_frame(DEPTH+10, DEPTH+10), -1, 0);
        repeat (2) @(posedge wr_clk);
        check(n_ovf == 3, $sformatf("oversize frame: expected 3 overflow pulses, got %0d", n_ovf));
        send_frame(rand_frame(64, 64));
        drain();

        report("frame_fifo");
        $finish;
    end
endmodule