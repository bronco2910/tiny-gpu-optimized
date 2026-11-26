`default_nettype none
`timescale 1ns/1ns

// SCHEDULER
// > Manages the control flow of one warp context within a compute core
// 1. FETCH - Retrieve instruction at current program counter (PC) from program memory
// 2. DECODE - Decode the instruction into the relevant control signals
// 3. REQUEST - If we have an instruction that accesses memory, trigger the async memory requests from LSUs
// 4. WAIT - Wait for all async memory requests to resolve (if applicable)
// 5. EXECUTE - Execute computations on retrieved data from registers / memory
// 6. UPDATE - Update register values (including NZP register) and program counter
// > Each core has multiple of these schedulers and a round-robin issue arbiter.
//   Each context advances in SIMT lockstep over its active lanes.
module scheduler #(
    parameter THREADS_PER_BLOCK = 4,
) (
    input wire clk,
    input wire reset,
    input wire start,
    input wire issue_enable,
    
    // Control Signals
    input reg decoded_mem_read_enable,
    input reg decoded_mem_write_enable,
    input reg decoded_ret,

    // Memory Access State
    input reg [2:0] fetcher_state,
    input reg [1:0] lsu_state [THREADS_PER_BLOCK-1:0],
    input wire [THREADS_PER_BLOCK-1:0] lane_active,
    input wire stack_redirect_valid,
    input wire [7:0] stack_next_pc,

    // Current & Next PC
    output reg [7:0] current_pc,
    input reg [7:0] next_pc [THREADS_PER_BLOCK-1:0],

    // Execution State
    output reg [2:0] core_state,
    output reg done,
    output reg warp_ready
);
    localparam IDLE = 3'b000, // Waiting to start
        FETCH = 3'b001,       // Fetch instructions from program memory
        DECODE = 3'b010,      // Decode instructions into control signals
        REQUEST = 3'b011,     // Request data from registers or memory
        WAIT = 3'b100,        // Wait for response from memory if necessary
        EXECUTE = 3'b101,     // Execute ALU and PC calculations
        UPDATE = 3'b110,      // Update registers, NZP, and PC
        DONE = 3'b111;        // Done executing this block
    reg [7:0] selected_next_pc;

    always @* begin
        selected_next_pc = 8'b0;
        for (integer i = 0; i < THREADS_PER_BLOCK; i = i + 1)
            if (lane_active[i]) selected_next_pc = next_pc[i];
    end
    
    always @* begin
        warp_ready = (core_state != DONE);
        if (core_state == FETCH)
            warp_ready = (fetcher_state == 3'b010);
        if (core_state == WAIT) begin
            warp_ready = 1'b1;
            for (integer i = 0; i < THREADS_PER_BLOCK; i = i + 1) begin
                if (lsu_state[i] == 2'b01 || lsu_state[i] == 2'b10)
                    warp_ready = 1'b0;
            end
        end
    end

    always @(posedge clk) begin 
        if (reset) begin
            current_pc <= 0;
            core_state <= IDLE;
            done <= 0;
        end else if (issue_enable) begin
            case (core_state)
                IDLE: begin
                    // Here after reset (before kernel is launched, or after previous block has been processed)
                    if (start) begin 
                        // Start by fetching the next instruction for this block based on PC
                        core_state <= FETCH;
                    end
                end
                FETCH: begin 
                    // Move on once fetcher_state = FETCHED
                    if (fetcher_state == 3'b010) begin 
                        core_state <= DECODE;
                    end
                end
                DECODE: begin
                    // Decode is synchronous so we move on after one cycle
                    core_state <= REQUEST;
                end
                REQUEST: begin 
                    // Request is synchronous so we move on after one cycle
                    core_state <= WAIT;
                end
                WAIT: begin
                    if (warp_ready) begin
                        core_state <= EXECUTE;
                    end
                end
                EXECUTE: begin
                    // Execute is synchronous so we move on after one cycle
                    core_state <= UPDATE;
                end
                UPDATE: begin 
                    if (decoded_ret) begin 
                        // If we reach a RET instruction, this block is done executing
                        done <= 1;
                        core_state <= DONE;
                    end else begin 
                        // Divergence stack redirects split and reconverged paths;
                        // otherwise all active lanes in this path agree on next PC.
                        current_pc <= stack_redirect_valid ? stack_next_pc : selected_next_pc;

                        // Update is synchronous so we move on after one cycle
                        core_state <= FETCH;
                    end
                end
                DONE: begin 
                    // no-op
                end
            endcase
        end
    end
endmodule
