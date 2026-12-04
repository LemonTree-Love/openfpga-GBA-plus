// Testbench: new video_adapter (scaler slot end-of-line word, SKIP only during DE)
// against the original module (video_adapter_orig, extracted from git HEAD).
// Checks over 4 frames:
//   - DE, HS, VS and the latched pixels are identical to the original
//   - SKIP is only asserted while DE is high, and the latch pattern is unchanged
//   - the first cycle after every active line carries {slot,13'b0}; other blanking cycles are 0
//   - a slot request made mid-frame is applied only from the next vertical sync
`timescale 1ns/1ps
module tb_video_adapter;
    reg clk_sys = 0, clk_vid = 0;
    always #5    clk_sys = ~clk_sys;     // 100 MHz
    always #59.6 clk_vid = ~clk_vid;     // ~8.39 MHz

    reg reset = 1;
    reg [15:0] paddr = 0;
    reg [17:0] pdata = 0;
    reg pwe = 0;
    reg [1:0] slot_req = 0;

    wire [23:0] rgb_n, rgb_o;
    wire de_n, vs_n, hs_n, skip_n, de_o, vs_o, hs_o, skip_o;

    video_adapter dut (.clk_sys(clk_sys), .clk_vid(clk_vid), .reset(reset),
        .pixel_addr(paddr), .pixel_data(pdata), .pixel_we(pwe), .scaler_slot(slot_req),
        .video_rgb(rgb_n), .video_de(de_n), .video_vs(vs_n), .video_hs(hs_n), .video_skip(skip_n));
    video_adapter_orig ref0 (.clk_sys(clk_sys), .clk_vid(clk_vid), .reset(reset),
        .pixel_addr(paddr), .pixel_data(pdata), .pixel_we(pwe),
        .video_rgb(rgb_o), .video_de(de_o), .video_vs(vs_o), .video_hs(hs_o), .video_skip(skip_o));

    // Fill the framebuffer with a pattern
    integer i;
    initial begin
        for (i = 0; i < 38400; i = i + 1) begin
            @(negedge clk_sys); paddr = i[15:0]; pdata = (i * 2654435761) & 18'h3FFFF; pwe = 1;
        end
        @(negedge clk_sys); pwe = 0;
    end

    integer errors = 0, frames = 0, lines_eol = 0, latched_n = 0, latched_o = 0, line_latched = 0;
    integer bad_lines = 0;
    reg de_prev = 0;
    reg [1:0] expect_slot = 0, pending = 0;
    integer cyc = 0;

    always @(posedge clk_vid) begin
        if (!reset) begin
            cyc = cyc + 1;
            // sync and DE must match the original exactly
            if (de_n !== de_o || hs_n !== hs_o || vs_n !== vs_o) begin
                if (errors < 10) $display("sync mismatch at %0d", cyc);
                errors = errors + 1;
            end
            // SKIP only during DE; latched pixels identical to the original
            if (skip_n && !de_n) begin
                if (errors < 10) $display("skip outside DE at %0d", cyc);
                errors = errors + 1;
            end
            if (de_n && !skip_n) begin latched_n = latched_n + 1; line_latched = line_latched + 1; end
            if (de_o && !skip_o) latched_o = latched_o + 1;
            if (de_n && !skip_n && rgb_n !== rgb_o) begin
                if (errors < 10) $display("pixel mismatch at %0d", cyc);
                errors = errors + 1;
            end
            // end-of-line word and zero blanking
            if (!de_n) begin
                if (de_prev) begin
                    lines_eol = lines_eol + 1;
                    if (rgb_n !== {8'd0, 1'b0, expect_slot, 13'd0}) begin
                        if (errors < 10) $display("EOL word %h, expected slot %0d at %0d", rgb_n, expect_slot, cyc);
                        errors = errors + 1;
                    end
                    if (line_latched != 240) bad_lines = bad_lines + 1;
                    line_latched = 0;
                end else if (rgb_n !== 24'd0) begin
                    if (errors < 10) $display("non-zero blanking %h at %0d", rgb_n, cyc);
                    errors = errors + 1;
                end
            end
            if (vs_n) begin
                frames = frames + 1;
                expect_slot = pending;       // the DUT latches at this same edge
            end
            de_prev = de_n;
        end
    end

    initial begin
        #2000 reset = 0;
        // frame timing: 228 lines * 308 dots * 2 clk_vid = 140448 clk_vid cycles
        // request slot 1 in the middle of the first frame, 3 in the second, 2 in the third
        repeat (70000)  @(posedge clk_vid); slot_req = 2'd1; repeat (10) @(posedge clk_vid); pending = 2'd1;
        repeat (140448) @(posedge clk_vid); slot_req = 2'd3; repeat (10) @(posedge clk_vid); pending = 2'd3;
        repeat (140448) @(posedge clk_vid); slot_req = 2'd2; repeat (10) @(posedge clk_vid); pending = 2'd2;
        repeat (200000) @(posedge clk_vid);
        $display("frames %0d, end-of-line words %0d, latched new %0d / orig %0d, lines without 240 pixels %0d, errors %0d",
                 frames, lines_eol, latched_n, latched_o, bad_lines, errors);
        $finish;
    end
endmodule
