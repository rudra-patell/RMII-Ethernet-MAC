`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: Rudra
// 
// Create Date: 14.12.2026 10:48:58
// Design Name: 
// Module Name: RMII_rx
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Reduced Media Independent Interface (RMII) Rx unit.
// 
// Dependencies: crc_32
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

module RMII_rx(
    input  wire       rx_clk,   // REF_CLK, 50 MHz
    input  wire       rx_dv,    // CRS_DV
    input  wire       Rx_ER,    // optional on RMII, tie low if the PHY has no RX_ER pin
    input  wire       rst,
    input  wire [1:0] RxD,

    output reg  [8:0] fifo_data,
    output reg        fifo_wr_en,
    output reg        fifo_RxER
);

    // Gray-coded states matching existing MII_rx skeleton
    localparam [2:0] IDLE   = 3'b000, // wait for RX_DV
                     SFD    = 3'b001, // skip 01s until 11
                     DATA   = 3'b011, // join dibits, update CRC until RX_DV falls
                     CHECK  = 3'b010, // check CRC, length, RX_ER
                     COMMIT = 3'b110; // commit or drop frame

    reg [2:0]  curr_state = IDLE;
    reg [5:0]  byte_lo    = 6'd0; // lower 3 dibits of the byte being assembled
    reg [1:0]  n_phase    = 2'd0; // 0..3 - dibit position in byte, lowest first
    reg [10:0] byte_cnt   = 11'd0;
    reg        err_flag   = 1'b0;

    wire [31:0] crc_out;

    reg       dv_q = 1'b0, er_q = 1'b0;
    reg [1:0] rxd_q = 2'd0;
    always @(posedge rx_clk) begin
        dv_q  <= rx_dv;
        er_q  <= Rx_ER;
        rxd_q <= RxD;
    end
    wire dv = dv_q || rx_dv;    // frame ends only after 2 low cycles (CRS_DV toggles)

    // one byte is held back so the final byte can be written with the last bit set
    reg [7:0]  held       = 8'd0;
    reg        held_valid = 1'b0;

    wire frame_bad = err_flag || n_phase || (byte_cnt < 11'd64) || (crc_out != 32'hC704DD7B);

    // Reset CRC right as SFD (2'b11) completes so DATA starts fresh;
    // enable while receiving valid data dibits
    crc_32 crc (
        .clk     (rx_clk),
        .rst     (rst || (curr_state == SFD && dv && rxd_q == 2'b11)),
        .en      (curr_state == DATA && dv),
        .data_in ({rxd_q[0], rxd_q[1]}),
        .crc_out (crc_out)
    );

    always @(posedge rx_clk) begin // state & counter transitions
        if (rst) begin
            curr_state <= IDLE;
            byte_cnt   <= 11'd0;
        end
        else begin
            case (curr_state)
                IDLE: begin
                    byte_cnt <= 11'd0;
                    if (dv)
                        curr_state <= SFD;
                    else
                        curr_state <= IDLE;
                end

                SFD: begin
                    byte_cnt <= 11'd0;
                    if (!dv)
                        curr_state <= IDLE;
                    else if (rxd_q == 2'b11)
                        curr_state <= DATA;
                    else
                        curr_state <= SFD;
                end

                DATA: begin
                    if (!dv) begin
                        curr_state <= CHECK;
                    end
                    else begin
                        curr_state <= DATA;
                        if (n_phase == 2'd3)
                            byte_cnt <= byte_cnt + 1'b1;
                    end
                end

                CHECK: begin
                    curr_state <= COMMIT;
                end

                COMMIT: begin
                    byte_cnt <= 11'd0;
                    if (dv)
                        curr_state <= SFD;
                    else
                        curr_state <= IDLE;
                end

                default: begin
                    curr_state <= IDLE;
                end
            endcase
        end
    end

    always @(posedge rx_clk) begin // datapath & outputs
        if (rst) begin
            fifo_data  <= 9'd0;
            fifo_wr_en <= 1'b0;
            fifo_RxER  <= 1'b0;
            byte_lo    <= 6'd0;
            n_phase    <= 2'd0;
            err_flag   <= 1'b0;
            held       <= 8'd0;
            held_valid <= 1'b0;
        end
        else begin
            fifo_wr_en <= 1'b0;
            fifo_RxER  <= 1'b0; // only ever asserted together with the last write

            case (curr_state)
                IDLE: begin
                    n_phase    <= 2'd0;
                    held_valid <= 1'b0;
                    err_flag   <= dv && er_q;
                end

                SFD: begin
                    n_phase    <= 2'd0;
                    held_valid <= 1'b0;
                    if (er_q)
                        err_flag <= 1'b1;
                end

                DATA: begin
                    if (dv) begin
                        if (er_q)
                            err_flag <= 1'b1;

                        if (n_phase != 2'd3) begin
                            byte_lo[{n_phase, 1'b0} +: 2] <= rxd_q;
                            n_phase <= n_phase + 1'b1;
                        end
                        else begin
                            held       <= {rxd_q, byte_lo};
                            held_valid <= 1'b1;
                            fifo_data  <= {1'b0, held};
                            fifo_wr_en <= held_valid;
                            n_phase    <= 2'd0;
                        end
                    end
                end

                CHECK: begin
                    // Rx_ER, partial byte, short frame (<64 bytes), or CRC mismatch drops the frame
                    fifo_data  <= {1'b1, held};
                    fifo_wr_en <= held_valid;
                    fifo_RxER  <= held_valid && frame_bad;
                    held_valid <= 1'b0;
                end

                COMMIT: err_flag <= 1'b0;

                default: ;
            endcase
        end
    end

endmodule