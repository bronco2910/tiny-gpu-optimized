`timescale 1ns/1ns

module tb_divergence_stack;
    reg clk = 0;
    reg rst = 1;
    reg [3:0] initial_active_mask = 4'b1111;
    reg branch_diverged = 0;
    reg [7:0] target_pc = 0;
    reg [7:0] fallthrough_pc = 0;
    reg [3:0] taken_mask = 0;
    reg [3:0] fallthrough_mask = 0;
    reg join_event = 0;
    reg [7:0] join_pc = 0;
    reg redirect_consume = 0;
    wire [7:0] next_pc;
    wire redirect_valid;
    wire [3:0] active_mask;
    wire stack_empty;
    wire stack_full;

    always #5 clk = ~clk;

    branch_divergence_stack #(.THREADS_PER_WARP(4), .PC_WIDTH(8), .STACK_DEPTH(4)) dut (
        .clk(clk), .rst(rst), .initial_active_mask(initial_active_mask),
        .branch_diverged(branch_diverged), .target_pc(target_pc),
        .fallthrough_pc(fallthrough_pc), .taken_mask(taken_mask),
        .fallthrough_mask(fallthrough_mask), .join_event(join_event),
        .join_pc(join_pc), .redirect_consume(redirect_consume),
        .next_pc(next_pc), .redirect_valid(redirect_valid),
        .active_mask(active_mask), .stack_empty(stack_empty), .stack_full(stack_full)
    );

    task split(input [7:0] target, input [7:0] fallthrough,
               input [3:0] taken, input [3:0] deferred);
        begin
            @(negedge clk);
            branch_diverged = 1;
            target_pc = target;
            fallthrough_pc = fallthrough;
            taken_mask = taken;
            fallthrough_mask = deferred;
            @(posedge clk); #1;
            if (active_mask !== taken || next_pc !== target || !redirect_valid)
                $fatal(1, "split failed: mask=%b pc=%0d", active_mask, next_pc);
            @(negedge clk);
            branch_diverged = 0;
            redirect_consume = 1;
            @(posedge clk); #1;
            redirect_consume = 0;
        end
    endtask

    task reconverge(input [7:0] pc, input [3:0] expected_mask,
                    input [7:0] expected_pc, input expected_empty);
        begin
            @(negedge clk);
            join_event = 1;
            join_pc = pc;
            @(posedge clk); #1;
            if (active_mask !== expected_mask || next_pc !== expected_pc ||
                !redirect_valid || stack_empty !== expected_empty)
                $fatal(1, "join failed: mask=%b pc=%0d empty=%b", active_mask, next_pc, stack_empty);
            @(negedge clk); join_event = 0;
            redirect_consume = 1;
            @(posedge clk); #1;
            redirect_consume = 0;
        end
    endtask

    initial begin
        @(posedge clk); #1 rst = 0;
        split(10, 4, 4'b0011, 4'b1100);
        split(20, 11, 4'b0001, 4'b0010);
        reconverge(20, 4'b0010, 11, 0);
        reconverge(20, 4'b0011, 21, 0);
        reconverge(10, 4'b1100, 4, 0);
        reconverge(4, 4'b1111, 5, 1);
        $display("PASS: nested divergence stack saves, resumes, and merges masks");
        $finish;
    end
endmodule
