`default_nettype none
`timescale 1ns/1ns

// Round-robin issue arbiter for independent warp contexts.
module warp_scheduler #(
    parameter NUM_WARPS = 2,
    parameter WARP_INDEX_WIDTH = (NUM_WARPS > 1) ? $clog2(NUM_WARPS) : 1
) (
    input wire clk,
    input wire reset,
    input wire [NUM_WARPS-1:0] warp_active,
    input wire [NUM_WARPS-1:0] warp_ready,
    output reg [NUM_WARPS-1:0] issue_enable,
    output reg [WARP_INDEX_WIDTH-1:0] selected_warp
);
    reg [WARP_INDEX_WIDTH-1:0] last_grant;
    reg found;
    integer offset;
    integer candidate;

    always @* begin
        issue_enable = {NUM_WARPS{1'b0}};
        selected_warp = last_grant;
        found = 1'b0;
        for (offset = 1; offset <= NUM_WARPS; offset = offset + 1) begin
            candidate = (last_grant + offset) % NUM_WARPS;
            if (!found && warp_active[candidate] && warp_ready[candidate]) begin
                issue_enable[candidate] = 1'b1;
                selected_warp = candidate[WARP_INDEX_WIDTH-1:0];
                found = 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        if (reset)
            last_grant <= {WARP_INDEX_WIDTH{1'b0}};
        else if (|issue_enable)
            last_grant <= selected_warp;
    end
endmodule
