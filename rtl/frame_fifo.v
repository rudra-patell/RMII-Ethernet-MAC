`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12.12.2026 18:50:54
// Design Name: 
// Module Name: frame_fifo
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description:  stores user frames , with last bit (its set for the last part of frame.)
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module frame_fifo #(
        parameter DEPTH = 2048,
        parameter LAST_BIT = 8     // D_in = {last, data[7:0]}
    )(
        input wire rd_clk,
        input wire wr_clk,
        input wire rst,
        input wire wr_en,           // wr_clk domain, D_in valid
        input wire rd_en,           // rd_clk domain
        input wire[8:0] D_in, // last bit + DATA
        input wire Rx_ER,           // assert only inside a frame; that frame must still end with a last byte
        output reg[8:0] D_out,  // last bit + DATA
        output reg rd_valid,
        output reg full,            // a write while full drops the whole frame
        output reg empty,
        output reg overflow         // wr_clk pulse, once per frame dropped for lack of space
    );

    localparam ADDR_WIDTH = $clog2(DEPTH);

    reg[ADDR_WIDTH:0] commit_ptr;   // only allow reading upto this pointer, this is updated when last bit is read.
    reg[ADDR_WIDTH:0] wr_ptr;
    reg[ADDR_WIDTH:0] wr_ptr_next;
    reg[ADDR_WIDTH:0] rd_ptr;
    reg[ADDR_WIDTH:0] rd_ptr_next;
    reg[8:0] mem[0:DEPTH-1];

    reg[ADDR_WIDTH:0] gray_rd_ptr_next;
    reg[ADDR_WIDTH:0] gray_rd_ptr;
    reg[ADDR_WIDTH:0] gray_wr_ptr_next;

    // only a toggle is synchronized; commit_ptr is sampled directly by rd_clk when it arrives.
    // we need commits to be atleast 4 Rd_clk apart. now for 100Mbps rd_clk = 50Mhz , and assumuing on our FPGA user clk (wr_clk)
    // will be 100Mhz this condition will be satisfied easily as we need 12 bytes of header data(soruce and dest. MAC addrs.) for valid frame
    // but with this we can use maximum wr_clk = 150Mhz above that ,system may not be realibile.

    reg commit_req, commit_ack; // signals for 2-phase commit ptr transfer

    reg[ADDR_WIDTH:0] temp1, s_gray_rd_ptr;  // safely 2 flop synconier outputs
    reg temp2, temp3, s_commit_req, s_commit_req_d, s_commit_ack, s_commit_ack_d;
    reg[ADDR_WIDTH:0] rd_commit_ptr, s_commit_ptr_next;
    reg [ADDR_WIDTH:0] boundary_ptr;   // end of last good frame for commit pointer handshake 


    always @(posedge wr_clk, posedge rst) begin   // 2 flip-flop syncronizer for write domain
        if (rst) begin
            temp1 <= 0;
            s_gray_rd_ptr <= 0;
            temp3 <= 0;
            s_commit_ack <= 0;
            s_commit_ack_d <= 0;
        end
        else begin
            temp1 <= gray_rd_ptr;
            s_gray_rd_ptr <= temp1;
            temp3 <= commit_ack;
            s_commit_ack <= temp3;
            s_commit_ack_d <= s_commit_ack;
        end
    end

    always @(posedge rd_clk, posedge rst) begin   // 2 flip-flop syncronizer for read domain
        if (rst) begin
            temp2 <= 0;
            s_commit_req <= 0;
            s_commit_req_d <= 0;
        end
        else begin
            temp2 <= commit_req;
            s_commit_req <= temp2;
            s_commit_req_d <= s_commit_req;
        end
    end


    reg drop;   // discard the rest of the current frame

    wire wr_last = wr_en && D_in[LAST_BIT];
    wire overrun = wr_en && full && !drop && !Rx_ER;
    wire bad     = drop || Rx_ER || overrun;
    wire wr_fire = wr_en && !bad;
    wire rd_fire = rd_en && !empty;

    always @(*) begin                        // pointer update logic (combinaitonal)
        wr_ptr_next = bad ? boundary_ptr : wr_ptr + wr_fire;   // if error then revert to boundary pointer
        gray_wr_ptr_next = wr_ptr_next ^ (wr_ptr_next >> 1);

        rd_ptr_next = rd_ptr + rd_fire;
        gray_rd_ptr_next = rd_ptr_next ^ (rd_ptr_next >> 1);

        s_commit_ptr_next = (s_commit_req == s_commit_req_d) ? commit_ptr : rd_commit_ptr;
    end


    always @(posedge wr_clk) begin
        if (wr_fire) mem[wr_ptr[ADDR_WIDTH-1: 0]] <= D_in;
    end

    always @(posedge rd_clk) begin
        D_out <= mem[rd_ptr_next[ADDR_WIDTH -1 : 0]];   // first-word-fall-through
    end


    always @(posedge wr_clk, posedge rst) begin    // clk domain for wirter.
        if (rst) begin
            full <= 0;
            wr_ptr <= 0;
            commit_ptr <= 0;
            commit_req <= 0;
            boundary_ptr <= 0;
            drop <= 0;
            overflow <= 0;
        end

        else begin
            wr_ptr <= wr_ptr_next;
            drop <= bad && !wr_last;
            overflow <= overrun;

            if (wr_fire && wr_last)
                boundary_ptr <= wr_ptr_next;

            // publish when idle and something new is waiting
            if (commit_req == s_commit_ack_d && boundary_ptr != commit_ptr) begin
                commit_ptr <= boundary_ptr;
                commit_req <= ~commit_req;
            end
            
            // for full we compare gray_wr_next = gray_rd with 2-MSB of gray_rd fliped
            full <= (gray_wr_ptr_next == {~s_gray_rd_ptr[ADDR_WIDTH : ADDR_WIDTH -1] ,s_gray_rd_ptr[ADDR_WIDTH-2:0]});
        end
    end


    always @(posedge rd_clk, posedge rst) begin    // clk domain for reader
        if (rst) begin
            empty <= 1;
            rd_ptr <= 0;
            gray_rd_ptr <= 0;
            commit_ack <= 0;
            rd_commit_ptr <= 0;
            rd_valid <= 0;
        end

        else begin
            rd_ptr <= rd_ptr_next;
            gray_rd_ptr <= gray_rd_ptr_next;
            rd_commit_ptr <= s_commit_ptr_next;
            if (s_commit_req != s_commit_req_d) commit_ack <= ~commit_ack;
            rd_valid <= (rd_ptr_next != s_commit_ptr_next);

            empty <= (rd_ptr_next == s_commit_ptr_next);
        end
    end

endmodule
