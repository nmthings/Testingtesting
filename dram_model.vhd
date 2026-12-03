-- Greg Stitt
-- University of Florida

-- Description:
-- The dram_model entity emulates a DRAM using block RAMs combined with delays
-- that create multi-cycle reads, in addition to counters that creates a refresh
-- period where the memory is not available for any requests.

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;
  use work.math_custom.all;

entity dram_model is
  generic (
    NUM_WORDS              : positive;
    WORD_WIDTH             : positive;
    ADDR_WIDTH             : positive;
    WR_ONLY_WHEN_READY     : boolean  := true;
    RD_ONLY_WHEN_READY     : boolean  := true;
    RD_LATENCY             : positive := 10;
    CYCLES_BETWEEN_REFRESH : positive := 100;
    CYCLES_FOR_REFRESH     : positive := 10
  );
  port (
    clk   : in    std_logic;
    rst   : in    std_logic;
    ready : out   std_logic;

    -- write port
    wr_en      : in    std_logic;
    wr_addr    : in    std_logic_vector(ADDR_WIDTH - 1 downto 0);
    wr_data    : in    std_logic_vector(WORD_WIDTH - 1 downto 0);
    wr_pending : out   std_logic;

    -- read port
    rd_en    : in    std_logic;
    rd_addr  : in    std_logic_vector(ADDR_WIDTH - 1 downto 0);
    rd_data  : out   std_logic_vector(WORD_WIDTH - 1 downto 0);
    rd_valid : out   std_logic
  );
end entity dram_model;

architecture default of dram_model is

  signal count : unsigned(bitsNeeded(CYCLES_BETWEEN_REFRESH + CYCLES_FOR_REFRESH) - 1 downto 0);

  signal ready_s       : std_logic;
  signal wr_en_s       : std_logic;
  signal rd_data_s     : std_logic_vector(WORD_WIDTH - 1 downto 0);
  signal rd_en_valid   : std_logic;
  signal rd_en_delayed : std_logic;
  signal rd_valid_s    : std_logic;

  constant ZERO_WORD    : std_logic_vector(WORD_WIDTH - 1 downto 0) := (others => '0');
  constant C1           : std_logic                                 := '1';
  constant TOTAL_CYCLES : integer                                   := CYCLES_BETWEEN_REFRESH + CYCLES_FOR_REFRESH;

begin

  u_wr_ready : if (wr_only_when_ready = true) generate
    wr_en_s <= wr_en and ready_s;
  end generate u_wr_ready;

  u_wr_any : if (wr_only_when_ready = false) generate
    wr_en_s <= wr_en;
  end generate u_wr_any;

  -- Use a block RAM to imitate a DRAM
  U_BRAM : entity work.ram(SYNC_READ)
    generic map (
      NUM_WORDS  => NUM_WORDS,
      WORD_WIDTH => WORD_WIDTH,
      ADDR_WIDTH => ADDR_WIDTH
    )
    port map (
      clk   => clk,
      wen   => wr_en_s,
      waddr => wr_addr,
      wdata => wr_data,
      raddr => rd_addr,
      rdata => rd_data_s
    );

  -- Delay read data by rd_latency
  U_RD_DELAY : entity work.delay
    generic map (
      WIDTH  => WORD_WIDTH,
      CYCLES => RD_LATENCY - 1
    )
    port map (
      clk    => clk,
      input  => rd_data_s,
      output => rd_data
    );

  u_read_anytime : if (not rd_only_when_ready) generate
    rd_en_valid <= rd_en;
  end generate u_read_anytime;

  u_read_only_when_ready : if (rd_only_when_ready) generate
    rd_en_valid <= rd_en and ready_s;
  end generate u_read_only_when_ready;

  -- Delay the read enable to account for the 1-cycle BRAM latency.
  U_RD_EN_DELAY : entity work.delay
    generic map (
      WIDTH  => 1,
      CYCLES => 1
    )
    port map (
      clk       => clk,
      input(0)  => rd_en_valid,
      output(0) => rd_en_delayed
    );

  -- Determine the valid output by delaying the same amount as the data.
  U_VALID_DELAY : entity work.delay
    generic map (
      WIDTH  => 1,
      CYCLES => RD_LATENCY - 1
    )
    port map (
      clk       => clk,
      rst       => rst,
      input(0)  => rd_en_delayed,
      output(0) => rd_valid_s
    );

  rd_valid <= rd_valid_s;
  ready_s  <= '1' when count < CYCLES_BETWEEN_REFRESH else
              '0';
  ready    <= ready_s;

  -- Counter to implement ready state
  process (clk, rst) is
  begin

    if (rst = '1') then
      count <= (others => '0');
    elsif (rising_edge(clk)) then
      count <= count + 1;

      if (count = TOTAL_CYCLES - 1) then
        count <= (others => '0');
      end if;
    end if;

  end process;

  -- Quick hack to support 1-cycle writes.
  wr_pending <= wr_en;

end architecture default;

