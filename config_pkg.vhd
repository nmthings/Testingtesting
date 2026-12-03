-- Greg Stitt
-- University of Florida

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;

package config_pkg is

  constant C_NUM_CLKS         : natural  := 4;
  constant C_CLK_USER         : integer  := 1;
  constant C_CLK_DRAM         : integer  := 0;
  subtype  num_clks_range is natural range C_NUM_CLKS - 1 downto 0;
  constant C_MMAP_ADDR_WIDTH  : positive := 18;
  constant C_MMAP_DATA_WIDTH  : positive := 32;
  subtype  mmap_addr_range is natural range C_MMAP_ADDR_WIDTH - 1 downto 0;
  subtype  mmap_data_range is natural range C_MMAP_DATA_WIDTH - 1 downto 0;
  constant C_DRAM0_ADDR_WIDTH : positive := 15;
  constant C_DRAM0_DATA_WIDTH : positive := 32;
  constant C_DRAM0_SIZE_WIDTH : positive := C_DRAM0_ADDR_WIDTH + 1;
  constant C_DRAM1_ADDR_WIDTH : positive := 15;
  constant C_DRAM1_DATA_WIDTH : positive := 32;
  constant C_DRAM1_SIZE_WIDTH : positive := C_DRAM1_ADDR_WIDTH + 1;
  constant C_RAM_CLEAR_CYCLES : positive := 10;
  subtype  dram0_addr_range is natural range C_DRAM0_ADDR_WIDTH - 1 downto 0;
  subtype  dram0_data_range is natural range C_DRAM0_DATA_WIDTH - 1 downto 0;
  subtype  dram0_size_range is natural range C_DRAM0_SIZE_WIDTH - 1 downto 0;
  subtype  dram1_addr_range is natural range C_DRAM1_ADDR_WIDTH - 1 downto 0;
  subtype  dram1_data_range is natural range C_DRAM1_DATA_WIDTH - 1 downto 0;
  subtype  dram1_size_range is natural range C_DRAM1_SIZE_WIDTH - 1 downto 0;
  constant C_MAX_FIFO_DELAY   : positive := 5;

end package config_pkg;
