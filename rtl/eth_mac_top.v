`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 14.12.2026 11:44:17
// Design Name:
// Module Name: mac_top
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


`timescale 1ns / 1ps

module eth_mac_top #(
    parameter SYS_CLK_HZ = 100_000_000,   // clocking below assumes 100 MHz
    parameter MDC_HZ     = 2_000_000,
    parameter PHY_RST_MS = 15,
    parameter FIFO_DEPTH = 2048          // power of 2
) (
    input  wire        sys_clk,
    input  wire        sys_rst_n,

    // PHY: RMII (phy_rx_dv is CRS_DV), tx and rx run on clocks generated inside
    output wire        phy_ref_clk,
    output wire        phy_rst_n,
    output wire        phy_tx_en,
    output wire [1:0]  phy_txd,
    input  wire        phy_rx_dv,
    input  wire        phy_rx_er,
    input  wire [1:0]  phy_rxd,

    // PHY: management
    output wire        phy_mdc,
    inout  wire        phy_mdio,

    // All user ports below are in the sys_clk domain
    output wire        sys_rst_sync_n,

    // TX frame: dst[6], src[6], length[2] (MSB first, NOT an EtherType), payload.
    // length must equal the payload byte count; padding and FCS are added by the MAC.
    // Frames must be committed at least 4 tx_clk periods (80 ns) apart.
    input  wire        tx_wr_en,
    input  wire [7:0]  tx_data,
    input  wire        tx_last,
    output wire        tx_full,
    output wire        tx_overflow,

    // RX frame: includes any padding and the 4 FCS bytes. Bad frames are dropped.
    // rx_data/rx_last are valid while !rx_empty; rx_rd_en pops.
    input  wire        rx_rd_en,
    output wire [7:0]  rx_data,
    output wire        rx_last,
    output wire        rx_empty,
    output wire        rx_overflow,

    input  wire        mdio_start,
    input  wire        mdio_rw,          // 0 = write, 1 = read
    input  wire [4:0]  mdio_phy_addr,
    input  wire [4:0]  mdio_reg_addr,
    input  wire [15:0] mdio_wr_data,
    output wire [15:0] mdio_rd_data,
    output wire        mdio_busy,
    output wire        mdio_done
);

    // Generate 50 MHz RMII clock and a phase-shifted 50 MHz RX sample clock from 100 MHz input
    wire fb, clk50_u, clkrx_u;
    wire clk50, clkrx, locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),
        .CLKFBOUT_MULT_F  (10.0),
        .CLKOUT0_DIVIDE_F (20.0),                       // 50 MHz RMII clock
        .CLKOUT2_DIVIDE   (20), .CLKOUT2_PHASE (225.0)  // 50 MHz phase-shifted RX sample
    ) u_mmcm (
        .CLKIN1   (sys_clk),
        .CLKFBIN  (fb),
        .CLKFBOUT (fb),
        .CLKOUT0  (clk50_u),
        .CLKOUT2  (clkrx_u),
        .LOCKED   (locked),
        .RST      (~sys_rst_n),
        .PWRDWN   (1'b0)
    );

    BUFG u_b50 (.I(clk50_u), .O(clk50));
    BUFG u_brx (.I(clkrx_u), .O(clkrx));

    // Drive inverted clk50 out on ODDR so data is centered on PHY sampling edge
    ODDR #(
        .DDR_CLK_EDGE ("OPPOSITE_EDGE"),
        .INIT         (1'b0),
        .SRTYPE       ("SYNC")
    ) u_refclk (
        .Q  (phy_ref_clk),
        .C  (clk50),
        .CE (1'b1),
        .D1 (1'b0),
        .D2 (1'b1),
        .R  (1'b0),
        .S  (1'b0)
    );

    wire rst_n = sys_rst_n & locked;

    wire tx_rst_n, rx_rst_n;

    clk_rst #(
        .SYS_CLK_HZ(SYS_CLK_HZ),
        .PHY_RST_MS(PHY_RST_MS)
    ) u_clk_rst (
        .sys_clk        (sys_clk),
        .sys_rst_n      (rst_n),
        .tx_clk         (clk50),
        .rx_clk         (clkrx),
        .ref_clk        (),
        .phy_rst_n      (phy_rst_n),
        .sys_rst_sync_n (sys_rst_sync_n),
        .tx_rst_n       (tx_rst_n),
        .rx_rst_n       (rx_rst_n)
    );

    wire fifo_rst = ~sys_rst_sync_n;

    // TX: user (sys_clk) -> FIFO -> RMII_tx (clk50)
    wire [8:0] tx_fifo_q;
    wire       tx_fifo_empty, tx_fifo_rd_en;

    frame_fifo #(.DEPTH(FIFO_DEPTH)) u_tx_fifo (
        .wr_clk   (sys_clk),
        .rd_clk   (clk50),
        .rst      (fifo_rst),
        .wr_en    (tx_wr_en),
        .rd_en    (tx_fifo_rd_en),
        .D_in     ({tx_last, tx_data}),
        .Rx_ER    (1'b0),
        .D_out    (tx_fifo_q),
        .rd_valid (),
        .full     (tx_full),
        .empty    (tx_fifo_empty),
        .overflow (tx_overflow)
    );

    // TxER is not used by this MAC, so it is deliberately not brought out
    RMII_tx u_rmii_tx (
        .tx_clk       (clk50),
        .rst          (~tx_rst_n),
        .fifo_empty   (tx_fifo_empty),
        .fifo_data_in (tx_fifo_q),
        .fifo_rd_en   (tx_fifo_rd_en),
        .TxEN         (phy_tx_en),
        .TxER         (),
        .TxD          (phy_txd)
    );

    // RX: RMII_rx (clkrx) -> FIFO -> user (sys_clk)
    wire [8:0] rx_fifo_d, rx_fifo_q;
    wire       rx_fifo_wr_en, rx_fifo_err, rx_fifo_ovf;

    RMII_rx u_rmii_rx (
        .rx_clk     (clkrx),
        .rst        (~rx_rst_n),
        .rx_dv      (phy_rx_dv),
        .Rx_ER      (phy_rx_er),
        .RxD        (phy_rxd),
        .fifo_data  (rx_fifo_d),
        .fifo_wr_en (rx_fifo_wr_en),
        .fifo_RxER  (rx_fifo_err)
    );

    frame_fifo #(.DEPTH(FIFO_DEPTH)) u_rx_fifo (
        .wr_clk   (clkrx),
        .rd_clk   (sys_clk),
        .rst      (fifo_rst),
        .wr_en    (rx_fifo_wr_en),
        .rd_en    (rx_rd_en),
        .D_in     (rx_fifo_d),
        .Rx_ER    (rx_fifo_err),
        .D_out    (rx_fifo_q),
        .rd_valid (),
        .full     (),
        .empty    (rx_empty),
        .overflow (rx_fifo_ovf)
    );

    assign rx_data = rx_fifo_q[7:0];
    assign rx_last = rx_fifo_q[8];

    // overflow pulse, rx_clk -> sys_clk
    reg rx_ovf_tgl;
    always @(posedge clkrx or negedge rx_rst_n) begin
        if (!rx_rst_n)        rx_ovf_tgl <= 1'b0;
        else if (rx_fifo_ovf) rx_ovf_tgl <= ~rx_ovf_tgl;
    end

    (* ASYNC_REG = "TRUE" *) reg [2:0] rx_ovf_sync;
    always @(posedge sys_clk or negedge sys_rst_sync_n) begin
        if (!sys_rst_sync_n) rx_ovf_sync <= 3'b000;
        else                 rx_ovf_sync <= {rx_ovf_sync[1:0], rx_ovf_tgl};
    end
    assign rx_overflow = rx_ovf_sync[2] ^ rx_ovf_sync[1];

    // MDIO
    wire mdio_o, mdio_oe;
    assign phy_mdio = mdio_oe ? mdio_o : 1'bz;

    mdio_master #(
        .SYS_CLK_HZ(SYS_CLK_HZ),
        .MDC_HZ(MDC_HZ)
    ) u_mdio (
        .clk        (sys_clk),
        .rst_n      (sys_rst_sync_n),
        .start      (mdio_start),
        .rw         (mdio_rw),
        .phy_addr   (mdio_phy_addr),
        .reg_addr   (mdio_reg_addr),
        .write_data (mdio_wr_data),
        .read_data  (mdio_rd_data),
        .busy       (mdio_busy),
        .done       (mdio_done),
        .mdc        (phy_mdc),
        .mdio_out   (mdio_o),
        .mdio_oe    (mdio_oe),
        .mdio_in    (phy_mdio)
    );

endmodule