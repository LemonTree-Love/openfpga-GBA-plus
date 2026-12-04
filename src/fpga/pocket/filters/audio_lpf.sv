//------------------------------------------------------------------------------
// audio_lpf.sv - "Audio Smoothing": selectable 2nd-order Butterworth low-pass
//
// GBA Direct Sound is a sample-and-hold signal at the game's mixing rate
// (often 10-21 kHz). Its images land in the audible range and are heard as
// hiss / "electric" grit. This optional low-pass removes them:
//   mode 0  Off       (bypass, filter state held at zero)
//   mode 1  Light     fc = 11 kHz
//   mode 2  Medium    fc =  8 kHz
//   mode 3  Strong    fc =  6 kHz
//
// Direct form I at fs = 48 kHz, evaluated with one multiplier: 5 MAC steps per
// channel after each sample strobe (12 clocks of the 256 available at
// 12.288 MHz). Bit-exact with scripts/plus/lpf_model.py.
//
// Fixed point: x used as x<<8 (24 bit), y state 24 bit (y * 2^8),
// coefficients Q2.16 stored as {b0, b1, b2, -a1, -a2}.
//
// Latency: the input is captured on ce and the result is ready ~12 clocks
// later, so the next stage (sampling on the following ce) sees one sample of
// delay (20.8 us).
//------------------------------------------------------------------------------

`default_nettype none

module audio_lpf (
    input  wire        clk,
    input  wire        ce,
    input  wire  [1:0] mode,       // already synchronized to clk
    input  wire [15:0] in_l,
    input  wire [15:0] in_r,
    output reg  [15:0] out_l = 16'd0,
    output reg  [15:0] out_r = 16'd0
);

    function automatic logic signed [17:0] coef(input logic [1:0] m, input logic [2:0] k);
        case ({m, k})
            // Light, 11 kHz
            {2'd1, 3'd0}: coef =  18'sd16749;
            {2'd1, 3'd1}: coef =  18'sd33498;
            {2'd1, 3'd2}: coef =  18'sd16749;
            {2'd1, 3'd3}: coef =  18'sd10057;
            {2'd1, 3'd4}: coef = -18'sd11517;
            // Medium, 8 kHz
            {2'd2, 3'd0}: coef =  18'sd10161;
            {2'd2, 3'd1}: coef =  18'sd20323;
            {2'd2, 3'd2}: coef =  18'sd10161;
            {2'd2, 3'd3}: coef =  18'sd40646;
            {2'd2, 3'd4}: coef = -18'sd15755;
            // Strong, 6 kHz
            {2'd3, 3'd0}: coef =  18'sd6398;
            {2'd3, 3'd1}: coef =  18'sd12797;
            {2'd3, 3'd2}: coef =  18'sd6398;
            {2'd3, 3'd3}: coef =  18'sd61788;
            {2'd3, 3'd4}: coef = -18'sd21845;
            default:      coef =  18'sd0;
        endcase
    endfunction

    function automatic logic signed [23:0] sat24(input logic signed [47:0] v);
        if (v > 48'sd8388607)       sat24 = 24'sd8388607;
        else if (v < -48'sd8388608) sat24 = -24'sd8388608;
        else                        sat24 = v[23:0];
    endfunction

    function automatic logic signed [15:0] sat16(input logic signed [24:0] v);
        if (v > 25'sd32767)       sat16 = 16'sd32767;
        else if (v < -25'sd32768) sat16 = -16'sd32768;
        else                      sat16 = v[15:0];
    endfunction

    // History, per channel
    logic signed [15:0] x0_l = 0, x1_l = 0, x2_l = 0;
    logic signed [15:0] x0_r = 0, x1_r = 0, x2_r = 0;
    logic signed [23:0] y1_l = 0, y2_l = 0;
    logic signed [23:0] y1_r = 0, y2_r = 0;

    logic [1:0] mode_q = 2'd0;   // mode the running computation uses
    logic       busy   = 1'b0;
    logic       ch     = 1'b0;   // 0 = left, 1 = right
    logic [2:0] k      = 3'd0;   // MAC step 0..4
    logic signed [47:0] acc = 48'sd0;

    // Operand of step k for the current channel
    logic signed [23:0] operand;
    always_comb begin
        case (k)
            3'd0:    operand = ch ? {x0_r, 8'd0} : {x0_l, 8'd0};
            3'd1:    operand = ch ? {x1_r, 8'd0} : {x1_l, 8'd0};
            3'd2:    operand = ch ? {x2_r, 8'd0} : {x2_l, 8'd0};
            3'd3:    operand = ch ? y1_r : y1_l;
            default: operand = ch ? y2_r : y2_l;
        endcase
    end

    wire signed [47:0] acc_next = acc + coef(mode_q, k) * operand;
    wire signed [23:0] y_new    = sat24((acc_next + 48'sd32768) >>> 16);
    // Round in 25 bits: y_new + 128 overflows 24 bits near full scale
    wire signed [24:0] y_round  = {y_new[23], y_new} + 25'sd128;
    wire signed [15:0] y_out    = sat16(y_round >>> 8);

    always_ff @(posedge clk) begin
        if (ce) begin
            mode_q <= mode;
            if (mode == 2'd0 || mode != mode_q) begin
                // Bypass, or the setting just changed: start again from silence
                x1_l <= 0; x2_l <= 0; y1_l <= 0; y2_l <= 0;
                x1_r <= 0; x2_r <= 0; y1_r <= 0; y2_r <= 0;
                busy <= 1'b0;
                if (mode == 2'd0) begin
                    out_l <= in_l;
                    out_r <= in_r;
                end
            end else begin
                x0_l <= in_l;
                x0_r <= in_r;
                busy <= 1'b1;
                ch   <= 1'b0;
                k    <= 3'd0;
                acc  <= 48'sd0;
            end
        end else if (busy) begin
            if (k == 3'd4) begin
                acc <= 48'sd0;
                k   <= 3'd0;
                if (!ch) begin
                    x2_l <= x1_l; x1_l <= x0_l;
                    y2_l <= y1_l; y1_l <= y_new;
                    out_l <= y_out;
                    ch <= 1'b1;
                end else begin
                    x2_r <= x1_r; x1_r <= x0_r;
                    y2_r <= y1_r; y1_r <= y_new;
                    out_r <= y_out;
                    busy <= 1'b0;
                end
            end else begin
                acc <= acc_next;
                k   <= k + 3'd1;
            end
        end
    end

endmodule

`default_nettype wire
