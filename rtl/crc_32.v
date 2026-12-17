`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: Rudra
// 
// Create Date: 12.12.2026 18:16:45
// Design Name: 
// Module Name: crc_32
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description:  This module implements a 32-bit CRC (Cyclic Redundancy Check) calculator.
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module crc_32#(
    parameter WIDTH = 32,
    parameter POLYNOMIAL = 32'h04C11DB7
    )
    (
        input wire clk,
        input wire rst,
        input wire [1:0] data_in,
        input wire en,
        output reg [WIDTH-1:0] crc_out
    );

    reg [WIDTH-1:0] temp;

    integer i;

    always @(posedge clk) begin

        if (rst) begin
            crc_out <= 32'hFFFFFFFF;
        end

        else if (en) begin

            temp = crc_out;

            // methemetically we do this
            // let  c = temp[31] ^ data[1]
            // temp = if c = 0 : temp << 1  else (temp << 1) ^ polynomial.  

            for (i = 1; i >= 0; i = i - 1) begin

                if (temp[WIDTH-1] ^ data_in[i])
                    temp = (temp << 1) ^ POLYNOMIAL;
                else
                    temp = temp << 1;

            end

            crc_out <= temp;

        end

    end

endmodule