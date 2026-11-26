import cocotb
from cocotb.triggers import RisingEdge, ReadOnly
from .helpers.setup import setup
from .helpers.memory import Memory


@cocotb.test()
async def test_partially_filled_final_warp(dut):
    program_memory = Memory(dut, addr_bits=8, data_bits=16, channels=1, name="program")
    data_memory = Memory(dut, addr_bits=8, data_bits=8, channels=4, name="data", line_bytes=int(dut.WARP_SIZE.value))
    program = [
        0x50DE,  # MUL R0, %blockIdx, %blockDim
        0x300F,  # ADD R0, R0, %threadIdx
        0x9120,  # CONST R1, #32
        0x3210,  # ADD R2, R1, R0
        0x8020,  # STR R2, R0
        0xF000,  # RET
    ]

    await setup(dut, program_memory, program, data_memory, [], threads=5)
    cycles = 0
    while int(dut.done.value) != 1:
        data_memory.run()
        program_memory.run()
        await ReadOnly()
        await RisingEdge(dut.clk)
        cycles += 1
        assert cycles < 2000, "kernel did not complete"

    assert data_memory.memory[32:37] == [0, 1, 2, 3, 4]
    assert data_memory.memory[37] == 0, "inactive lane issued a store"
