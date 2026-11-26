from typing import List
from .logger import logger

class Memory:
    def __init__(self, dut, addr_bits, data_bits, channels, name, line_bytes=1):
        self.dut = dut
        self.addr_bits = addr_bits
        self.data_bits = data_bits
        self.memory = [0] * (2**addr_bits)
        self.channels = channels
        self.name = name
        self.line_bytes = line_bytes
        self.write_transactions = []
        self.read_transactions = []
        self.read_channels = []
        self.write_channels = []
        self._last_read_valid = [0] * channels
        self._last_write_valid = [0] * channels
        self.latency_cycles = 0
        self._read_wait = [0] * channels
        self._write_wait = [0] * channels

        self.mem_read_valid = getattr(dut, f"{name}_mem_read_valid")
        self.mem_read_address = getattr(dut, f"{name}_mem_read_address")
        self.mem_read_ready = getattr(dut, f"{name}_mem_read_ready")
        self.mem_read_data = getattr(dut, f"{name}_mem_read_data")

        if name != "program":
            self.mem_write_valid = getattr(dut, f"{name}_mem_write_valid")
            self.mem_write_address = getattr(dut, f"{name}_mem_write_address")
            self.mem_write_data = getattr(dut, f"{name}_mem_write_data")
            self.mem_write_mask = getattr(dut, f"{name}_mem_write_mask")
            self.mem_write_ready = getattr(dut, f"{name}_mem_write_ready")

    def run(self):
        mem_read_valid = [
            int(str(self.mem_read_valid.value)[i:i+1], 2)
            for i in range(0, len(str(self.mem_read_valid.value)), 1)
        ]

        mem_read_address = [
            int(str(self.mem_read_address.value)[i:i+self.addr_bits], 2)
            for i in range(0, len(str(self.mem_read_address.value)), self.addr_bits)
        ]
        mem_read_ready = [0] * self.channels
        mem_read_data = [0] * self.channels

        for i in range(self.channels):
            if mem_read_valid[i] == 1:
                if not self._last_read_valid[i]:
                    self.read_transactions.append(mem_read_address[i])
                    self.read_channels.append(i)
                    self._read_wait[i] = self.latency_cycles
                for offset in range(self.line_bytes):
                    address = mem_read_address[i] + offset
                    if address < len(self.memory):
                        mem_read_data[i] |= self.memory[address] << (offset * self.data_bits)
                if self._read_wait[i] > 0:
                    self._read_wait[i] -= 1
                    mem_read_ready[i] = 0
                else:
                    mem_read_ready[i] = 1
            else:
                mem_read_ready[i] = 0
            self._last_read_valid[i] = mem_read_valid[i]

        self.mem_read_data.value = int(''.join(format(d, f'0{self.data_bits * self.line_bytes}b') for d in mem_read_data), 2)
        self.mem_read_ready.value = int(''.join(format(r, '01b') for r in mem_read_ready), 2)

        if self.name != "program":
            mem_write_valid = [
                int(str(self.mem_write_valid.value)[i:i+1], 2)
                for i in range(0, len(str(self.mem_write_valid.value)), 1)
            ]
            mem_write_address = [
                int(str(self.mem_write_address.value)[i:i+self.addr_bits], 2)
                for i in range(0, len(str(self.mem_write_address.value)), self.addr_bits)
            ]
            mem_write_data = [
                int(str(self.mem_write_data.value)[i:i+self.data_bits*self.line_bytes], 2)
                for i in range(0, len(str(self.mem_write_data.value)), self.data_bits*self.line_bytes)
            ]
            mem_write_mask = [
                int(str(self.mem_write_mask.value)[i:i+self.line_bytes], 2)
                for i in range(0, len(str(self.mem_write_mask.value)), self.line_bytes)
            ]
            mem_write_ready = [0] * self.channels

            for i in range(self.channels):
                if mem_write_valid[i] == 1:
                    if not self._last_write_valid[i]:
                        self.write_transactions.append((mem_write_address[i], mem_write_data[i], mem_write_mask[i]))
                        self.write_channels.append(i)
                        self._write_wait[i] = self.latency_cycles
                    if self._write_wait[i] > 0:
                        self._write_wait[i] -= 1
                        mem_write_ready[i] = 0
                    else:
                        mem_write_ready[i] = 1
                        for offset in range(self.line_bytes):
                            if (mem_write_mask[i] >> offset) & 1:
                                address = mem_write_address[i] + offset
                                if address < len(self.memory):
                                    self.memory[address] = (mem_write_data[i] >> (offset * self.data_bits)) & ((1 << self.data_bits) - 1)
                else:
                    mem_write_ready[i] = 0
                self._last_write_valid[i] = mem_write_valid[i]

            self.mem_write_ready.value = int(''.join(format(w, '01b') for w in mem_write_ready), 2)

    def write(self, address, data):
        if address < len(self.memory):
            self.memory[address] = data

    def load(self, rows: List[int]):
        for address, data in enumerate(rows):
            self.write(address, data)

    def display(self, rows, decimal=True):
        logger.info("\n")
        logger.info(f"{self.name.upper()} MEMORY")
        
        table_size = (8 * 2) + 3
        logger.info("+" + "-" * (table_size - 3) + "+")

        header = "| Addr | Data "
        logger.info(header + " " * (table_size - len(header) - 1) + "|")

        logger.info("+" + "-" * (table_size - 3) + "+")
        for i, data in enumerate(self.memory):
            if i < rows:
                if decimal:
                    row = f"| {i:<4} | {data:<4}"
                    logger.info(row + " " * (table_size - len(row) - 1) + "|")
                else:
                    data_bin = format(data, f'0{16}b')
                    row = f"| {i:<4} | {data_bin} |"
                    logger.info(row + " " * (table_size - len(row) - 1) + "|")
        logger.info("+" + "-" * (table_size - 3) + "+")
