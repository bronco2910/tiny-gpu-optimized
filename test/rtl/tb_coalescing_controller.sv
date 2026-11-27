`timescale 1ns/1ns

module tb_coalescing_controller #(
    parameter WARP_SIZE = 4
);
    localparam ADDR_BITS = 40;
    localparam DATA_BITS = 8;
    localparam NUM_CONSUMERS = 2 * WARP_SIZE;
    localparam NUM_GROUPS = 2;
    localparam NUM_CHANNELS = 2;
    localparam [NUM_CONSUMERS-1:0] WARP0_MASK = (1 << WARP_SIZE) - 1;
    localparam [NUM_CONSUMERS-1:0] WARP1_MASK = WARP0_MASK << WARP_SIZE;

    reg clk = 0;
    reg reset = 1;
    reg [NUM_CONSUMERS-1:0] consumer_active = 0;
    reg [0:0] consumer_group_id [NUM_CONSUMERS-1:0];
    reg [NUM_CONSUMERS-1:0] consumer_read_valid = 0;
    reg [ADDR_BITS-1:0] consumer_read_address [NUM_CONSUMERS-1:0];
    wire [NUM_CONSUMERS-1:0] consumer_read_ready;
    wire [DATA_BITS-1:0] consumer_read_data [NUM_CONSUMERS-1:0];
    reg [NUM_CONSUMERS-1:0] consumer_write_valid = 0;
    reg [ADDR_BITS-1:0] consumer_write_address [NUM_CONSUMERS-1:0];
    reg [DATA_BITS-1:0] consumer_write_data [NUM_CONSUMERS-1:0];
    wire [NUM_CONSUMERS-1:0] consumer_write_ready;
    wire [NUM_CHANNELS-1:0] mem_read_valid;
    wire [ADDR_BITS-1:0] mem_read_address [NUM_CHANNELS-1:0];
    reg [NUM_CHANNELS-1:0] mem_read_ready = 0;
    reg [WARP_SIZE*DATA_BITS-1:0] mem_read_data [NUM_CHANNELS-1:0];
    wire [NUM_CHANNELS-1:0] mem_write_valid;
    wire [ADDR_BITS-1:0] mem_write_address [NUM_CHANNELS-1:0];
    wire [WARP_SIZE*DATA_BITS-1:0] mem_write_data [NUM_CHANNELS-1:0];
    wire [WARP_SIZE-1:0] mem_write_mask [NUM_CHANNELS-1:0];
    reg [NUM_CHANNELS-1:0] mem_write_ready = 0;

    always #5 clk = ~clk;

    coalescing_controller #(
        .ADDR_BITS(ADDR_BITS), .DATA_BITS(DATA_BITS),
        .NUM_CONSUMERS(NUM_CONSUMERS), .WARP_SIZE(WARP_SIZE),
        .NUM_GROUPS(NUM_GROUPS), .GROUP_ID_WIDTH(1),
        .NUM_CHANNELS(NUM_CHANNELS)
    ) dut (
        .clk(clk), .reset(reset),
        .consumer_active(consumer_active), .consumer_group_id(consumer_group_id),
        .consumer_read_valid(consumer_read_valid), .consumer_read_address(consumer_read_address),
        .consumer_read_ready(consumer_read_ready), .consumer_read_data(consumer_read_data),
        .consumer_write_valid(consumer_write_valid), .consumer_write_address(consumer_write_address),
        .consumer_write_data(consumer_write_data), .consumer_write_ready(consumer_write_ready),
        .mem_read_valid(mem_read_valid), .mem_read_address(mem_read_address),
        .mem_read_ready(mem_read_ready), .mem_read_data(mem_read_data),
        .mem_write_valid(mem_write_valid), .mem_write_address(mem_write_address),
        .mem_write_data(mem_write_data), .mem_write_mask(mem_write_mask),
        .mem_write_ready(mem_write_ready)
    );

    integer i;
    integer byte_index;
    integer store_offset;
    integer max_offset;
    integer same_offset;
    reg [ADDR_BITS-1:0] held_address;
    reg [ADDR_BITS-1:0] max_base;
    reg [ADDR_BITS-1:0] same_base;
    reg [NUM_CONSUMERS-1:0] even_lane_mask;
    reg [NUM_CONSUMERS-1:0] odd_lane_mask;
    reg [WARP_SIZE-1:0] expected_store_mask;
    reg [WARP_SIZE*DATA_BITS-1:0] expected_store_data;
    reg [WARP_SIZE-1:0] max_store_mask;
    reg [WARP_SIZE*DATA_BITS-1:0] max_store_data;

    initial begin
        for (i = 0; i < NUM_CONSUMERS; i = i + 1) begin
            consumer_group_id[i] = (i < WARP_SIZE) ? 0 : 1;
            consumer_read_address[i] = 0;
            consumer_write_address[i] = 0;
            consumer_write_data[i] = 0;
        end
        for (i = 0; i < NUM_CHANNELS; i = i + 1)
            mem_read_data[i] = 0;

        even_lane_mask = 0;
        odd_lane_mask = 0;
        for (i = 0; i < WARP_SIZE; i = i + 1) begin
            if ((i % 2) == 0) even_lane_mask[i] = 1'b1;
            else odd_lane_mask[i] = 1'b1;
        end

        @(posedge clk); #1;
        reset = 0;

        // All lanes in warp zero read the same unaligned address. Check that
        // the request holds through backpressure and the byte fans out to all.
        consumer_active = WARP0_MASK;
        consumer_read_valid = WARP0_MASK;
        same_offset = 40'h1000000042 % WARP_SIZE;
        same_base = 40'h1000000042 - same_offset;
        for (i = 0; i < WARP_SIZE; i = i + 1)
            consumer_read_address[i] = 40'h1000000042;
        @(posedge clk); #1;
        if (mem_read_valid !== 2'b01 || mem_read_address[0] !== same_base)
            $fatal(1, "same-address read did not align to the expected segment (warp=%0d)", WARP_SIZE);
        held_address = mem_read_address[0];
        repeat (3) begin
            @(posedge clk); #1;
            if (mem_read_valid !== 2'b01 || mem_read_address[0] !== held_address)
                $fatal(1, "read request changed under backpressure (warp=%0d)", WARP_SIZE);
        end

        @(negedge clk);
        for (byte_index = 0; byte_index < WARP_SIZE; byte_index = byte_index + 1)
            mem_read_data[0][byte_index*DATA_BITS +: DATA_BITS] = 8'h11 + byte_index;
        mem_read_ready = 2'b01;
        @(posedge clk); #1;
        if (consumer_read_ready !== WARP0_MASK)
            $fatal(1, "same-address read response did not reach every lane (warp=%0d)", WARP_SIZE);
        for (i = 0; i < WARP_SIZE; i = i + 1)
            if (consumer_read_data[i] !== (8'h11 + same_offset))
                $fatal(1, "same-address lane %0d got %02x, expected offset byte", i, consumer_read_data[i]);
        @(negedge clk);
        consumer_read_valid = 0;
        mem_read_ready = 0;
        @(posedge clk); #1;
        if (consumer_read_ready[WARP_SIZE-1:0] !== 0)
            $fatal(1, "read acknowledgment did not clear after request drop");

        @(negedge clk); reset = 1;
        @(posedge clk); #1 reset = 0;

        // Stagger the first lane from the rest. All lanes in warp zero span
        // exactly two aligned segments; warp one's stores pend concurrently.
        consumer_active = {NUM_CONSUMERS{1'b1}};
        consumer_read_valid = {{WARP_SIZE{1'b0}}, {{(WARP_SIZE-1){1'b0}}, 1'b1}};
        for (i = 0; i < WARP_SIZE; i = i + 1) begin
            if ((i % 2) == 0)
                consumer_read_address[i] = 40'h1000000100 + (i / 2);
            else
                consumer_read_address[i] = 40'h1000000100 + WARP_SIZE + (i / 2);
        end
        @(posedge clk); #1;
        if (mem_read_valid !== 0 || mem_write_valid !== 0)
            $fatal(1, "controller issued before all active warp lanes arrived");

        @(negedge clk);
        for (i = 1; i < WARP_SIZE; i = i + 1)
            consumer_read_valid[i] = 1'b1;
        @(posedge clk); #1;
        if (mem_read_valid !== 2'b01 || mem_read_address[0] !== 40'h1000000100)
            $fatal(1, "first warp was not selected after skewed arrivals");

        @(negedge clk);
        consumer_write_valid = WARP1_MASK;
        expected_store_mask = 0;
        expected_store_data = 0;
        for (i = 0; i < WARP_SIZE; i = i + 1) begin
            // The last lane duplicates byte zero, testing highest-index wins.
            store_offset = (i == WARP_SIZE-1) ? 0 : i;
            consumer_write_address[WARP_SIZE+i] = 40'h1000000200 + store_offset;
            consumer_write_data[WARP_SIZE+i] = 8'h40 + i;
            expected_store_mask[store_offset] = 1'b1;
            expected_store_data[store_offset*DATA_BITS +: DATA_BITS] = 8'h40 + i;
        end

        @(negedge clk);
        for (byte_index = 0; byte_index < WARP_SIZE; byte_index = byte_index + 1) begin
            mem_read_data[0][byte_index*DATA_BITS +: DATA_BITS] = 8'hd0 + byte_index;
            mem_read_data[1][byte_index*DATA_BITS +: DATA_BITS] = 8'hb0 + byte_index;
        end
        mem_read_ready = 2'b01;
        @(posedge clk); #1;
        if (consumer_read_ready !== {{WARP_SIZE{1'b0}}, even_lane_mask[WARP_SIZE-1:0]})
            $fatal(1, "first segment response mask wrong: %b", consumer_read_ready);
        for (i = 0; i < WARP_SIZE; i = i + 1)
            if ((i % 2) == 0 && consumer_read_data[i] !== (8'hd0 + (i / 2)))
                $fatal(1, "first segment response lane %0d routed incorrectly", i);

        @(negedge clk);
        for (i = 0; i < WARP_SIZE; i = i + 2)
            consumer_read_valid[i] = 0;
        mem_read_ready = 0;
        @(posedge clk); #1;
        if (mem_read_valid !== 2'b10 || mem_read_address[1] !== 40'h1000000100 + WARP_SIZE)
            $fatal(1, "second aligned segment request incorrect");

        @(negedge clk);
        mem_read_ready = 2'b10;
        @(posedge clk); #1;
        if (consumer_read_ready !== {{WARP_SIZE{1'b0}}, odd_lane_mask[WARP_SIZE-1:0]})
            $fatal(1, "second segment response mask wrong: %b", consumer_read_ready);
        for (i = 0; i < WARP_SIZE; i = i + 1)
            if ((i % 2) == 1 && consumer_read_data[i] !== (8'hb0 + (i / 2)))
                $fatal(1, "second segment response lane %0d routed incorrectly", i);

        @(negedge clk);
        for (i = 1; i < WARP_SIZE; i = i + 2)
            consumer_read_valid[i] = 0;
        mem_read_ready = 0;
        @(posedge clk); #1;
        @(posedge clk); #1;
        if (mem_write_valid !== 2'b01 || mem_write_address[0] !== 40'h1000000200)
            $fatal(1, "pending second warp store was lost or misrouted");
        if (mem_write_mask[0] !== expected_store_mask || mem_write_data[0] !== expected_store_data)
            $fatal(1, "store mismatch: mask=%b expected=%b data=%h expected=%h",
                   mem_write_mask[0], expected_store_mask, mem_write_data[0], expected_store_data);
        repeat (3) begin
            @(posedge clk); #1;
            if (mem_write_valid !== 2'b01 || mem_write_address[0] !== 40'h1000000200 ||
                mem_write_mask[0] !== expected_store_mask || mem_write_data[0] !== expected_store_data)
                $fatal(1, "write request changed under backpressure");
        end

        @(negedge clk);
        mem_write_ready = 2'b01;
        @(posedge clk); #1;
        if (consumer_write_ready !== WARP1_MASK)
            $fatal(1, "store completion did not return to the requesting warp");
        @(negedge clk);
        consumer_write_valid = 0;
        mem_write_ready = 0;
        @(posedge clk); #1;
        if (consumer_write_ready !== 0)
            $fatal(1, "write acknowledgment did not clear after request drop");

        // Exercise the maximum 40-bit address through the controller and its
        // instantiated memory_coalescer. WARP_SIZE=4 gives segment size four,
        // base fffffffffc, and byte offset three as required.
        @(negedge clk); reset = 1;
        @(posedge clk); #1 reset = 0;
        consumer_active = {{(NUM_CONSUMERS-1){1'b0}}, 1'b1};
        consumer_write_valid = {{(NUM_CONSUMERS-1){1'b0}}, 1'b1};
        consumer_write_address[0] = 40'hffffffffff;
        consumer_write_data[0] = 8'ha5;
        max_offset = 40'hffffffffff % WARP_SIZE;
        max_base = 40'hffffffffff - max_offset;
        max_store_mask = 0;
        max_store_data = 0;
        max_store_mask[max_offset] = 1'b1;
        max_store_data[max_offset*DATA_BITS +: DATA_BITS] = 8'ha5;
        @(posedge clk); #1;
        if (mem_write_valid !== 2'b01 || mem_write_address[0] !== max_base)
            $fatal(1, "maximum-address store aligned incorrectly for warp size %0d", WARP_SIZE);
        if (dut.transaction_mask !== {{(NUM_CONSUMERS-1){1'b0}}, 1'b1})
            $fatal(1, "maximum-address lane missing from transaction mask");
        if (mem_write_mask[0] !== max_store_mask || mem_write_data[0] !== max_store_data)
            $fatal(1, "maximum-address store byte position or enable incorrect");
        if (WARP_SIZE == 4 && max_base !== 40'hfffffffffc)
            $fatal(1, "four-byte segment base was %h, expected fffffffffc", max_base);
        @(negedge clk);
        mem_write_ready = 2'b01;
        @(posedge clk); #1;
        if (consumer_write_ready[0] !== 1'b1)
            $fatal(1, "maximum-address store completion did not return to lane zero");
        @(negedge clk);
        consumer_write_valid = 0;
        mem_write_ready = 0;
        @(posedge clk); #1;

        @(negedge clk); reset = 1;
        @(posedge clk); #1 reset = 0;
        consumer_active = {{(NUM_CONSUMERS-1){1'b0}}, 1'b1};
        consumer_read_valid = {{(NUM_CONSUMERS-1){1'b0}}, 1'b1};
        consumer_read_address[0] = 40'hffffffffff;
        for (byte_index = 0; byte_index < WARP_SIZE; byte_index = byte_index + 1)
            mem_read_data[0][byte_index*DATA_BITS +: DATA_BITS] = 8'hc0 + byte_index;
        @(posedge clk); #1;
        if (mem_read_valid !== 2'b01 || mem_read_address[0] !== max_base)
            $fatal(1, "maximum-address read aligned incorrectly for warp size %0d", WARP_SIZE);
        if (dut.transaction_mask !== {{(NUM_CONSUMERS-1){1'b0}}, 1'b1})
            $fatal(1, "maximum-address read lane missing from transaction mask");
        @(negedge clk);
        mem_read_ready = 2'b01;
        @(posedge clk); #1;
        if (consumer_read_ready[0] !== 1'b1 || consumer_read_data[0] !== (8'hc0 + max_offset))
            $fatal(1, "maximum-address read response not routed from byte offset %0d", max_offset);
        if (WARP_SIZE == 4 && max_offset != 3)
            $fatal(1, "four-byte segment offset was %0d, expected 3", max_offset);

        $display("PASS: coalescer corner cases at WARP_SIZE=%0d", WARP_SIZE);
        $finish;
    end
endmodule
