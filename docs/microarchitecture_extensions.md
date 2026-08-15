# Microarchitecture Extensions Plan

## 1. Branch Divergence Handling (SIMT Stack)
To handle divergent paths within a warp, we will implement a hardware Reconvergence Stack.
* **State needed:** Active Mask, Target PC, Fallthrough PC.
* When a branch evaluates differently for threads in a warp, we push the fallthrough path to the stack and execute the taken path with a reduced active mask.
* Upon hitting a reconvergence point, we pop from the stack to resume the deferred threads.

## 2. Memory Coalescing Unit
* Inspect the memory requests from all active threads in a warp.
* If addresses fall within the same cache line (e.g., 64-byte or 128-byte aligned chunk), combine them into a single wide memory transaction.
* This will require an alignment checker and a transaction buffer.
