`default_nettype none
`timescale 1ns/1ns

// A core owns a block's lane state and divides it into independently scheduled
// warp contexts. Each context keeps the original fetch/decode/execute pipeline.
module core #(
    parameter DATA_MEM_ADDR_BITS = 8,
    parameter DATA_MEM_DATA_BITS = 8,
    parameter PROGRAM_MEM_ADDR_BITS = 8,
    parameter PROGRAM_MEM_DATA_BITS = 16,
    parameter THREADS_PER_BLOCK = 4,
    parameter WARP_SIZE = 2,
    parameter NUM_WARPS = (THREADS_PER_BLOCK + WARP_SIZE - 1) / WARP_SIZE,
    parameter WARP_INDEX_WIDTH = (NUM_WARPS > 1) ? $clog2(NUM_WARPS) : 1
) (
    input wire clk,
    input wire reset,
    input wire start,
    output wire done,
    input wire [7:0] block_id,
    input wire [$clog2(THREADS_PER_BLOCK):0] thread_count,

    output reg program_mem_read_valid,
    output reg [PROGRAM_MEM_ADDR_BITS-1:0] program_mem_read_address,
    input wire program_mem_read_ready,
    input wire [PROGRAM_MEM_DATA_BITS-1:0] program_mem_read_data,

    output wire [THREADS_PER_BLOCK-1:0] data_mem_read_valid,
    output wire [THREADS_PER_BLOCK-1:0] data_mem_lane_active,
    output wire [DATA_MEM_ADDR_BITS-1:0] data_mem_read_address [THREADS_PER_BLOCK-1:0],
    input wire [THREADS_PER_BLOCK-1:0] data_mem_read_ready,
    input wire [DATA_MEM_DATA_BITS-1:0] data_mem_read_data [THREADS_PER_BLOCK-1:0],
    output wire [THREADS_PER_BLOCK-1:0] data_mem_write_valid,
    output wire [DATA_MEM_ADDR_BITS-1:0] data_mem_write_address [THREADS_PER_BLOCK-1:0],
    output wire [DATA_MEM_DATA_BITS-1:0] data_mem_write_data [THREADS_PER_BLOCK-1:0],
    input wire [THREADS_PER_BLOCK-1:0] data_mem_write_ready
);
    wire [NUM_WARPS-1:0] warp_active;
    wire [NUM_WARPS-1:0] warp_ready;
    wire [NUM_WARPS-1:0] issue_enable;
    wire [NUM_WARPS-1:0] warp_done;

    wire [NUM_WARPS-1:0] fetch_valid;
    wire [PROGRAM_MEM_ADDR_BITS-1:0] fetch_address [NUM_WARPS-1:0];
    wire [NUM_WARPS-1:0] fetch_ready;
    wire [WARP_SIZE-1:0] lane_active [NUM_WARPS-1:0];

    wire [WARP_SIZE-1:0] lane_read_valid [NUM_WARPS-1:0];
    wire [DATA_MEM_ADDR_BITS-1:0] lane_read_address [NUM_WARPS-1:0][WARP_SIZE-1:0];
    wire [WARP_SIZE-1:0] lane_read_ready [NUM_WARPS-1:0];
    wire [DATA_MEM_DATA_BITS-1:0] lane_read_data [NUM_WARPS-1:0][WARP_SIZE-1:0];
    wire [WARP_SIZE-1:0] lane_write_valid [NUM_WARPS-1:0];
    wire [DATA_MEM_ADDR_BITS-1:0] lane_write_address [NUM_WARPS-1:0][WARP_SIZE-1:0];
    wire [DATA_MEM_DATA_BITS-1:0] lane_write_data [NUM_WARPS-1:0][WARP_SIZE-1:0];
    wire [WARP_SIZE-1:0] lane_write_ready [NUM_WARPS-1:0];

    warp_scheduler #(.NUM_WARPS(NUM_WARPS)) warp_scheduler_instance (
        .clk(clk),
        .reset(reset),
        .warp_active(warp_active),
        .warp_ready(warp_ready),
        .issue_enable(issue_enable),
        .selected_warp()
    );

    genvar w;
    generate
        for (w = 0; w < NUM_WARPS; w = w + 1) begin : warps
            localparam LANE_BASE = w * WARP_SIZE;
            assign warp_active[w] = (thread_count > LANE_BASE);

            warp_context #(
                .DATA_MEM_ADDR_BITS(DATA_MEM_ADDR_BITS),
                .DATA_MEM_DATA_BITS(DATA_MEM_DATA_BITS),
                .PROGRAM_MEM_ADDR_BITS(PROGRAM_MEM_ADDR_BITS),
                .PROGRAM_MEM_DATA_BITS(PROGRAM_MEM_DATA_BITS),
                .BLOCK_THREADS(THREADS_PER_BLOCK),
                .WARP_SIZE(WARP_SIZE),
                .THREAD_ID_BASE(LANE_BASE)
            ) context_instance (
                .clk(clk),
                .reset(reset),
                .start(start && warp_active[w]),
                .done(warp_done[w]),
                .block_id(block_id),
                .thread_count(thread_count),
                .issue_enable(issue_enable[w]),
                .warp_ready(warp_ready[w]),
                .data_mem_lane_active(lane_active[w]),
                .program_mem_read_valid(fetch_valid[w]),
                .program_mem_read_address(fetch_address[w]),
                .program_mem_read_ready(fetch_ready[w]),
                .program_mem_read_data(program_mem_read_data),
                .data_mem_read_valid(lane_read_valid[w]),
                .data_mem_read_address(lane_read_address[w]),
                .data_mem_read_ready(lane_read_ready[w]),
                .data_mem_read_data(lane_read_data[w]),
                .data_mem_write_valid(lane_write_valid[w]),
                .data_mem_write_address(lane_write_address[w]),
                .data_mem_write_data(lane_write_data[w]),
                .data_mem_write_ready(lane_write_ready[w])
            );

            genvar lane;
            for (lane = 0; lane < WARP_SIZE; lane = lane + 1) begin : lanes
                if (LANE_BASE + lane < THREADS_PER_BLOCK) begin : mapped_lane
                    assign data_mem_read_valid[LANE_BASE + lane] = lane_read_valid[w][lane];
                    assign data_mem_lane_active[LANE_BASE + lane] = lane_active[w][lane];
                    assign data_mem_read_address[LANE_BASE + lane] = lane_read_address[w][lane];
                    assign lane_read_ready[w][lane] = data_mem_read_ready[LANE_BASE + lane];
                    assign lane_read_data[w][lane] = data_mem_read_data[LANE_BASE + lane];
                    assign data_mem_write_valid[LANE_BASE + lane] = lane_write_valid[w][lane];
                    assign data_mem_write_address[LANE_BASE + lane] = lane_write_address[w][lane];
                    assign data_mem_write_data[LANE_BASE + lane] = lane_write_data[w][lane];
                    assign lane_write_ready[w][lane] = data_mem_write_ready[LANE_BASE + lane];
                end else begin : unused_lane
                    assign lane_read_ready[w][lane] = 1'b0;
                    assign lane_read_data[w][lane] = {DATA_MEM_DATA_BITS{1'b0}};
                    assign lane_write_ready[w][lane] = 1'b0;
                end
            end
        end
    endgenerate

    // A core retains the existing single program-memory port. The arbiter holds
    // a selected warp's request until its response, then rotates its priority.
    reg fetch_busy;
    reg fetch_drop;
    reg [WARP_INDEX_WIDTH-1:0] fetch_owner;
    reg [WARP_INDEX_WIDTH-1:0] fetch_last_owner;
    reg [WARP_INDEX_WIDTH-1:0] fetch_candidate;
    reg fetch_found;
    integer offset;
    integer candidate;
    always @* begin
        fetch_candidate = fetch_last_owner;
        fetch_found = 1'b0;
        for (offset = 1; offset <= NUM_WARPS; offset = offset + 1) begin
            candidate = (fetch_last_owner + offset) % NUM_WARPS;
            if (!fetch_found && fetch_valid[candidate]) begin
                fetch_candidate = candidate[WARP_INDEX_WIDTH-1:0];
                fetch_found = 1'b1;
            end
        end
        program_mem_read_valid = fetch_drop ? 1'b0 : (fetch_busy ? fetch_valid[fetch_owner] : fetch_found);
        program_mem_read_address = fetch_busy ? fetch_address[fetch_owner] : fetch_address[fetch_candidate];
    end

    genvar fw;
    generate
        for (fw = 0; fw < NUM_WARPS; fw = fw + 1) begin : fetch_responses
            assign fetch_ready[fw] = fetch_busy && (fetch_owner == fw) && program_mem_read_ready;
        end
    endgenerate

    always @(posedge clk) begin
        if (reset) begin
            fetch_busy <= 1'b0;
            fetch_drop <= 1'b0;
            fetch_owner <= {WARP_INDEX_WIDTH{1'b0}};
            fetch_last_owner <= {WARP_INDEX_WIDTH{1'b0}};
        end else begin
            if (fetch_busy && program_mem_read_ready) begin
                fetch_busy <= 1'b0;
                fetch_drop <= 1'b1;
                fetch_last_owner <= fetch_owner;
            end else if (fetch_drop) begin
                fetch_drop <= 1'b0;
            end else if (!fetch_busy && fetch_found) begin
                fetch_busy <= 1'b1;
                fetch_owner <= fetch_candidate;
            end
        end
    end

    assign done = (|warp_active) && (&(warp_done | ~warp_active));
endmodule
