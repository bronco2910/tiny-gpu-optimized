`timescale 1ns/1ns

module tb_warp_scheduler;
    reg clk = 0;
    reg reset = 1;
    reg [2:0] warp_active = 3'b111;
    reg [2:0] warp_ready = 3'b111;
    wire [2:0] issue_enable;
    wire [1:0] selected_warp;
    integer expected;
    integer i;

    always #5 clk = ~clk;

    warp_scheduler #(.NUM_WARPS(3)) dut (
        .clk(clk),
        .reset(reset),
        .warp_active(warp_active),
        .warp_ready(warp_ready),
        .issue_enable(issue_enable),
        .selected_warp(selected_warp)
    );

    initial begin
        @(posedge clk);
        #1 reset = 0;

        // Round robin starts after reset pointer zero, and visits each ready
        // context once before returning to the first.
        for (i = 0; i < 6; i = i + 1) begin
            expected = (i + 1) % 3;
            #1;
            if (issue_enable !== (3'b001 << expected) || selected_warp !== expected)
                $fatal(1, "RR failure at grant %0d: mask=%b selected=%0d expected=%0d", i, issue_enable, selected_warp, expected);
            @(posedge clk);
            #1;
        end

        // Warp 1 is stalled; it must receive no grant while warps 0 and 2
        // continue alternating without losing the round-robin position.
        warp_ready = 3'b101;
        expected = 2;
        for (i = 0; i < 4; i = i + 1) begin
            #1;
            if (issue_enable !== (3'b001 << expected) || selected_warp !== expected)
                $fatal(1, "stall skip failure: mask=%b selected=%0d expected=%0d", issue_enable, selected_warp, expected);
            @(posedge clk);
            #1;
            expected = (expected == 2) ? 0 : 2;
        end

        // An all-stalled set produces no issue grant.
        warp_ready = 3'b000;
        #1;
        if (issue_enable !== 3'b000)
            $fatal(1, "issued a stalled warp: %b", issue_enable);

        $display("PASS: warp scheduler fairness and stall skipping");
        $finish;
    end
endmodule
