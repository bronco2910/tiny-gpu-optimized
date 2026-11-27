`default_nettype none
`timescale 1ns/1ns

// Groups one warp's active scalar LSU requests into aligned memory segments.
// The external side transfers one complete segment; loads are unpacked to
// their requesting lanes and stores use per-byte write strobes.
module coalescing_controller #(
    parameter ADDR_BITS = 8,
    parameter DATA_BITS = 8,
    parameter NUM_CONSUMERS = 8,
    parameter WARP_SIZE = 2,
    parameter NUM_GROUPS = 4,
    parameter GROUP_ID_WIDTH = (NUM_GROUPS > 1) ? $clog2(NUM_GROUPS) : 1,
    parameter NUM_CHANNELS = 4,
    parameter CHANNEL_INDEX_WIDTH = (NUM_CHANNELS > 1) ? $clog2(NUM_CHANNELS) : 1
) (
    input wire clk,
    input wire reset,
    input wire [NUM_CONSUMERS-1:0] consumer_active,
    input wire [GROUP_ID_WIDTH-1:0] consumer_group_id [NUM_CONSUMERS-1:0],
    input wire [NUM_CONSUMERS-1:0] consumer_read_valid,
    input wire [ADDR_BITS-1:0] consumer_read_address [NUM_CONSUMERS-1:0],
    output reg [NUM_CONSUMERS-1:0] consumer_read_ready,
    output reg [DATA_BITS-1:0] consumer_read_data [NUM_CONSUMERS-1:0],
    input wire [NUM_CONSUMERS-1:0] consumer_write_valid,
    input wire [ADDR_BITS-1:0] consumer_write_address [NUM_CONSUMERS-1:0],
    input wire [DATA_BITS-1:0] consumer_write_data [NUM_CONSUMERS-1:0],
    output reg [NUM_CONSUMERS-1:0] consumer_write_ready,

    // Read response-on-ready protocol: when mem_read_ready[channel] is high,
    // mem_read_data[channel] contains the valid response in that same cycle.
    output reg [NUM_CHANNELS-1:0] mem_read_valid,
    output reg [ADDR_BITS-1:0] mem_read_address [NUM_CHANNELS-1:0],
    input wire [NUM_CHANNELS-1:0] mem_read_ready,
    input wire [WARP_SIZE*DATA_BITS-1:0] mem_read_data [NUM_CHANNELS-1:0],
    output reg [NUM_CHANNELS-1:0] mem_write_valid,
    output reg [ADDR_BITS-1:0] mem_write_address [NUM_CHANNELS-1:0],
    output reg [WARP_SIZE*DATA_BITS-1:0] mem_write_data [NUM_CHANNELS-1:0],
    output reg [WARP_SIZE-1:0] mem_write_mask [NUM_CHANNELS-1:0],
    input wire [NUM_CHANNELS-1:0] mem_write_ready
);
    localparam IDLE = 2'b00, SEND = 2'b01, ACK_LANES = 2'b10;
    localparam SEGMENT_BYTES = WARP_SIZE;
    reg [1:0] state;
    reg active_is_write;
    reg [GROUP_ID_WIDTH-1:0] rr_group;
    reg [CHANNEL_INDEX_WIDTH-1:0] active_channel;
    reg [CHANNEL_INDEX_WIDTH-1:0] rr_channel;
    reg [NUM_CONSUMERS-1:0] remaining_mask;
    reg [NUM_CONSUMERS-1:0] served_mask;
    reg [NUM_GROUPS-1:0] group_has_request;
    reg [NUM_GROUPS-1:0] group_all_requested;
    reg [NUM_CONSUMERS-1:0] group_request_mask [NUM_GROUPS-1:0];
    reg group_write_mode [NUM_GROUPS-1:0];
    reg [GROUP_ID_WIDTH-1:0] selected_group;
    reg selected_group_valid;

    wire transaction_valid;
    wire [ADDR_BITS-1:0] transaction_base_address;
    wire [NUM_CONSUMERS-1:0] transaction_mask;
    wire [WARP_SIZE*DATA_BITS-1:0] transaction_write_data;
    wire [WARP_SIZE-1:0] transaction_write_mask;
    wire [ADDR_BITS-1:0] selected_addresses [NUM_CONSUMERS-1:0];

    integer g;
    integer c;
    integer offset;
    reg all_served_dropped;
    reg [NUM_CONSUMERS-1:0] active_group_requests;
    reg [NUM_CONSUMERS-1:0] active_group_mask;
    reg [NUM_CONSUMERS-1:0] all_active_have_request;
    reg active_group_has_read;
    reg active_group_has_write;
    integer candidate;

    always @* begin
        group_has_request = {NUM_GROUPS{1'b0}};
        group_all_requested = {NUM_GROUPS{1'b0}};
        for (g = 0; g < NUM_GROUPS; g = g + 1) begin
            group_request_mask[g] = {NUM_CONSUMERS{1'b0}};
            active_group_mask = {NUM_CONSUMERS{1'b0}};
            active_group_requests = {NUM_CONSUMERS{1'b0}};
            active_group_has_read = 1'b0;
            active_group_has_write = 1'b0;
            for (c = 0; c < NUM_CONSUMERS; c = c + 1) begin
                if (consumer_group_id[c] == g) begin
                    if (consumer_active[c]) active_group_mask[c] = 1'b1;
                    if (consumer_read_valid[c] || consumer_write_valid[c]) begin
                        active_group_requests[c] = 1'b1;
                        group_has_request[g] = 1'b1;
                        group_request_mask[g][c] = 1'b1;
                    end
                    if (consumer_read_valid[c]) active_group_has_read = 1'b1;
                    if (consumer_write_valid[c]) active_group_has_write = 1'b1;
                end
            end
            all_active_have_request = ~(active_group_mask & ~active_group_requests);
            group_all_requested[g] = group_has_request[g] && (&all_active_have_request) &&
                                     !(active_group_has_read && active_group_has_write);
            group_write_mode[g] = active_group_has_write;
        end

        selected_group = rr_group;
        selected_group_valid = 1'b0;
        for (integer search = 1; search <= NUM_GROUPS; search = search + 1) begin
            candidate = (rr_group + search) % NUM_GROUPS;
            if (!selected_group_valid && group_all_requested[candidate]) begin
                selected_group = candidate[GROUP_ID_WIDTH-1:0];
                selected_group_valid = 1'b1;
            end
        end

        all_served_dropped = 1'b1;
        for (c = 0; c < NUM_CONSUMERS; c = c + 1) begin
            if (served_mask[c] && ((active_is_write && consumer_write_valid[c]) ||
                                   (!active_is_write && consumer_read_valid[c])))
                all_served_dropped = 1'b0;
        end
    end

    genvar address_index;
    generate
        for (address_index = 0; address_index < NUM_CONSUMERS; address_index = address_index + 1) begin : select_address
            assign selected_addresses[address_index] = active_is_write ?
                consumer_write_address[address_index] : consumer_read_address[address_index];
        end
    endgenerate

    memory_coalescer #(
        .THREADS_PER_WARP(NUM_CONSUMERS),
        .ADDR_WIDTH(ADDR_BITS),
        .DATA_WIDTH(DATA_BITS),
        .SEGMENT_BYTES(SEGMENT_BYTES)
    ) coalescer (
        .thread_addresses(selected_addresses),
        .thread_write_data(consumer_write_data),
        .pending_mask(remaining_mask),
        .transaction_valid(transaction_valid),
        .transaction_base_address(transaction_base_address),
        .transaction_mask(transaction_mask),
        .transaction_write_data(transaction_write_data),
        .transaction_write_mask(transaction_write_mask)
    );

    always @* begin
        mem_read_valid = {NUM_CHANNELS{1'b0}};
        mem_write_valid = {NUM_CHANNELS{1'b0}};
        for (integer ch = 0; ch < NUM_CHANNELS; ch = ch + 1) begin
            mem_read_address[ch] = {ADDR_BITS{1'b0}};
            mem_write_address[ch] = {ADDR_BITS{1'b0}};
            mem_write_data[ch] = {WARP_SIZE*DATA_BITS{1'b0}};
            mem_write_mask[ch] = {WARP_SIZE{1'b0}};
        end
        if (state == SEND && transaction_valid) begin
            if (active_is_write) begin
                mem_write_valid[active_channel] = 1'b1;
                mem_write_address[active_channel] = transaction_base_address;
                mem_write_data[active_channel] = transaction_write_data;
                mem_write_mask[active_channel] = transaction_write_mask;
            end else begin
                mem_read_valid[active_channel] = 1'b1;
                mem_read_address[active_channel] = transaction_base_address;
            end
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            active_is_write <= 1'b0;
            rr_group <= {GROUP_ID_WIDTH{1'b0}};
            active_channel <= {CHANNEL_INDEX_WIDTH{1'b0}};
            rr_channel <= {CHANNEL_INDEX_WIDTH{1'b0}};
            remaining_mask <= {NUM_CONSUMERS{1'b0}};
            served_mask <= {NUM_CONSUMERS{1'b0}};
            consumer_read_ready <= {NUM_CONSUMERS{1'b0}};
            consumer_write_ready <= {NUM_CONSUMERS{1'b0}};
            for (integer i = 0; i < NUM_CONSUMERS; i = i + 1)
                consumer_read_data[i] <= {DATA_BITS{1'b0}};
        end else begin
            case (state)
                IDLE: begin
                    if (selected_group_valid) begin
                        active_is_write <= group_write_mode[selected_group];
                        remaining_mask <= group_request_mask[selected_group];
                        rr_group <= selected_group;
                        active_channel <= rr_channel;
                        state <= SEND;
                    end
                end
                SEND: begin
                    if (transaction_valid && ((active_is_write && mem_write_ready[active_channel]) ||
                                              (!active_is_write && mem_read_ready[active_channel]))) begin
                        active_channel <= (active_channel + 1'b1) % NUM_CHANNELS;
                        rr_channel <= (active_channel + 1'b1) % NUM_CHANNELS;
                        served_mask <= transaction_mask;
                        if (active_is_write) begin
                            for (integer i = 0; i < NUM_CONSUMERS; i = i + 1)
                                if (transaction_mask[i]) consumer_write_ready[i] <= 1'b1;
                        end else begin
                            for (integer i = 0; i < NUM_CONSUMERS; i = i + 1) begin
                                if (transaction_mask[i]) begin
                                    offset = consumer_read_address[i] % SEGMENT_BYTES;
                                    consumer_read_data[i] <= mem_read_data[active_channel][offset*DATA_BITS +: DATA_BITS];
                                    consumer_read_ready[i] <= 1'b1;
                                end
                            end
                        end
                        state <= ACK_LANES;
                    end
                end
                ACK_LANES: begin
                    if (all_served_dropped) begin
                        for (integer i = 0; i < NUM_CONSUMERS; i = i + 1) begin
                            if (served_mask[i]) begin
                                consumer_read_ready[i] <= 1'b0;
                                consumer_write_ready[i] <= 1'b0;
                            end
                        end
                        remaining_mask <= remaining_mask & ~served_mask;
                        served_mask <= {NUM_CONSUMERS{1'b0}};
                        if ((remaining_mask & ~served_mask) == {NUM_CONSUMERS{1'b0}})
                            state <= IDLE;
                        else
                            state <= SEND;
                    end
                end
            endcase
        end
    end
endmodule
