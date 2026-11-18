// Extend the public-port regression with a full-width check before saturation.
`timescale 1ns/1ps
module tb_ifft_asap_core #(parameter N = 16);
    tb_cascade_asap #(.N(N)) test();
    integer checked;
    wire [67:0] raw = {test.inverse_dc.yt_re, test.inverse_dc.yt_im,
                       test.inverse_dc.yb_re, test.inverse_dc.yb_im};

    // A DC-only spectrum becomes a constant complex time-domain frame.
    // Compare the original 17-bit values even when both port outputs clip.
    always @(posedge test.clk) begin
        if (test.rst) checked = 0;
        else if (test.dc_out_valid) begin
            if (raw !== {test.real_dc[checked/(N/2)], test.imag_dc[checked/(N/2)],
                         test.real_dc[checked/(N/2)], test.imag_dc[checked/(N/2)]})
                $fatal(1, "Raw DC output mismatch at pair %0d: got %h", checked, raw);
            checked = checked + 1;
        end
    end
endmodule

module tb_ifft_asap_core_64;
    tb_ifft_asap_core #(.N(64)) test();
endmodule
