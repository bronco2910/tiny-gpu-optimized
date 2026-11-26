# Tiny GPU Microarchitecture Extensions

This repository extends the educational [tiny-gpu](https://github.com/adam-maj/tiny-gpu) design. It keeps per-thread register files and execution units while adding independent warp contexts, SIMT divergence handling, and a segment-based LSU coalescing path.

## Warp execution

`THREADS_PER_BLOCK` remains the number of lanes in a dispatched block. `WARP_SIZE` defaults to 2. Each core creates `ceil(THREADS_PER_BLOCK / WARP_SIZE)` independent warp contexts. A context retains its PC, fetch/decode state, per-lane NZP state, LSU state, and lane registers. The round-robin issue arbiter grants one ready context at a time and skips a context while it waits for memory or an instruction response. Inactive lanes in a partially filled final warp are masked.

## Divergence and reconvergence

Each warp has an active-lane mask and a bounded reconvergence stack. A divergent branch saves its fall-through PC and mask, then executes the taken path. The ISA uses `JOIN` (`0xA000`) as an explicit reconvergence marker: both paths must reach the same `JOIN`; the first arrival runs the deferred path and the second merges the masks and continues. Software or test programs must place this marker at the control-flow join. Without compiler-provided post-dominator information, the hardware does not infer join points.

The active mask gates lane register writes, NZP updates, PC updates, and LSU requests. The stack depth defaults to eight entries per warp.

## Memory coalescing interface

The coalescer groups byte requests from one warp by aligned segment. The segment size is `WARP_SIZE` bytes. A segment transfer carries `WARP_SIZE * DATA_MEM_DATA_BITS` read or write-data bits; stores also carry `WARP_SIZE` byte enables. Loads select the byte at each requesting lane's address offset. If a warp accesses multiple segments, the controller sends them in sequence and acknowledges the lanes for each segment separately. External data-memory ports on `gpu` therefore use the widened data vectors and the `data_mem_write_mask` output.

The controller rotates transactions across configured external channels. It currently has one coalesced segment transaction in flight at a time; it preserves correctness and reduces transactions for lanes that access the same segment, but does not exploit multiple channels concurrently.

## Verification

Run the original kernels and focused RTL tests with:

```sh
make test_matadd
make test_matmul
make test_partial_warps
make test_divergence
make test_divergence_nested WARP_SIZE=4
make test_coalescing
make test_warp_scheduler
make test_divergence_stack
```

The coalescing regression checks contiguous, strided, unaligned/cross-segment, store, and delayed-response cases. The divergence integration test exercises a split and reconvergence; the stack unit test exercises nested splits.

## Credits

The base Tiny-GPU architecture was created by [Adam Maj](https://github.com/adam-maj).
