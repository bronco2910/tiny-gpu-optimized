`default_nettype none
`timescale 1ns/1ns

// WARP CONTEXT
// > Owns one warp's fetch/decode/execute state and lane-local register/ALU/LSU/PC state.
module warp_context #(
    parameter DATA_MEM_ADDR_BITS = 8,
    parameter DATA_MEM_DATA_BITS = 8,
    parameter PROGRAM_MEM_ADDR_BITS = 8,
    parameter PROGRAM_MEM_DATA_BITS = 16,
    parameter BLOCK_THREADS = 4,
    parameter WARP_SIZE = 2,
    parameter THREAD_ID_BASE = 0
) (
    input wire clk,
    input wire reset,

    // Kernel Execution
    input wire start,
    output wire done,

    // Block Metadata
    input wire [7:0] block_id,
    input wire [$clog2(BLOCK_THREADS):0] thread_count,
    input wire issue_enable,
    output wire warp_ready,

    // Program Memory
    output wire program_mem_read_valid,
    output wire [PROGRAM_MEM_ADDR_BITS-1:0] program_mem_read_address,
    input reg program_mem_read_ready,
    input reg [PROGRAM_MEM_DATA_BITS-1:0] program_mem_read_data,

    // Data Memory
    output wire [WARP_SIZE-1:0] data_mem_read_valid,
    output wire [WARP_SIZE-1:0] data_mem_lane_active,
    output wire [DATA_MEM_ADDR_BITS-1:0] data_mem_read_address [WARP_SIZE-1:0],
    input wire [WARP_SIZE-1:0] data_mem_read_ready,
    input wire [DATA_MEM_DATA_BITS-1:0] data_mem_read_data [WARP_SIZE-1:0],
    output wire [WARP_SIZE-1:0] data_mem_write_valid,
    output wire [DATA_MEM_ADDR_BITS-1:0] data_mem_write_address [WARP_SIZE-1:0],
    output wire [DATA_MEM_DATA_BITS-1:0] data_mem_write_data [WARP_SIZE-1:0],
    input wire [WARP_SIZE-1:0] data_mem_write_ready
);
    // State
    reg [2:0] core_state;
    reg [2:0] fetcher_state;
    reg [15:0] instruction;

    // Intermediate Signals
    reg [7:0] current_pc;
    wire [7:0] next_pc[WARP_SIZE-1:0];
    reg [7:0] rs[WARP_SIZE-1:0];
    reg [7:0] rt[WARP_SIZE-1:0];
    reg [1:0] lsu_state[WARP_SIZE-1:0];
    wire [WARP_SIZE-1:0] lane_active;
    wire [WARP_SIZE-1:0] initial_lane_mask;
    wire [WARP_SIZE-1:0] active_mask;
    wire [WARP_SIZE-1:0] lane_branch_taken;
    wire [WARP_SIZE-1:0] taken_mask;
    wire [WARP_SIZE-1:0] fallthrough_mask;
    reg [7:0] lsu_out[WARP_SIZE-1:0];
    wire [7:0] alu_out[WARP_SIZE-1:0];
    
    // Decoded Instruction Signals
    reg [3:0] decoded_rd_address;
    reg [3:0] decoded_rs_address;
    reg [3:0] decoded_rt_address;
    reg [2:0] decoded_nzp;
    reg [7:0] decoded_immediate;
    reg decoded_join;
    wire [7:0] stack_next_pc;
    wire stack_redirect_valid;
    wire stack_empty;
    wire stack_full;

    // Decoded Control Signals
    reg decoded_reg_write_enable;           // Enable writing to a register
    reg decoded_mem_read_enable;            // Enable reading from memory
    reg decoded_mem_write_enable;           // Enable writing to memory
    reg decoded_nzp_write_enable;           // Enable writing to NZP register
    reg [1:0] decoded_reg_input_mux;        // Select input to register
    reg [1:0] decoded_alu_arithmetic_mux;   // Select arithmetic operation
    reg decoded_alu_output_mux;             // Select operation in ALU
    reg decoded_pc_mux;                     // Select source of next PC
    reg decoded_ret;

    // Fetcher
    fetcher #(
        .PROGRAM_MEM_ADDR_BITS(PROGRAM_MEM_ADDR_BITS),
        .PROGRAM_MEM_DATA_BITS(PROGRAM_MEM_DATA_BITS)
    ) fetcher_instance (
        .clk(clk),
        .reset(reset),
        .core_state(core_state),
        .current_pc(current_pc),
        .mem_read_valid(program_mem_read_valid),
        .mem_read_address(program_mem_read_address),
        .mem_read_ready(program_mem_read_ready),
        .mem_read_data(program_mem_read_data),
        .fetcher_state(fetcher_state),
        .instruction(instruction) 
    );

    // Decoder
    decoder decoder_instance (
        .clk(clk),
        .reset(reset),
        .core_state(core_state),
        .instruction(instruction),
        .decoded_rd_address(decoded_rd_address),
        .decoded_rs_address(decoded_rs_address),
        .decoded_rt_address(decoded_rt_address),
        .decoded_nzp(decoded_nzp),
        .decoded_immediate(decoded_immediate),
        .decoded_reg_write_enable(decoded_reg_write_enable),
        .decoded_mem_read_enable(decoded_mem_read_enable),
        .decoded_mem_write_enable(decoded_mem_write_enable),
        .decoded_nzp_write_enable(decoded_nzp_write_enable),
        .decoded_reg_input_mux(decoded_reg_input_mux),
        .decoded_alu_arithmetic_mux(decoded_alu_arithmetic_mux),
        .decoded_alu_output_mux(decoded_alu_output_mux),
        .decoded_pc_mux(decoded_pc_mux),
        .decoded_ret(decoded_ret),
        .decoded_join(decoded_join)
    );

    genvar lane_mask_index;
    generate
        for (lane_mask_index = 0; lane_mask_index < WARP_SIZE; lane_mask_index = lane_mask_index + 1) begin : lane_masks
            assign initial_lane_mask[lane_mask_index] = (THREAD_ID_BASE + lane_mask_index) < thread_count;
            assign lane_active[lane_mask_index] = initial_lane_mask[lane_mask_index] && active_mask[lane_mask_index];
            assign taken_mask[lane_mask_index] = lane_active[lane_mask_index] && lane_branch_taken[lane_mask_index];
            assign fallthrough_mask[lane_mask_index] = lane_active[lane_mask_index] && !lane_branch_taken[lane_mask_index];
            assign data_mem_lane_active[lane_mask_index] = lane_active[lane_mask_index];
        end
    endgenerate

    branch_divergence_stack #(
        .THREADS_PER_WARP(WARP_SIZE),
        .PC_WIDTH(8)
    ) divergence_stack (
        .clk(clk),
        .rst(reset),
        .initial_active_mask(initial_lane_mask),
        .branch_diverged(issue_enable && (core_state == 3'b101) && decoded_pc_mux && (|taken_mask) && (|fallthrough_mask)),
        .target_pc(decoded_immediate),
        .fallthrough_pc(current_pc + 1'b1),
        .taken_mask(taken_mask),
        .fallthrough_mask(fallthrough_mask),
        .join_event(issue_enable && (core_state == 3'b101) && decoded_join),
        .join_pc(current_pc),
        .redirect_consume(issue_enable && (core_state == 3'b110)),
        .next_pc(stack_next_pc),
        .redirect_valid(stack_redirect_valid),
        .active_mask(active_mask),
        .stack_empty(stack_empty),
        .stack_full(stack_full)
    );

    // Scheduler
    scheduler #(
        .THREADS_PER_BLOCK(WARP_SIZE),
    ) scheduler_instance (
        .clk(clk),
        .reset(reset),
        .start(start),
        .issue_enable(issue_enable),
        .warp_ready(warp_ready),
        .fetcher_state(fetcher_state),
        .core_state(core_state),
        .decoded_mem_read_enable(decoded_mem_read_enable),
        .decoded_mem_write_enable(decoded_mem_write_enable),
        .decoded_ret(decoded_ret),
        .lsu_state(lsu_state),
        .lane_active(lane_active),
        .stack_redirect_valid(stack_redirect_valid),
        .stack_next_pc(stack_next_pc),
        .current_pc(current_pc),
        .next_pc(next_pc),
        .done(done)
    );

    // Dedicated ALU, LSU, registers, & PC unit for each thread this core has capacity for
    genvar i;
    generate
        for (i = 0; i < WARP_SIZE; i = i + 1) begin : threads
            // ALU
            alu alu_instance (
                .clk(clk),
                .reset(reset),
                .enable(lane_active[i] && issue_enable),
                .core_state(core_state),
                .decoded_alu_arithmetic_mux(decoded_alu_arithmetic_mux),
                .decoded_alu_output_mux(decoded_alu_output_mux),
                .rs(rs[i]),
                .rt(rt[i]),
                .alu_out(alu_out[i])
            );

            // LSU
            lsu lsu_instance (
                .clk(clk),
                .reset(reset),
                .enable(lane_active[i]),
                .issue_enable(issue_enable),
                .core_state(core_state),
                .decoded_mem_read_enable(decoded_mem_read_enable),
                .decoded_mem_write_enable(decoded_mem_write_enable),
                .mem_read_valid(data_mem_read_valid[i]),
                .mem_read_address(data_mem_read_address[i]),
                .mem_read_ready(data_mem_read_ready[i]),
                .mem_read_data(data_mem_read_data[i]),
                .mem_write_valid(data_mem_write_valid[i]),
                .mem_write_address(data_mem_write_address[i]),
                .mem_write_data(data_mem_write_data[i]),
                .mem_write_ready(data_mem_write_ready[i]),
                .rs(rs[i]),
                .rt(rt[i]),
                .lsu_state(lsu_state[i]),
                .lsu_out(lsu_out[i])
            );

            // Register File
            registers #(
                .THREADS_PER_BLOCK(BLOCK_THREADS),
                .THREAD_ID(THREAD_ID_BASE + i),
                .DATA_BITS(DATA_MEM_DATA_BITS),
            ) register_instance (
                .clk(clk),
                .reset(reset),
                .enable(lane_active[i] && issue_enable),
                .block_id(block_id),
                .core_state(core_state),
                .decoded_reg_write_enable(decoded_reg_write_enable),
                .decoded_reg_input_mux(decoded_reg_input_mux),
                .decoded_rd_address(decoded_rd_address),
                .decoded_rs_address(decoded_rs_address),
                .decoded_rt_address(decoded_rt_address),
                .decoded_immediate(decoded_immediate),
                .alu_out(alu_out[i]),
                .lsu_out(lsu_out[i]),
                .rs(rs[i]),
                .rt(rt[i])
            );

            // Program Counter
            pc #(
                .DATA_MEM_DATA_BITS(DATA_MEM_DATA_BITS),
                .PROGRAM_MEM_ADDR_BITS(PROGRAM_MEM_ADDR_BITS)
            ) pc_instance (
                .clk(clk),
                .reset(reset),
                .enable(lane_active[i] && issue_enable),
                .core_state(core_state),
                .decoded_nzp(decoded_nzp),
                .decoded_immediate(decoded_immediate),
                .decoded_nzp_write_enable(decoded_nzp_write_enable),
                .decoded_pc_mux(decoded_pc_mux),
                .alu_out(alu_out[i]),
                .current_pc(current_pc),
                .next_pc(next_pc[i]),
                .branch_taken(lane_branch_taken[i])
            );
        end
    endgenerate
endmodule
