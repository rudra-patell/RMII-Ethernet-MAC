`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: RUDRA (boilerplate, mostly done by AI)
// 
// Create Date: 16.12.2026
// Design Name: 
// Module Name: tb_rmii_rx
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: self checking TB for RMII_rx.
// 
// Dependencies: RMII_rx, crc_32, tb_pkg
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module tb_rmii_rx;
    import tb_pkg::*;

    localparam N_FRAMES = 200;

    // what is wrong with the frame. TOGGLE is a legal frame
    typedef enum {GOOD, BAD_CRC, BAD_ER, PARTIAL, SHORT, TOGGLE} kind_t;

    logic rx_clk = 0, rst = 1;
    logic rx_dv = 0, Rx_ER = 0;
    logic [1:0] RxD = 0;
    logic [8:0] fifo_data;           // {last, data[7:0]}
    logic fifo_wr_en, fifo_RxER;

    RMII_rx dut (.*);

    always #10 rx_clk = ~rx_clk;     // 50 MHz

    initial begin #50ms; $fatal(1, "watchdog"); end

    bytes_t exp_q[$];                // expected bytes on FIFO side, FCS included
    bit     bad_q[$];                // expected fifo_RxER on last byte
    bytes_t cur;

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

    // monitor + scoreboard
    always @(posedge rx_clk) if (!rst) begin
        check(!fifo_RxER || (fifo_wr_en && fifo_data[8]), "fifo_RxER without last write");

        if (fifo_wr_en) begin
            cur.push_back(fifo_data[7:0]);
            if (fifo_data[8]) begin
                check(exp_q.size() > 0, "unexpected frame");
                if (exp_q.size() > 0) begin
                    bit bad = bad_q.pop_front();
                    check_frame(exp_q.pop_front(), cur);
                    check(fifo_RxER == bad, $sformatf("fifo_RxER: exp %0b, got %0b", bad, fifo_RxER));
                end
                cur.delete();
            end
        end
    end

    task automatic drive(logic dv, logic [1:0] d, logic er = 0);
        rx_dv <= dv;
        RxD   <= d;
        Rx_ER <= er;
        @(posedge rx_clk);
    endtask

    // len : bytes after SFD including FCS
    task automatic send_frame(int len, kind_t kind = GOOD);
        bytes_t f;
        logic [31:0] c;
        int n_dib, er_at;

        f = rand_frame(len - 4, len - 4);
        c = eth_fcs(f);
        for (int i = 0; i < 4; i++) f.push_back(c[8*i +: 8]);
        if (kind == BAD_CRC) begin
            int k = 0;
            k = $urandom_range(len-1);      // not inside [] of ^=, it may get called twice
            f[k] ^= 8'($urandom_range(255, 1));
        end

        exp_q.push_back(f);
        bad_q.push_back(kind inside {BAD_CRC, BAD_ER, PARTIAL, SHORT});

        n_dib = 4*len;
        er_at = $urandom_range(n_dib-1);

        repeat ($urandom_range(8)) drive(1, 2'b00);     // CRS_DV rises before preamble
        repeat (31) drive(1, 2'b01);
        drive(1, 2'b11);

        // TOGGLE: PHY lost carrier but still has data, so CRS_DV is low on the
        // first dibit of each nibble and high on the second (RMII 1.2, 5.2)
        for (int i = 0; i < n_dib; i++)
            drive(!(kind == TOGGLE && i >= n_dib - 16 && i % 2 == 0),
                  f[i/4][2*(i%4) +: 2],
                  kind == BAD_ER && i == er_at);

        if (kind == PARTIAL) drive(1, 2'($urandom));
        repeat (48) drive(0, 2'b00);
    endtask

    initial begin
        bytes_t kat = '{8'h31, 8'h32, 8'h33, 8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39};
        check(eth_fcs(kat) == 32'hCBF4_3926, "TB CRC model is wrong");

        repeat (10) @(posedge rx_clk);
        rst <= 0;
        repeat (10) @(posedge rx_clk);
        check(!fifo_wr_en && !fifo_RxER, "not idle after reset");

        // 1. corners
        send_frame(64);
        send_frame(1518);
        send_frame(63, SHORT);
        send_frame(5,  SHORT);
        send_frame(100, BAD_CRC);
        send_frame(100, BAD_ER);
        send_frame(100, PARTIAL);
        send_frame(100);                            // good frame right after errors

        // 2. random mix
        repeat (N_FRAMES) begin
            kind_t k = kind_t'($urandom_range(3));  // GOOD..PARTIAL
            send_frame($urandom_range(200, 64), k);
        end

        // 3. false carrier and preamble with no SFD, nothing should be written
        repeat (20) drive(1, 2'b00);
        repeat (48) drive(0, 2'b00);
        repeat (20) drive(1, 2'b01);
        repeat (48) drive(0, 2'b00);
        check(cur.size() == 0 && exp_q.size() == 0, "leftover before CRS_DV test");

        // 4. CRS_DV toggling at end of frame, must still be a good frame
        send_frame(64,  TOGGLE);
        send_frame(200, TOGGLE);

        repeat (50) @(posedge rx_clk);
        check(exp_q.size() == 0, $sformatf("%0d frames never came out", exp_q.size()));
        check(cur.size() == 0, "frame with no last byte");
        report("rmii_rx");
        $finish;
    end
endmodule