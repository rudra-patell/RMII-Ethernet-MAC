# RMII Ethernet MAC

A 100 Mb/s, full-duplex Ethernet MAC in Verilog for the Digilent Nexys 4 DDR (Artix-7), talking to the on-board PHY over RMII.

## Features

- **TX:** preamble and SFD, padding to the minimum frame size, FCS generation, 96-bit inter-frame gap
- **RX:** SFD detection, CRS_DV toggle handling, FCS check; frames with a bad CRC, `RX_ER`, a partial byte or fewer than 64 bytes are dropped
- **Buffering:** dual-clock store-and-forward FIFOs that release only complete, good frames
- **Management:** Clause 22 MDIO master (2 MHz MDC by default)
- **Reset:** 15 ms PHY reset, per-domain reset synchronizers

## Architecture

```mermaid
flowchart LR
    subgraph sys["User logic (sys_clk, 100 MHz)"]
        U[TX / RX / MDIO ports]
    end
    U --> TXF[frame_fifo<br/>TX] --> TX[RMII_tx<br/>clk50] --> PHY[(PHY)]
    PHY --> RX[RMII_rx<br/>clkrx] --> RXF[frame_fifo<br/>RX] --> U
    U <--> MDIO[mdio_master] <--> PHY
```

An MMCM in `eth_mac_top` derives two 50 MHz clocks from the 100 MHz input: `clk50` for transmit and `clkrx` (225° phase) for receive sampling. The PHY reference clock is `clk50` inverted through an ODDR.

## Layout

| Path                             | Contents                                     |
| -------------------------------- | -------------------------------------------- |
| `rtl/eth_mac_top.v`              | Top level: clocking, FIFOs, CDC, MDIO pin    |
| `rtl/rmii_tx.v`, `rtl/rmii_rx.v` | Transmit and receive paths                   |
| `rtl/frame_fifo.v`               | Dual-clock frame FIFO with commit and drop   |
| `rtl/crc_32.v`                   | CRC-32, 2 bits per cycle                     |
| `rtl/mdio_master.v`              | MDIO master                                  |
| `rtl/clk_rst.v`                  | PHY reset timer and reset synchronizers      |
| `tb/`                            | Self-checking testbenches and shared package |
| `constraints/nexys4ddr.xdc`      | Clock, reset and PHY pins                    |
| `scripts/create_project.tcl`     | Vivado project setup                         |

## User interface

All user ports are synchronous to `sys_clk`.

| Port                                                             | Dir | Description                                                       |
| ---------------------------------------------------------------- | --- | ----------------------------------------------------------------- |
| `sys_rst_n`                                                      | in  | Active-low board reset                                            |
| `sys_rst_sync_n`                                                 | out | Low while the MAC is in reset                                     |
| `tx_wr_en`, `tx_data[7:0]`, `tx_last`                            | in  | Write one frame byte; `tx_last` marks the final one               |
| `tx_full`, `tx_overflow`                                         | out | A write while full drops the whole frame and pulses `tx_overflow` |
| `rx_data[7:0]`, `rx_last`, `rx_empty`                            | out | First-word fall-through: data is valid while `!rx_empty`          |
| `rx_rd_en`                                                       | in  | Pop one byte                                                      |
| `rx_overflow`                                                    | out | Pulses when a received frame is dropped for lack of space         |
| `mdio_start`, `mdio_rw`                                          | in  | One-cycle start pulse; `rw` 0 = write, 1 = read                   |
| `mdio_phy_addr[4:0]`, `mdio_reg_addr[4:0]`, `mdio_wr_data[15:0]` | in  | MDIO command                                                      |
| `mdio_rd_data[15:0]`, `mdio_busy`, `mdio_done`                   | out | MDIO status and read data                                         |

### Frame format

TX, as written by the user:

```
dst MAC (6) | src MAC (6) | length (2, MSB first) | payload (length bytes)
```

- `length` must equal the payload byte count. It is not an EtherType.
- Padding and FCS are added by the MAC.

RX delivers the frame from the destination MAC onwards, **including** any padding and the 4 FCS bytes.

### Commit handshake timing

Each `frame_fifo` publishes completed frames from the write clock domain (`wr_clk`)
to the read clock domain (`rd_clk`) with a two-phase (toggle) handshake. The commit
pointer is multi-bit, so it cannot use Gray-coded pointer synchronization. Instead it
is held stable while a toggle crosses a 2-FF synchronizer, and the read side captures
it on the toggle edge. The acknowledge returns the same way.

| Quantity | `wr_clk` cycles(max) | `rd_clk` cycles (max) |
|----------|-----------------|-----------------|
| Frame visible to the reader (last byte written to `empty` low) | 1 | 4 |
| One full handshake (publish to next possible publish) | 3 | 4 |

Figures above are worst-case bounds, including up to one cycle of clock-alignment
uncertainty at each synchronizer.


A frame that ends while a handshake is in flight is not lost. The next publish
carries the latest frame boundary, so it covers all frames completed in the meantime.
There is therefore no minimum spacing between frame commits, and the design does not
depend on the clock ratio. End-to-end latency is dominated by store-and-forward
buffering, not by this handshake.

## Getting started

Create the Vivado project:

```sh
vivado -mode batch -source scripts/create_project.tcl
```

Then open `build/rmii_eth_mac.xpr`.

`eth_mac_top` is a core, not a complete board design: its user ports have no pin assignments. To generate a bitstream, instantiate it in a wrapper that drives those ports, and set that wrapper as the top.

## Simulation

| Testbench       | Covers                                                               |
| --------------- | -------------------------------------------------------------------- |
| `tb_crc32`      | CRC against a reference model, random and corrupted data             |
| `tb_frame_fifo` | Random frames, `RX_ER` drops, full and oversize handling             |
| `tb_rmii_rx`    | Length corners, CRC / `RX_ER` / partial-byte errors, CRS_DV toggling |
| `tb_rmii_tx`    | Padding corners, back-to-back gap, FCS, oversize frames              |

In Vivado, set the testbench you want as the simulation top and run behavioral simulation.

The testbenches do not run unmodified under Verilator 5.020 or Icarus 12: Verilator treats their non-blocking assignments in `initial` blocks differently, and Icarus lacks some of the SystemVerilog used. With local workarounds under Verilator, `tb_crc32`, `tb_frame_fifo` and `tb_rmii_rx` pass. `tb_rmii_tx` fails on the first issue below.

There is no testbench for `eth_mac_top`, `mdio_master` or `clk_rst`.

## Known issues and limitations

- Length-field framing only: EtherType frames (IPv4, ARP and so on) cannot be transmitted.
- Payloads over 1500 bytes are flagged on the internal `TxER` but still sent.
- No destination address filtering and no maximum length check on receive.
- 100 Mb/s full duplex only.

## AI usage

- **Testbenches:** the boilerplate code in `tb/` was mostly written with AI.
- **README and project setup:** this README, `scripts/create_project.tcl` and `.gitignore` were written by AI.

## future work

- Wrapping this module in AXI4-Lite.
- Package it as a reusable Vivado IP for use in IP Integrator block designs.

## Author

Rudra Patel
