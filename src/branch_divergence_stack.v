module branch_divergence_stack #(
    parameter THREADS_PER_WARP = 4,
    parameter PC_WIDTH = 8,
    parameter STACK_DEPTH = 8,
    parameter STACK_PTR_WIDTH = (STACK_DEPTH > 1) ? $clog2(STACK_DEPTH + 1) : 1
)(
    input wire clk,
    input wire rst,
    input wire [THREADS_PER_WARP-1:0] initial_active_mask,

    // A split saves the fall-through path and begins executing the taken path.
    input wire branch_diverged,
    input wire [PC_WIDTH-1:0] target_pc,
    input wire [PC_WIDTH-1:0] fallthrough_pc,
    input wire [THREADS_PER_WARP-1:0] taken_mask,
    input wire [THREADS_PER_WARP-1:0] fallthrough_mask,

    // JOIN is an explicit post-dominator marker. The first arriving path
    // switches to the deferred path; the second merges both lane masks.
    input wire join_event,
    input wire [PC_WIDTH-1:0] join_pc,
    input wire redirect_consume,

    output reg [PC_WIDTH-1:0] next_pc,
    output reg redirect_valid,
    output reg [THREADS_PER_WARP-1:0] active_mask,
    output wire stack_empty,
    output wire stack_full
);
    reg [PC_WIDTH-1:0] deferred_pc [0:STACK_DEPTH-1];
    reg [THREADS_PER_WARP-1:0] deferred_mask [0:STACK_DEPTH-1];
    reg [THREADS_PER_WARP-1:0] arrived_mask [0:STACK_DEPTH-1];
    reg second_path [0:STACK_DEPTH-1];
    reg [STACK_PTR_WIDTH-1:0] stack_pointer;

    assign stack_empty = (stack_pointer == 0);
    assign stack_full = (stack_pointer == STACK_DEPTH);

    always @(posedge clk) begin
        if (rst) begin
            stack_pointer <= 0;
            active_mask <= initial_active_mask;
            next_pc <= 0;
            if (redirect_consume)
                redirect_valid <= 1'b0;
        end else begin
            redirect_valid <= 1'b0;

            if (branch_diverged && !stack_full) begin
                deferred_pc[stack_pointer] <= fallthrough_pc;
                deferred_mask[stack_pointer] <= fallthrough_mask;
                arrived_mask[stack_pointer] <= {THREADS_PER_WARP{1'b0}};
                second_path[stack_pointer] <= 1'b0;
                stack_pointer <= stack_pointer + 1'b1;
                active_mask <= taken_mask;
                next_pc <= target_pc;
                redirect_valid <= 1'b1;
            end else if (join_event && !stack_empty) begin
                if (!second_path[stack_pointer - 1'b1]) begin
                    arrived_mask[stack_pointer - 1'b1] <= active_mask;
                    active_mask <= deferred_mask[stack_pointer - 1'b1];
                    second_path[stack_pointer - 1'b1] <= 1'b1;
                    next_pc <= deferred_pc[stack_pointer - 1'b1];
                    redirect_valid <= 1'b1;
                end else begin
                    active_mask <= active_mask | arrived_mask[stack_pointer - 1'b1];
                    stack_pointer <= stack_pointer - 1'b1;
                    next_pc <= join_pc + 1'b1;
                    redirect_valid <= 1'b1;
                end
            end
        end
    end
endmodule
