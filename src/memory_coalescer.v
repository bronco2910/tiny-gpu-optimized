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
    localparam integer SEGMENT_WIDTH = $clog2(SEGMENT_BYTES) + 1;
    localparam integer ADDRESS_ARITH_WIDTH = (ADDR_WIDTH > OFFSET_WIDTH) ?
        ((ADDR_WIDTH > SEGMENT_WIDTH) ? ADDR_WIDTH : SEGMENT_WIDTH) :
        ((OFFSET_WIDTH > SEGMENT_WIDTH) ? OFFSET_WIDTH : SEGMENT_WIDTH);
    localparam [ADDRESS_ARITH_WIDTH-1:0] SEGMENT_BYTES_VALUE = SEGMENT_BYTES;

    integer i;
    wire [ADDRESS_ARITH_WIDTH-1:0] extended_addresses [THREADS_PER_WARP-1:0];
    wire [ADDRESS_ARITH_WIDTH-1:0] aligned_addresses [THREADS_PER_WARP-1:0];
    wire [ADDRESS_ARITH_WIDTH-1:0] byte_offsets [THREADS_PER_WARP-1:0];
    reg selected;

    genvar address_index;
    generate
        for (address_index = 0; address_index < THREADS_PER_WARP; address_index = address_index + 1) begin : address_math
            // Subtracting the unsigned remainder avoids widening the address
            // into a signed, fixed-width integer during segment alignment.
            assign extended_addresses[address_index] = thread_addresses[address_index];
            assign byte_offsets[address_index] = extended_addresses[address_index] % SEGMENT_BYTES_VALUE;
            assign aligned_addresses[address_index] = extended_addresses[address_index] - byte_offsets[address_index];
        end
    endgenerate

    always @* begin
        transaction_valid = 1'b0;
        transaction_base_address = {ADDR_WIDTH{1'b0}};
        transaction_mask = {THREADS_PER_WARP{1'b0}};
        transaction_write_data = {SEGMENT_BYTES*DATA_WIDTH{1'b0}};
        transaction_write_mask = {SEGMENT_BYTES{1'b0}};
        selected = 1'b0;

        for (i = 0; i < THREADS_PER_WARP; i = i + 1) begin
            if (!selected && pending_mask[i]) begin
                transaction_base_address = aligned_addresses[i];
                selected = 1'b1;
            end
        end
        transaction_valid = selected;

        if (selected) begin
            for (i = 0; i < THREADS_PER_WARP; i = i + 1) begin
                if (pending_mask[i] && aligned_addresses[i] == transaction_base_address) begin
                    transaction_mask[i] = 1'b1;
                    transaction_write_data[byte_offsets[i]*DATA_WIDTH +: DATA_WIDTH] = thread_write_data[i];
                    transaction_write_mask[byte_offsets[i]] = 1'b1;
                end
            end
        end
    end
endmodule
