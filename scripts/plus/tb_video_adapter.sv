// Testbench: new video_adapter (scaler slot end-of-line word, SKIP only during DE,
// 7x9 pixel fill crop) against the original module (video_adapter_orig, the
// pre-PLUS file from git with its module renamed).
// Checks over 12 frames:
//   - HS and VS are identical to the original; DE too, except in crop frames,
//     where DE is only ever high while the original's is
//   - SKIP is only asserted while DE is high and follows the original's pattern;
//     every pixel the new module latches equals the original's on that cycle
//   - full lines latch the original's pixels 0..239; crop lines exactly 6..233
//   - the first cycle after every active line carries {slot,13'b0}; other blanking cycles are 0
//   - a slot request made mid-frame is applied only from the next vertical sync,
//     and the crop follows the slot sent during the previous frame
`timescale 1ns/1ps
module tb_video_adapter;
    reg clk_sys = 0, clk_vid = 0;
    always #5    clk_sys = ~clk_sys;     // 100 MHz
    always #59.6 clk_vid = ~clk_vid;     // ~8.39 MHz

    reg reset = 1;
    reg [15:0] paddr = 0;
    reg [17:0] pdata = 0;
    reg pwe = 0;
    reg [2:0] slot_req = 0;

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

    integer errors = 0, frames = 0, lines_eol = 0, latched_n = 0, latched_o = 0;
    integer line_n = 0, line_o = 0, first_idx = -1, last_idx = -1, gaps = 0;
    integer bad_lines = 0, crop_lines = 0, full_lines = 0, crop_frames = 0;
    reg de_prev = 0, de_o_prev = 0;
    reg [2:0] expect_slot = 0, pending = 0;
    reg expect_crop = 0;
    integer cyc = 0;

    task automatic fail(input string what);
        if (errors < 10) $display("%s at cycle %0d", what, cyc);
        errors = errors + 1;
    endtask

    always @(posedge clk_vid) begin
        if (!reset) begin
            cyc = cyc + 1;
            if (hs_n !== hs_o || vs_n !== vs_o) fail("sync mismatch");
            if (!expect_crop && de_n !== de_o) fail("DE mismatch in a full frame");
            if (de_n && !de_o) fail("DE outside the original's active area");
            if (skip_n && !de_n) fail("skip outside DE");
            if (de_n && skip_n !== skip_o) fail("skip pattern differs");
            // Index of each pixel the original latches within its line; the new
            // module must latch a contiguous run of them with the same values.
            if (de_o && !skip_o) begin
                if (de_n && !skip_n) begin
                    if (rgb_n !== rgb_o) fail("pixel mismatch");
                    if (first_idx < 0) first_idx = line_o;
                    else if (line_o != last_idx + 1) gaps = gaps + 1;
                    last_idx = line_o;
                    line_n = line_n + 1;
                    latched_n = latched_n + 1;
                end
                line_o = line_o + 1;
                latched_o = latched_o + 1;
            end
            if (de_o_prev && !de_o) begin
                if (expect_crop ? (line_n != 228 || first_idx != 6 || last_idx != 233 || gaps != 0)
                                : (line_n != 240 || first_idx != 0 || last_idx != 239 || gaps != 0)) begin
                    if (bad_lines < 5)
                        $display("bad line (crop %0d): %0d pixels, %0d..%0d, %0d gaps at cycle %0d",
                                 expect_crop, line_n, first_idx, last_idx, gaps, cyc);
                    bad_lines = bad_lines + 1;
                end
                if (expect_crop) crop_lines = crop_lines + 1; else full_lines = full_lines + 1;
                line_n = 0; line_o = 0; first_idx = -1; last_idx = -1; gaps = 0;
            end
            // end-of-line word and zero blanking, against the new module's own DE
            if (!de_n) begin
                if (de_prev) begin
                    lines_eol = lines_eol + 1;
                    if (rgb_n !== {8'd0, expect_slot, 13'd0}) begin
                        if (errors < 10) $display("EOL word %h, expected slot %0d at %0d", rgb_n, expect_slot, cyc);
                        errors = errors + 1;
                    end
                end else if (rgb_n !== 24'd0) fail("non-zero blanking");
            end
            if (vs_n) begin
                frames = frames + 1;
                expect_crop = (expect_slot == 3'd4);   // the slot sent during the frame that just ended
                if (expect_crop) crop_frames = crop_frames + 1;
                expect_slot = pending;                 // the DUT latches at this same edge
            end
            de_prev = de_n;
            de_o_prev = de_o;
        end
    end

    // frame = 228 lines * 308 dots * 2 clk_vid = 140448 clk_vid cycles
    localparam integer FRAME = 140448;
    task automatic request(input [2:0] s, input integer wait_frames);
        slot_req = s; repeat (10) @(posedge clk_vid); pending = s;
        repeat (wait_frames * FRAME) @(posedge clk_vid);
    endtask

    initial begin
        #2000 reset = 0;
        repeat (70000) @(posedge clk_vid);   // requests land mid-frame
        request(3'd4, 3);    // 7x9 fill: one frame of slot-4 words, then cropped frames
        request(3'd1, 2);    // 5:4: one more cropped frame carrying slot-1 words, then full
        request(3'd4, 2);    // crop again
        request(3'd3, 2);    // straight to Fill
        request(3'd2, 1);    // 4:3
        repeat (100000) @(posedge clk_vid);
        $display("frames %0d (crop %0d), end-of-line words %0d, latched new %0d / orig %0d",
                 frames, crop_frames, lines_eol, latched_n, latched_o);
        $display("full lines %0d, crop lines %0d, bad lines %0d, errors %0d",
                 full_lines, crop_lines, bad_lines, errors);
        if (errors == 0 && bad_lines == 0 && crop_lines >= 160 * 4 && full_lines >= 160 * 4)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end
endmodule
