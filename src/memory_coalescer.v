// Combinational segment gatherer used by coalescing_controller. It selects
// the lowest pending lane's aligned segment and combines every pending lane
// in that same segment into one line request.
module memory_coalescer #(
    parameter THREADS_PER_WARP = 4,
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 8,
    parameter SEGMENT_BYTES = THREADS_PER_WARP,
    parameter OFFSET_WIDTH = (SEGMENT_BYTES > 1) ? $clog2(SEGMENT_BYTES) : 1
)(
    input wire [ADDR_WIDTH-1:0] thread_addresses [THREADS_PER_WARP-1:0],
    input wire [DATA_WIDTH-1:0] thread_write_data [THREADS_PER_WARP-1:0],
    input wire [THREADS_PER_WARP-1:0] pending_mask,
    output reg transaction_valid,
    output reg [ADDR_WIDTH-1:0] transaction_base_address,
    output reg [THREADS_PER_WARP-1:0] transaction_mask,
    output reg [SEGMENT_BYTES*DATA_WIDTH-1:0] transaction_write_data,
    output reg [SEGMENT_BYTES-1:0] transaction_write_mask
);
    integer i;
    integer byte_offset;
    integer aligned_address;
    reg selected;

    always @* begin
        transaction_valid = 1'b0;
        transaction_base_address = {ADDR_WIDTH{1'b0}};
        transaction_mask = {THREADS_PER_WARP{1'b0}};
        transaction_write_data = {SEGMENT_BYTES*DATA_WIDTH{1'b0}};
        transaction_write_mask = {SEGMENT_BYTES{1'b0}};
        selected = 1'b0;

        for (i = 0; i < THREADS_PER_WARP; i = i + 1) begin
            if (!selected && pending_mask[i]) begin
                aligned_address = (thread_addresses[i] / SEGMENT_BYTES) * SEGMENT_BYTES;
                transaction_base_address = aligned_address[ADDR_WIDTH-1:0];
                selected = 1'b1;
            end
        end
        transaction_valid = selected;

        if (selected) begin
            for (i = 0; i < THREADS_PER_WARP; i = i + 1) begin
                aligned_address = (thread_addresses[i] / SEGMENT_BYTES) * SEGMENT_BYTES;
                if (pending_mask[i] && aligned_address == transaction_base_address) begin
                    transaction_mask[i] = 1'b1;
                    byte_offset = thread_addresses[i] % SEGMENT_BYTES;
                    transaction_write_data[byte_offset*DATA_WIDTH +: DATA_WIDTH] = thread_write_data[i];
                    transaction_write_mask[byte_offset] = 1'b1;
                end
            end
        end
    end
endmodule
