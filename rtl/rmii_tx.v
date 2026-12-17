`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: Rudra
// 
// Create Date: 13.12.2026 11:50:29
// Design Name: 
// Module Name: RMII_tx
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Reduced Media Independent Interface (RMII) Tx unit.
// 
// Dependencies: crc_32 (used for calculating CRC) 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module RMII_tx(
    input wire tx_clk,      // REF_CLK, 50 MHz
    input wire fifo_empty,
    input wire rst,
    input wire[8:0] fifo_data_in,

    output reg TxEN,
    output reg TxER,        // not an RMII pin, leave unconnected at top
    output reg[1:0] TxD,
    output wire fifo_rd_en
    );

// encoded the states into gray code for better power efficiency by less switching activity

localparam [2:0] IDLE = 3'b000,  // wait for new frame
                 PREAM = 3'b001, // preamble send total 31 01s (55 = 4 dibits per byte, 7 bytes + 3 of SFD byte)
                 SFD = 3'b011,  // start frame delimiter, send 11 (D5 = 11 01 01 01, last dibit)
                 MAC_ADDR = 3'b010, // read/send the mac_addresses
                 DATA = 3'b110, // Data from fifo , read and send lowest dibit first up to top dibit 
                 PAD  = 3'b111, // PAD data if needed
                 FCS   = 3'b101, // start calculating CRC from DATA state and PAD then send 
                 GAP   = 3'b100;  // wait for 96 bits (48 cycles) for Rx unit to process


    reg[2:0] curr_state = IDLE;
    reg[4:0] pream_cnt = 0;
    reg[15:0] data_len = 0;
    reg[5:0] mac_cnt = 0; // need to count till we reach data len part of frame (req. size = log2( 4x 12 byte + 4x2 bytes) as we read in dibits)
    reg[17:0] data_cnt = 0;
    reg[3:0] fcs_cnt = 0;  // fcs counter for counting 4 bytes = 16 cycles.
    reg[5:0] gap_cnt = 0;

    reg[1:0] n_phase = 0;  // 0..3 - dibit position in byte, lowest first
    wire[31:0] crc_out;

    wire in_frame = curr_state == MAC_ADDR || curr_state == DATA;
    // combinational, so the CRC takes the same dibit on the same edge as TxD
    wire[1:0] crc_in = !in_frame ? 2'b0 : fifo_data_in[{n_phase, 1'b0} +: 2];

    assign fifo_rd_en = in_frame && (n_phase == 2'd3);   // pop after the top dibit

    wire [1:0] crc_dib = crc_out[31 - {fcs_cnt, 1'b0} -: 2];


    crc_32 crc( .clk(tx_clk), .rst(rst || curr_state == SFD), .en(in_frame || curr_state == PAD),
     .data_in({crc_in[0], crc_in[1]}),    // ethernet processes bit 0 first so inverted order
     .crc_out(crc_out));



    always @(posedge tx_clk) begin //state transitions

        if(rst) begin
            curr_state <= IDLE;
            pream_cnt <= 0;
            data_len <= 0;
            mac_cnt <= 0;
            data_cnt <= 0;
            fcs_cnt <= 0;
            gap_cnt <= 0;
            TxER <= 0;
        end
        else begin
        if(curr_state == MAC_ADDR && mac_cnt >= 48 && mac_cnt[1:0] == 2'b11) // specifically for DATA state
            data_len <= {data_len[7:0], fifo_data_in[7:0]};

            case(curr_state)
                IDLE: 
                    if(~fifo_empty) curr_state <= PREAM;
                    else curr_state <= IDLE;

                PREAM:
                    if(pream_cnt == 5'd30) begin
                        pream_cnt <= 5'd0;
                        curr_state <= SFD;
                    end
                    else begin
                        pream_cnt <= pream_cnt + 1'b1;
                        curr_state <= PREAM;
                    end

                SFD:
                    curr_state <= MAC_ADDR;

                MAC_ADDR:

                    if(mac_cnt <= 54) begin   // read mac addr.s (12 byte) then read and updata data len(2 byte)
                        mac_cnt <= mac_cnt + 1'b1;
                        curr_state <= MAC_ADDR;
                    end else begin
                        mac_cnt <= 6'b0;

                        if({data_len[7:0], fifo_data_in[7:0]} == 16'd0) curr_state <= PAD; // if data len = 0 then skip the data stage

                        else curr_state <= DATA;
                    end

                DATA:
                    begin
                        if(data_cnt + 1'b1 < (data_len << 2)) begin
                            data_cnt <= data_cnt + 1'b1;
                            curr_state <= DATA;
                        end
                        else begin
                            data_cnt <= 18'b0;

                            if(data_len >= 6'd46) curr_state <= FCS; // skip padding stage
                            else curr_state <= PAD;
                        end
                    end

                PAD:
                    begin
                        if(data_cnt + 1'b1 < ((16'd46 - data_len) << 2)) begin
                            data_cnt <= data_cnt + 1'b1;
                            curr_state <= PAD;
                        end
                        else begin
                            data_cnt <= 18'b0;
                            curr_state <= FCS;
                        end
                    end

                FCS:
                    if(fcs_cnt < 15) begin
                        fcs_cnt <= fcs_cnt + 1'b1;
                        curr_state <= FCS;
                    end
                    else begin
                        fcs_cnt <= 0;
                        curr_state <= GAP;
                    end

                GAP:
                    if(gap_cnt == 47) begin
                        gap_cnt <= 6'b0;
                        if(~fifo_empty) curr_state <= PREAM; // no need to waste one cycle on IDLE if frame is there
                        else curr_state <= IDLE; 
                    end else begin
                        gap_cnt <= gap_cnt + 1'b1;
                        curr_state <= GAP;
                    end

                default :
                    curr_state <= IDLE;

            endcase
        end
    end

    always @(posedge tx_clk) begin   // core logice dependent on state machine
        if(rst) begin
            TxD <= 2'b0;
            TxER <= 0;
            TxEN <= 0;
            n_phase <= 0;
        end



        else begin
            TxER <= 0;
            case(curr_state)
                IDLE:
                    TxEN <= 0;
                    TxD <= 2'b00;

                PREAM: begin
                    TxEN <= 1'b1;
                    TxD <= 2'b01;
                end

                SFD: begin
                    TxEN <= 1'b1;
                    TxD <= 2'b11;
                end

                MAC_ADDR: begin

                    TxEN <= 1'b1;

                    TxD <= fifo_data_in[{n_phase, 1'b0} +: 2];
                    n_phase <= n_phase + 1'b1;
                end

                DATA: begin
                    TxEN <= 1'b1;
                    TxER <= (data_len > 1500) ? 1'b1 : 1'b0;
                    TxD <= fifo_data_in[{n_phase, 1'b0} +: 2];
                    n_phase <= n_phase + 1'b1;
                end

                PAD: begin
                    TxEN <= 1'b1;
                    TxD <= 2'b0;
                end

                FCS: begin
                    TxEN <= 1'b1;
                    TxD <= ~{crc_dib[0], crc_dib[1]}; // inverted bits and their ordering is also reversed
                end

                GAP:
                    TxEN <= 0;
                    TxD <= 2'b00;
                    
                default:
                    TxEN <= 0;
                

            endcase   
        end

    end


endmodule