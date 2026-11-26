import cocotb
from cocotb.triggers import RisingEdge, ReadOnly
from .helpers.setup import setup
from .helpers.memory import Memory


@cocotb.test()
async def test_divergent_paths_reconverge_with_lane_masks(dut):
    program_memory = Memory(dut, addr_bits=8, data_bits=16, channels=1, name="program")
    data_memory = Memory(dut, addr_bits=8, data_bits=8, channels=4, name="data", line_bytes=int(dut.WARP_SIZE.value))
    program = [
        0x300F,  # ADD R0, R0, %threadIdx
        0x9101,  # CONST R1, #1
        0x2001,  # CMP R0, R1
        0x1406,  # BRz THEN (lane with threadIdx == 1)
        0x9220,  # ELSE: CONST R2, #32
        0x1E08,  # BRnzp JOIN
        0x920A,  # THEN: CONST R2, #10
        0x1E08,  # BRnzp JOIN
        0xA000,  # JOIN reconvergence marker
        0x9320,  # CONST R3, #32 (output base)
        0x3430,  # ADD R4, R3, R0
        0x8042,  # STR R4, R2
        0xF000,  # RET
    ]

    await setup(dut, program_memory, program, data_memory, [], threads=4)
    cycles = 0
    while int(dut.done.value) != 1:
        data_memory.run()
        program_memory.run()
        await ReadOnly()
        await RisingEdge(dut.clk)
        cycles += 1
        assert cycles < 3000, "divergent kernel did not complete"

    assert data_memory.memory[32:36] == [32, 10, 32, 32], data_memory.memory[32:36]
