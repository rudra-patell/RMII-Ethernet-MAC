`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 14.12.2026 11:16:50
// Design Name: 
// Module Name: mdio_master
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module mdio_master #(
    parameter SYS_CLK_HZ = 100_000_000,  //100Mhz
    parameter MDC_HZ     = 2_000_000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,       // Pulse high for 1 cycle to start
    input  wire        rw,          // 0 = write, 1 = read
    input  wire [4:0]  phy_addr,
    input  wire [4:0]  reg_addr,
    input  wire [15:0] write_data,
    output reg  [15:0] read_data,
    output reg         busy,
    output reg         done,
    output reg         mdc,
    output reg         mdio_out,
    output reg         mdio_oe,
    input  wire        mdio_in
);

    // Toggle mdc every HALF_PERIOD clk cycles
    localparam HALF_PERIOD = SYS_CLK_HZ / (2 * MDC_HZ);

    reg [31:0] clk_cnt;
    reg [5:0]  bit_cnt;     // 0 to 63
    reg [63:0] frame;
    reg        is_read;

    // Clause 22 frame: 32'hFFFF_FFFF + 2'b01(start) + op + phy_addr + reg_addr + ta + data
    wire [1:0] op = rw ? 2'b10 : 2'b01;
    wire [1:0] ta = rw ? 2'b00 : 2'b10; // PHY drives TA/data on read

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_cnt   <= 32'd0;
            bit_cnt   <= 6'd0;
            frame     <= 64'd0;
            is_read   <= 1'b0;
            read_data <= 16'd0;
            busy      <= 1'b0;
            done      <= 1'b0;
            mdc       <= 1'b0;
            mdio_out  <= 1'b1;
            mdio_oe   <= 1'b0;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                mdc      <= 1'b0;
                mdio_oe  <= 1'b0;
                mdio_out <= 1'b1;
                clk_cnt  <= 32'd0;

                if (start) begin
                    busy     <= 1'b1;
                    is_read  <= rw;
                    bit_cnt  <= 6'd0;
                    frame    <= {32'hFFFF_FFFF, 2'b01, op, phy_addr, reg_addr, ta, write_data};
                    mdio_oe  <= 1'b1;
                    mdio_out <= 1'b1; // First preamble bit
                end
            end else if (clk_cnt < HALF_PERIOD - 1) begin
                clk_cnt <= clk_cnt + 32'd1;
            end else begin
                clk_cnt <= 32'd0;
                mdc     <= ~mdc;

                if (!mdc) begin
                    // rising edge: capture read data bits 48..63
                    if (is_read && bit_cnt >= 6'd48)
                        read_data <= {read_data[14:0], mdio_in};
                end else begin
                    // Falling edge: advance bit and drive next bit
                    if (bit_cnt == 6'd63) begin
                        busy    <= 1'b0;
                        done    <= 1'b1;
                        mdio_oe <= 1'b0;
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                        frame   <= {frame[62:0], 1'b0};

                        // release bus on read starting at turnaround (bit 46)
                        if (is_read && (bit_cnt + 6'd1) >= 6'd46) begin
                            mdio_oe  <= 1'b0;
                            mdio_out <= 1'b1;
                        end else begin
                            mdio_oe  <= 1'b1;
                            mdio_out <= frame[62];
                        end
                    end
                end
            end
        end
    end

endmodule