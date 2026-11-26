import cocotb
from cocotb.triggers import RisingEdge, ReadOnly
from .helpers.setup import setup
from .helpers.memory import Memory


@cocotb.test()
async def test_nested_divergence_reconverges(dut):
    program_memory = Memory(dut, 8, 16, 1, "program")
    data_memory = Memory(dut, 8, 8, 4, "data", line_bytes=int(dut.WARP_SIZE.value))
    program = [
        0x50DE,  # 0: blockIdx * blockDim
        0x300F,  # 1: + threadIdx
        0x9102,  # 2: outer condition = 2
        0x2001,  # 3: CMP R0, R1
        0x1414,  # 4: BRz outer THEN at 20
        0x9101,  # 5: inner condition = 1
        0x2001,  # 6: CMP R0, R1
        0x140A,  # 7: BRz inner THEN at 10
        0x921E,  # 8: inner ELSE: CONST R2, #30
        0x1E0C,  # 9: BRnzp inner JOIN
        0x9214,  # 10: inner THEN: CONST R2, #20
        0x1E0C,  # 11: BRnzp inner JOIN
        0xA000,  # 12: inner JOIN
        0x1E0F,  # 13: BRnzp outer JOIN
        0x0000,  # 14: NOP
        0xA000,  # 15: outer JOIN
        0x9320,  # 16: CONST R3, #32
        0x3430,  # 17: ADD R4, R3, R0
        0x8042,  # 18: STR R4, R2
        0xF000,  # 19: RET
        0x9228,  # 20: outer THEN: CONST R2, #40
        0x1E0F,  # 21: BRnzp outer JOIN
    ]

    await setup(dut, program_memory, program, data_memory, [], threads=4)
    cycles = 0
    while int(dut.done.value) != 1:
        data_memory.run()
        program_memory.run()
        await ReadOnly()
        await RisingEdge(dut.clk)
        cycles += 1
        assert cycles < 4000, "nested divergent kernel did not complete"

    assert data_memory.memory[32:36] == [30, 20, 40, 30]
