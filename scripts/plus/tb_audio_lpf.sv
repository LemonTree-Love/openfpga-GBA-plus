// Testbench: drives audio_lpf with vectors from lpf_vectors.py and dumps the outputs.
// Each sample: present mode/in on a ce cycle, then wait 20 clocks for the MAC sequence.
`timescale 1ns/1ps
module tb_audio_lpf;
    reg clk = 0;
    always #40 clk = ~clk;          // ~12.5 MHz, close to 12.288 MHz (timing is cycle-based anyway)

    reg ce = 0;
    reg [1:0] mode = 0;
    reg [15:0] in_l = 0, in_r = 0;
    wire [15:0] out_l, out_r;

    audio_lpf dut (.clk(clk), .ce(ce), .mode(mode), .in_l(in_l), .in_r(in_r), .out_l(out_l), .out_r(out_r));

    integer fin, fout, n, m, l, r, i, count;
    initial begin
        fin  = $fopen("lpf_in.txt", "r");
        fout = $fopen("lpf_out_rtl.txt", "w");
        count = 0;
        repeat (4) @(posedge clk);
        while (!$feof(fin)) begin
            n = $fscanf(fin, "%d %d %d\n", m, l, r);
            if (n == 3) begin
                @(negedge clk);
                mode = m[1:0]; in_l = l[15:0]; in_r = r[15:0]; ce = 1;
                @(negedge clk);
                ce = 0;
                for (i = 0; i < 20; i = i + 1) @(negedge clk);
                $fwrite(fout, "%0d %0d\n", $signed(out_l), $signed(out_r));
                count = count + 1;
            end
        end
        $fclose(fin);
        $fclose(fout);
        $display("samples: %0d", count);
        $finish;
    end
endmodule
