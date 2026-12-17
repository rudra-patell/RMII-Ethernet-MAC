`timescale 1ns / 1ps

module tb_crc32;
  import tb_pkg::*;

  logic        clk = 0, rst = 1, en = 0;
  logic [1:0]  data_in = '0;
  logic [31:0] crc_o;

  crc_32 dut (
    .clk     (clk),
    .rst     (rst),
    .data_in (data_in),
    .en      (en),
    .crc_out (crc_o)
  );

  always #5 clk = ~clk;
  initial begin #100ms; $fatal(1, "watchdog"); end

  task automatic reset_frame();
    @(posedge clk); rst <= 1; en <= 0; data_in <= '0;
    @(posedge clk); rst <= 0;
  endtask

  task automatic feed_byte_msb2(byte unsigned b);
    logic [1:0] chunks[4] = '{b[7:6], b[5:4], b[3:2], b[1:0]};
    foreach (chunks[k]) begin
      @(posedge clk);
      en      <= 1;
      data_in <= chunks[k];
    end
  endtask

  task automatic feed(bytes_t d);
    foreach (d[i]) feed_byte_msb2(d[i]);
    @(posedge clk);
    en      <= 0;
    data_in <= '0;
  endtask

  task automatic settle();
    @(posedge clk); #1;
  endtask

  bytes_t f, f_crpt;

  initial begin
    repeat (4) @(posedge clk);
    rst <= 0;

    repeat (100) begin
      f = rand_frame(1, 200);
      reset_frame();
      feed(f);
      settle();

      check(crc_o === crc32_ref(f),
            $sformatf("len %0d: got %08h exp %08h", f.size(), crc_o, crc32_ref(f)));

      f_crpt = rand_corrupt(f);
      reset_frame();
      feed(f_crpt);
      settle();

      check(crc_o === crc32_ref(f_crpt),
            $sformatf("crpt len %0d: got %08h exp %08h", f.size(), crc_o, crc32_ref(f_crpt)));
            
      if (f_crpt != f) begin
        check(crc_o !== crc32_ref(f),
              $sformatf("crpt should differ from clean CRC %08h, got %08h", crc32_ref(f), crc_o));
      end
    end

    report("crc_32");
    $finish;
  end
endmodule