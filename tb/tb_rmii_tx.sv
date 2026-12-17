
`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: RUDRA (boilerplate mostly done by AI)
// 
// Create Date: 16.12.2026
// Design Name: 
// Module Name: tb_rmii_tx
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: self checking TB for RMII_tx. FIFO is modelled by a queue.
// 
// Dependencies: RMII_tx, crc_32, tb_pkg
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module tb_rmii_tx;
    import tb_pkg::*;

    localparam N_FRAMES = 50;

    logic tx_clk = 0, rst = 1;
    logic fifo_empty = 1;
    logic [8:0] fifo_data_in = 0;    // {last, data[7:0]}
    logic TxEN, TxER, fifo_rd_en;
    logic [1:0] TxD;

    RMII_tx dut (.*);

    always #10 tx_clk = ~tx_clk;     // 50 MHz

    initial begin #20ms; $fatal(1, "watchdog"); end

    logic [8:0] fifo_q[$];
    bytes_t exp_q[$];                // expected bytes on wire after SFD
    logic [1:0] rx_q[$];             // dibits seen while TxEN
    int  n_sent = 0, n_rx = 0, gap = 0, min_gap = 1000;
    bit  seen_txer = 0;

    // standard ethernet FCS (reflected form), independent of crc_32
    function automatic logic [31:0] eth_fcs(bytes_t d);
        logic [31:0] c = 32'hFFFF_FFFF;
        foreach (d[i]) begin
            c ^= d[i];
            repeat (8) c = c[0] ? (c >> 1) ^ 32'hEDB8_8320 : c >> 1;
        end
        return ~c;
    endfunction

    function automatic void check_frame(bytes_t exp, bytes_t got);
        int bad = -1;
        check(got.size() == exp.size(), $sformatf("length: exp %0d, got %0d", exp.size(), got.size()));
        if (got.size() != exp.size()) return;
        foreach (exp[i])
            if (got[i] !== exp[i]) begin bad = i; break; end
        if (bad >= 0) check(0, $sformatf("byte %0d of %0d: exp %02h, got %02h", bad, exp.size(), exp[bad], got[bad]));
    endfunction

    // first word fall through FIFO
    always @(posedge tx_clk) begin
        if (fifo_rd_en) begin
            check(fifo_q.size() > 0, "read from empty FIFO");
            if (fifo_q.size() > 0) void'(fifo_q.pop_front());
        end
        fifo_data_in <= fifo_q.size() ? fifo_q[0] : 9'd0;
        fifo_empty   <= fifo_q.size() == 0;
    end

    task automatic decode();
        bytes_t got;
        int pre_err = 0;

        check(rx_q.size() >= 32 && rx_q.size() % 4 == 0, $sformatf("bad dibit count %0d", rx_q.size()));
        if (rx_q.size() < 32) return;

        for (int i = 0; i < 32; i++)
            if (rx_q[i] !== (i == 31 ? 2'b11 : 2'b01)) pre_err++;
        check(pre_err == 0, "bad preamble/SFD");

        for (int i = 32; i + 3 < rx_q.size(); i += 4)
            got.push_back({rx_q[i+3], rx_q[i+2], rx_q[i+1], rx_q[i]});   // lowest dibit first

        check(exp_q.size() > 0, "unexpected frame");
        if (exp_q.size() > 0) check_frame(exp_q.pop_front(), got);
        n_rx++;
    endtask

    // monitor
    always @(posedge tx_clk) if (!rst) begin
        if (TxER) seen_txer = 1;

        if (TxEN) begin
            if (rx_q.size() == 0 && n_rx > 0) begin
                check(gap >= 48, $sformatf("IFG %0d cycles", gap));
                if (gap < min_gap) min_gap = gap;
            end
            rx_q.push_back(TxD);
            gap = 0;
        end
        else begin
            check(TxD === 2'b00, "TxD not 00 while TxEN is low");     // RMII idle
            if (rx_q.size() != 0) begin
                decode();
                rx_q.delete();
            end
            gap++;
        end
    end

    // frame = DA(6) SA(6) length(2) payload
    task automatic send_frame(int len);
        bytes_t f, x;
        logic [31:0] c;

        f = rand_frame(12, 12);
        f.push_back(len[15:8]);
        f.push_back(len[7:0]);
        repeat (len) f.push_back($urandom);

        x = pad_min(f);
        c = eth_fcs(x);
        for (int i = 0; i < 4; i++) x.push_back(c[8*i +: 8]);
        exp_q.push_back(x);
        n_sent++;

        @(negedge tx_clk);
        foreach (f[i]) fifo_q.push_back({i == f.size()-1, f[i]});
    endtask

    task automatic drain();
        for (int t = 0; t < 1000000 && exp_q.size() != 0; t++) @(posedge tx_clk);
        check(exp_q.size() == 0, $sformatf("%0d frames never came out", exp_q.size()));
        repeat (100) @(posedge tx_clk);
        check(fifo_q.size() == 0, "bytes left in FIFO");
    endtask

    initial begin
        bytes_t kat = '{8'h31, 8'h32, 8'h33, 8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39};
        check(eth_fcs(kat) == 32'hCBF4_3926, "TB CRC model is wrong");

        repeat (10) @(posedge tx_clk);
        rst <= 0;
        repeat (10) @(posedge tx_clk);
        check(!TxEN && !fifo_rd_en, "not idle after reset");

        // 1. padding corners, one at a time (goes through IDLE)
        send_frame(0);    drain();
        send_frame(1);    drain();
        send_frame(45);   drain();
        send_frame(46);   drain();
        send_frame(47);   drain();

        // 2. back to back, IFG must be exactly 48 cycles
        min_gap = 1000;
        repeat (N_FRAMES) send_frame($urandom_range(100));
        drain();
        check(min_gap == 48, $sformatf("back to back IFG: exp 48, got %0d", min_gap));

        // 3. max payload, then oversize must raise TxER
        send_frame(1500); drain();
        check(!seen_txer, "TxER on a legal frame");
        send_frame(1501); drain();
        check(seen_txer, "no TxER on oversize frame");

        check(n_rx == n_sent, $sformatf("sent %0d frames, got %0d", n_sent, n_rx));
        report("rmii_tx");
        $finish;
    end
endmodule