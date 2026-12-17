`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: RUDRA (code written i here is boilerplate and mostly done by AI )
// 
// Create Date: 15.12.2026 16:46:15
// Design Name: 
// Module Name: tb_pkg
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: this is a boilerplate code written by an AI
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

package tb_pkg;
  typedef byte unsigned bytes_t[$];

  int unsigned n_checks, n_errors;

  function automatic void check(bit cond, string msg);
    n_checks++;
    if (!cond) begin
      n_errors++;
      $error("[%0t] %s", $time, msg);
    end
  endfunction

  function automatic void report(string name);
    $display("[%s] checks=%0d errors=%0d -> %s", name, n_checks, n_errors, n_errors ? "FAIL" : "PASS");
    if (n_errors) $fatal(1, "%s failed", name);
  endfunction

  // Matches crc_32: non-reflected left-shift, poly 0x04C11DB7, 2 bits/cycle (bit 1 then bit 0)
  function automatic logic [31:0] crc32_step_2b(
      logic [31:0] crc,
      logic [1:0]  d,
      logic [31:0] poly = 32'h04C11DB7
  );
    logic [31:0] s = crc;
    for (int i = 1; i >= 0; i--) begin
      s = (s[31] ^ d[i]) ? ((s << 1) ^ poly) : (s << 1);
    end
    return s;
  endfunction

  // Feeds a byte as four 2-bit chunks: [7:6], [5:4], [3:2], [1:0]
  function automatic logic [31:0] crc32_step_byte_msb2(logic [31:0] crc, logic [7:0] b);
    logic [31:0] c = crc;
    c = crc32_step_2b(c, b[7:6]);
    c = crc32_step_2b(c, b[5:4]);
    c = crc32_step_2b(c, b[3:2]);
    c = crc32_step_2b(c, b[1:0]);
    return c;
  endfunction

  function automatic logic [31:0] crc32_ref(bytes_t d);
    logic [31:0] c = 32'hFFFF_FFFF;
    foreach (d[i]) c = crc32_step_byte_msb2(c, d[i]);
    return c;
  endfunction

  function automatic bytes_t rand_frame(int min_len, int max_len);
    bytes_t f;
    repeat ($urandom_range(max_len, min_len)) f.push_back($urandom);
    return f;
  endfunction

  function automatic bytes_t pad_min(bytes_t f);
    while (f.size() < 60) f.push_back(8'h00);
    return f;
  endfunction

  function automatic bytes_t rand_corrupt(bytes_t f); // random corruptions
    bytes_t f_currpt = f;
    if(f_currpt.size() == 0) return f_currpt;

    for (int i = 0; i < f_currpt.size(); i++) begin
      if ($urandom_range(1, 0)) begin
        f_currpt[i] = f_currpt[i] ^ 8'($urandom_range(255, 1));
      end
    end

    return f_currpt;
  endfunction

  // Appends raw 32-bit CRC MSB-byte first (matches left-shift non-reflected convention)
  function automatic bytes_t with_crc_raw(bytes_t f);
    logic [31:0] c = crc32_ref(f);
    f.push_back(c[31:24]);
    f.push_back(c[23:16]);
    f.push_back(c[15:8]);
    f.push_back(c[7:0]);
    return f;
  endfunction
endpackage