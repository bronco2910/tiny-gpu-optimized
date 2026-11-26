# Microarchitecture Extensions

## Warp contexts and scheduling

`core` divides each block into `WARP_SIZE` lane groups. Each `warp_context` owns its own pipeline controller, fetcher, decoder, branch PCs/NZP registers, and lane register/LSU state. `warp_scheduler` grants one ready context per cycle using a rotating priority pointer. `scheduler.warp_ready` excludes completed contexts, fetches without a response, and warps with pending LSU requests. The core arbitrates the existing single program-memory request port between warp fetchers and inserts a low-valid cycle between accepted requests so the existing controller can distinguish consecutive requests.

## Branch divergence

`pc` exposes each lane's branch outcome. During an issued divergent branch, the active lanes split into taken and fall-through masks. The stack stores the deferred fall-through PC and mask and activates the taken mask. `JOIN` (`0xA000`) is the explicit post-dominator marker. Its first arrival saves the current mask and activates the deferred path; its second arrival merges both masks and redirects to the instruction after the marker. Nested stack entries are supported. Stack overflow is reported by `stack_full`; software must keep nesting within the configured depth.

All lane side effects are gated by the current active mask. The current instruction format has no compiler-supplied reconvergence address, so programs with divergent control flow need an explicit shared `JOIN` instruction in both paths.

## LSU request coalescing

`coalescing_controller` waits until the active lanes in one warp have presented an LSU request, then `memory_coalescer` selects an aligned segment and gathers matching lanes. The data-memory external interface transfers one segment with byte enables. Loads route response bytes to the requesting lane LSUs; stores assemble lane data and write strobes. Remaining lanes from other segments are sent as subsequent transactions. Lane acknowledgments remain asserted until each LSU drops its request, which supports delayed memory responses.

The implementation currently serializes segment transactions globally while rotating the selected external channel. It supports correctness across warps and segments, but multiple memory channels are not concurrently occupied by this coalescer.

## Test coverage

- `tb_warp_scheduler.sv`: round-robin fairness, stalled-warp skipping, and empty-ready behavior.
- `test_partial_warps.py`: final partial block/warp lane masking.
- `test_divergence.py`: lane split, deferred execution, and mask reconvergence in the integrated GPU.
- `test_divergence_nested.py` (run with `WARP_SIZE=4`): nested split/reconvergence in an integrated four-lane warp.
- `tb_divergence_stack.sv`: nested push, deferred path resume, and active-mask merge.
- `test_coalescing.py`: contiguous accesses, strided accesses, unaligned/cross-segment accesses, coalesced stores, and three-cycle delayed responses.
- `test_matadd.py` and `test_matmul.py`: original functional regressions.
