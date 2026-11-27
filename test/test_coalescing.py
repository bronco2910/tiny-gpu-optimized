import cocotb
from cocotb.triggers import RisingEdge, ReadOnly
from .helpers.setup import setup
from .helpers.memory import Memory


def const(rd, imm):
    return 0x9000 | (rd << 8) | (imm & 0xFF)


async def run_access_case(dut, base, stride, initialize=False, latency=0):
    program_memory = Memory(dut, 8, 16, 1, "program")
    data_memory = Memory(dut, 8, 8, 4, "data", line_bytes=int(dut.WARP_SIZE.value))
    data_memory.latency_cycles = latency
    warp_size = int(dut.WARP_SIZE.value)
    block_size = int(dut.THREADS_PER_BLOCK.value)
    block_count = 2
    warp_groups = []
    for block in range(block_count):
        for lane_base in range(0, block_size, warp_size):
            warp_groups.append([block * block_size + lane for lane in range(lane_base, min(lane_base + warp_size, block_size))])
    expected_reads = sum(len({(base + stride * lane) // warp_size for lane in group}) for group in warp_groups)
    program = [
        0x50DE,                   # blockIdx * blockDim
        0x300F,                   # + threadIdx -> global lane index
        const(1, stride),
        0x5201,                   # R2 = R0 * R1
        const(3, base),
        0x3332,                   # R3 = base + offset
        0x7430,                   # LDR R4, [R3]
        const(5, 100),
        0x3550,                   # output address = 100 + lane index
        0x8054,                   # STR [R5], R4
        0xF000,
    ]
    if initialize:
        await setup(dut, program_memory, program, data_memory, list(range(128)), threads=8)
    else:
        dut.start.value = 0
        dut.reset.value = 1
        await RisingEdge(dut.clk)
        dut.reset.value = 0
        program_memory.load(program)
        data_memory.load(list(range(128)))
        dut.device_control_write_enable.value = 1
        dut.device_control_data.value = 8
        await RisingEdge(dut.clk)
        dut.device_control_write_enable.value = 0
        dut.start.value = 1

    cycles = 0
    while int(dut.done.value) != 1:
        data_memory.run()
        program_memory.run()
        await ReadOnly()
        await RisingEdge(dut.clk)
        cycles += 1
        assert cycles < 5000, "coalescing kernel did not complete"

    assert data_memory.memory[100:108] == [base + stride * lane for lane in range(8)], data_memory.memory[100:108]
    assert len(data_memory.read_transactions) == expected_reads, data_memory.read_transactions
    assert len(data_memory.write_transactions) == len(warp_groups), data_memory.write_transactions
    assert len(set(data_memory.read_channels)) > 1, data_memory.read_channels


@cocotb.test()
async def test_coalescing_access_patterns(dut):
    await run_access_case(dut, base=64, stride=1, initialize=True)
    await run_access_case(dut, base=64, stride=2)
    await run_access_case(dut, base=63, stride=1)
    await run_access_case(dut, base=64, stride=0)
    await run_access_case(dut, base=64, stride=1, latency=3)
