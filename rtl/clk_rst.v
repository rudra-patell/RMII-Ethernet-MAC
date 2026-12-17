`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 14.12.2026 11:15:18
// Design Name: 
// Module Name: clk_rst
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

module clk_rst #(
    parameter SYS_CLK_HZ = 100_000_000, // 100Mhz
    parameter PHY_RST_MS = 15
) (
    input  wire sys_clk,
    input  wire sys_rst_n,
    input  wire tx_clk,
    input  wire rx_clk,
    output reg  ref_clk,
    output reg  phy_rst_n,
    output wire sys_rst_sync_n,
    output wire tx_rst_n,
    output wire rx_rst_n
);

    // Divide sys_clk by 4 to get 25 MHz ref_clk
    reg [1:0] div_cnt;
    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            div_cnt <= 2'd0;
            ref_clk <= 1'b0;
        end else begin
            div_cnt <= div_cnt + 2'd1;
            if (div_cnt[0])
                ref_clk <= ~ref_clk;
        end
    end

    // Hold PHY reset low for PHY_RST_MS, then release
    localparam RST_CYCLES = (SYS_CLK_HZ / 1000) * PHY_RST_MS;
    reg [31:0] rst_cnt;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            rst_cnt   <= 32'd0;
            phy_rst_n <= 1'b0;
        end else if (rst_cnt < RST_CYCLES) begin
            rst_cnt   <= rst_cnt + 32'd1;
            phy_rst_n <= 1'b0;
        end else begin
            phy_rst_n <= 1'b1;
        end
    end

    // Sync active-low reset into each clock domain (async assert, sync deassert)
    wire base_rst_n = sys_rst_n & phy_rst_n;

    reg [1:0] sys_sync, tx_sync, rx_sync;

    always @(posedge sys_clk or negedge base_rst_n) begin
        if (!base_rst_n) sys_sync <= 2'b00;
        else             sys_sync <= {sys_sync[0], 1'b1};
    end
    assign sys_rst_sync_n = sys_sync[1];

    always @(posedge tx_clk or negedge base_rst_n) begin
        if (!base_rst_n) tx_sync <= 2'b00;
        else             tx_sync <= {tx_sync[0], 1'b1};
    end
    assign tx_rst_n = tx_sync[1];

    always @(posedge rx_clk or negedge base_rst_n) begin
        if (!base_rst_n) rx_sync <= 2'b00;
        else             rx_sync <= {rx_sync[0], 1'b1};
    end
    assign rx_rst_n = rx_sync[1];

endmodule