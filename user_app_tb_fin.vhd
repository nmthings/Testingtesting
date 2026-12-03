
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.config_pkg.all;
use work.user_pkg.all;
use work.math_custom.all;

entity user_app_tb is
end entity user_app_tb;

architecture behavior of user_app_tb is

  ------------------------------------------------------------------
  -- 1. TESTBENCH CONSTANTS
  ------------------------------------------------------------------

  constant CLK_PERIOD : time := 10 ns;

  constant TEST_SIGNAL_SIZE : positive := 257;

  constant TEST_OUTPUT_SIZE : positive :=
    TEST_SIGNAL_SIZE + C_KERNEL_SIZE - 1;

  -- Read DMA delivers an extra half-word for odd sizes.
  constant DMA_READ_SIZE : positive :=
    TEST_SIGNAL_SIZE + (TEST_SIGNAL_SIZE mod 2);

  constant MAX_CYCLES : positive := 20000;

  ------------------------------------------------------------------
  -- 2. TEST DATA TYPES
  ------------------------------------------------------------------

  type integer_array is array(natural range <>) of
    natural range 0 to 65535;

  ------------------------------------------------------------------
  -- 3. GENERATE INPUT SIGNAL
  ------------------------------------------------------------------

  function generate_signal return integer_array is

    variable result : integer_array(
      0 to TEST_SIGNAL_SIZE-1
    );

  begin

    for i in result'range loop

      result(i) := (i mod 31) + 1;

    end loop;

    -- Large values to test output saturation.
    result(20) := 65535;
    result(21) := 65535;

    return result;

  end function;

  ------------------------------------------------------------------
  -- 4. GENERATE KERNEL
  ------------------------------------------------------------------

  function generate_kernel return integer_array is

    variable result : integer_array(
      0 to C_KERNEL_SIZE-1
    ) := (others => 0);

  begin

    -- Non-symmetric kernel to detect ordering errors.
    result(0) := 1;
    result(1) := 2;
    result(2) := 3;
    result(3) := 4;

    -- Test the last kernel position.
    result(C_KERNEL_SIZE-1) := 5;

    return result;

  end function;

  constant INPUT_SIGNAL : integer_array(
    0 to TEST_SIGNAL_SIZE-1
  ) := generate_signal;

  constant KERNEL : integer_array(
    0 to C_KERNEL_SIZE-1
  ) := generate_kernel;

  ------------------------------------------------------------------
  -- 5. REFERENCE CONVOLUTION FUNCTION
  ------------------------------------------------------------------

  function expected_convolution(
    output_index : natural
  ) return std_logic_vector is

    variable accumulator : unsigned(38 downto 0);
    variable product     : unsigned(31 downto 0);
    variable signal_index : integer;

  begin

    accumulator := (others => '0');

    for k in 0 to C_KERNEL_SIZE-1 loop

      signal_index := integer(output_index) - k;

      if signal_index >= 0 and
         signal_index < TEST_SIGNAL_SIZE then

        product :=
          to_unsigned(INPUT_SIGNAL(signal_index), 16)
          *
          to_unsigned(KERNEL(k), 16);

        accumulator :=
          accumulator + resize(product, 39);

      end if;

    end loop;

    -- Saturate to 16 bits.
    if accumulator > to_unsigned(65535, 39) then

      return x"FFFF";

    else

      return std_logic_vector(
        accumulator(15 downto 0)
      );

    end if;

  end function;

  ------------------------------------------------------------------
  -- 6. CLOCK AND RESET
  ------------------------------------------------------------------

  signal clk : std_logic := '0';
  signal rst : std_logic := '1';

  signal simulation_finished : boolean := false;

  ------------------------------------------------------------------
  -- 7. MEMORY MAP SIGNALS
  ------------------------------------------------------------------

  signal mmap_wr_en : std_logic := '0';

  signal mmap_wr_addr :
    std_logic_vector(MMAP_ADDR_RANGE) :=
    (others => '0');

  signal mmap_wr_data :
    std_logic_vector(MMAP_DATA_RANGE) :=
    (others => '0');

  signal mmap_rd_en : std_logic := '0';

  signal mmap_rd_addr :
    std_logic_vector(MMAP_ADDR_RANGE) :=
    (others => '0');

  signal mmap_rd_data :
    std_logic_vector(MMAP_DATA_RANGE);

  ------------------------------------------------------------------
  -- 8. READ DMA SIGNALS
  ------------------------------------------------------------------

  signal ram0_rd_rd_en : std_logic;
  signal ram0_rd_go    : std_logic;
  signal ram0_rd_valid : std_logic := '0';

  signal ram0_rd_data :
    std_logic_vector(RAM0_RD_DATA_RANGE) :=
    (others => '0');

  signal ram0_rd_addr :
    std_logic_vector(RAM0_ADDR_RANGE);

  signal ram0_rd_size :
    std_logic_vector(RAM0_RD_SIZE_RANGE);

  signal ram0_rd_done : std_logic := '0';

  ------------------------------------------------------------------
  -- 9. WRITE DMA SIGNALS
  ------------------------------------------------------------------

  signal ram1_wr_ready : std_logic := '0';
  signal ram1_wr_go    : std_logic;
  signal ram1_wr_valid : std_logic;

  signal ram1_wr_data :
    std_logic_vector(RAM1_WR_DATA_RANGE);

  signal ram1_wr_addr :
    std_logic_vector(RAM1_ADDR_RANGE);

  signal ram1_wr_size :
    std_logic_vector(RAM1_WR_SIZE_RANGE);

  signal ram1_wr_done : std_logic := '0';

  ------------------------------------------------------------------
  -- 10. TESTBENCH CONTROL SIGNALS
  ------------------------------------------------------------------

  signal read_active  : std_logic := '0';
  signal write_active : std_logic := '0';

  signal read_index : natural range
    0 to DMA_READ_SIZE := 0;

  signal write_index : natural range
    0 to TEST_OUTPUT_SIZE := 0;

  signal cycle_count : natural := 0;

  signal error_count : natural := 0;

  signal saturation_count : natural := 0;

  signal read_stall_count  : natural := 0;
  signal write_stall_count : natural := 0;

  signal write_delay : natural range 0 to 10 := 0;

  signal write_done_generated : std_logic := '0';

  ------------------------------------------------------------------
  -- 11. MEMORY MAP WRITE PROCEDURE
  ------------------------------------------------------------------

  procedure mmap_write(

    signal clk_s : in std_logic;

    signal wr_en_s : out std_logic;

    signal wr_addr_s : out
      std_logic_vector(MMAP_ADDR_RANGE);

    signal wr_data_s : out
      std_logic_vector(MMAP_DATA_RANGE);

    constant address : in
      std_logic_vector(MMAP_ADDR_RANGE);

    constant value : in natural

  ) is

  begin

    wait until falling_edge(clk_s);

    wr_en_s   <= '1';
    wr_addr_s <= address;

    wr_data_s <= std_logic_vector(
      to_unsigned(value, C_MMAP_DATA_WIDTH)
    );

    wait until rising_edge(clk_s);
    wait until falling_edge(clk_s);

    wr_en_s <= '0';

  end procedure;

  ------------------------------------------------------------------
  -- 12. MEMORY MAP READ PROCEDURE
  ------------------------------------------------------------------

  procedure mmap_read(

    signal clk_s : in std_logic;

    signal rd_en_s : out std_logic;

    signal rd_addr_s : out
      std_logic_vector(MMAP_ADDR_RANGE);

    signal rd_data_s : in
      std_logic_vector(MMAP_DATA_RANGE);

    constant address : in
      std_logic_vector(MMAP_ADDR_RANGE);

    variable value : out
      std_logic_vector(MMAP_DATA_RANGE)

  ) is

  begin

    wait until falling_edge(clk_s);

    rd_en_s   <= '1';
    rd_addr_s <= address;

    wait until rising_edge(clk_s);

    -- Allow registered memory-map data to update.
    wait for 1 ns;

    value := rd_data_s;

    wait until falling_edge(clk_s);

    rd_en_s <= '0';

  end procedure;

begin

  ------------------------------------------------------------------
  -- 13. CLOCK GENERATOR
  ------------------------------------------------------------------

  clk <= not clk after CLK_PERIOD/2
    when not simulation_finished
    else '0';

  ------------------------------------------------------------------
  -- 14. DEVICE UNDER TEST
  ------------------------------------------------------------------

  U_DUT : entity work.user_app
    port map (

      clk => clk,
      rst => rst,

      -- Memory map
      mmap_wr_en   => mmap_wr_en,
      mmap_wr_addr => mmap_wr_addr,
      mmap_wr_data => mmap_wr_data,

      mmap_rd_en   => mmap_rd_en,
      mmap_rd_addr => mmap_rd_addr,
      mmap_rd_data => mmap_rd_data,

      -- Read DMA
      ram0_rd_rd_en => ram0_rd_rd_en,
      ram0_rd_go    => ram0_rd_go,
      ram0_rd_valid => ram0_rd_valid,
      ram0_rd_data  => ram0_rd_data,
      ram0_rd_addr  => ram0_rd_addr,
      ram0_rd_size  => ram0_rd_size,
      ram0_rd_done  => ram0_rd_done,

      -- Unused debug inputs
      debug_ram0_rd_count =>
        (others => '0'),

      debug_ram0_rd_start_addr =>
        (others => '0'),

      debug_ram0_rd_addr =>
        (others => '0'),

      debug_ram0_rd_size =>
        (others => '0'),

      debug_ram0_rd_prog_full => '0',
      debug_ram0_rd_empty     => '0',

      -- Write DMA
      ram1_wr_ready => ram1_wr_ready,
      ram1_wr_go    => ram1_wr_go,
      ram1_wr_valid => ram1_wr_valid,
      ram1_wr_data  => ram1_wr_data,
      ram1_wr_addr  => ram1_wr_addr,
      ram1_wr_size  => ram1_wr_size,
      ram1_wr_done  => ram1_wr_done

    );

  ------------------------------------------------------------------
  -- 15. CYCLE COUNTER
  ------------------------------------------------------------------

  process(clk)
  begin

    if rising_edge(clk) then

      if rst = '1' then

        cycle_count <= 0;

      else

        cycle_count <= cycle_count + 1;

      end if;

    end if;

  end process;

  ------------------------------------------------------------------
  -- 16. READ DMA DATA GENERATION
  ------------------------------------------------------------------

  -- Introduce periodic read DMA stalls.

  ram0_rd_valid <= '1' when

    read_active = '1' and
    read_index < DMA_READ_SIZE and
    cycle_count mod 7 /= 0 and
    cycle_count mod 7 /= 1

    else '0';

  process(read_index, read_active)
  begin

    ram0_rd_data <= (others => '0');

    if read_active = '1' then

      if read_index < TEST_SIGNAL_SIZE then

        ram0_rd_data <= std_logic_vector(
          to_unsigned(
            INPUT_SIGNAL(read_index),
            C_RAM0_RD_DATA_WIDTH
          )
        );

      elsif read_index < DMA_READ_SIZE then

        -- Deliberately nonzero extra half-word.
        -- The DUT must discard this value.
        ram0_rd_data <= x"FFFF";

      end if;

    end if;

  end process;

  ------------------------------------------------------------------
  -- 17. READ DMA EMULATOR
  ------------------------------------------------------------------

  process(clk)
  begin

    if rising_edge(clk) then

      if rst = '1' then

        read_active      <= '0';
        read_index       <= 0;
        ram0_rd_done     <= '0';
        read_stall_count <= 0;

      else

        ram0_rd_done <= '0';

        if ram0_rd_go = '1' then

          assert ram0_rd_addr =
            (ram0_rd_addr'range => '0')

            report "ERROR: Read DMA address is not zero"
            severity failure;

          assert to_integer(unsigned(ram0_rd_size))
            = TEST_SIGNAL_SIZE

            report "ERROR: Incorrect read DMA size"
            severity failure;

          read_active <= '1';
          read_index  <= 0;

          report "Read DMA started";

        elsif read_active = '1' then

          if ram0_rd_valid = '0' then

            read_stall_count <= read_stall_count + 1;

          end if;

          if ram0_rd_valid = '1' and
             ram0_rd_rd_en = '1' then

            read_index <= read_index + 1;

            if read_index = DMA_READ_SIZE-1 then

              read_active  <= '0';
              ram0_rd_done <= '1';

              report "Read DMA completed";

            end if;

          end if;

        end if;

      end if;

    end if;

  end process;

  ------------------------------------------------------------------
  -- 18. WRITE DMA BACKPRESSURE
  ------------------------------------------------------------------

  -- Introduce periodic write DMA stalls.
  -- The DUT must hold its output while ready is low.

  ram1_wr_ready <= '1' when

    write_active = '1' and
    write_index < TEST_OUTPUT_SIZE and
    cycle_count mod 11 >= 4

    else '0';

  ------------------------------------------------------------------
  -- 19. WRITE DMA EMULATOR AND SCOREBOARD
  ------------------------------------------------------------------

  process(clk)

    variable expected_data :
      std_logic_vector(RAM1_WR_DATA_RANGE);

  begin

    if rising_edge(clk) then

      if rst = '1' then

        write_active         <= '0';
        write_index          <= 0;
        ram1_wr_done         <= '0';
        error_count          <= 0;
        saturation_count     <= 0;
        write_stall_count    <= 0;
        write_delay          <= 0;
        write_done_generated <= '0';

      else

        ram1_wr_done <= '0';

        ------------------------------------------------------------
        -- Start write DMA
        ------------------------------------------------------------

        if ram1_wr_go = '1' then

          assert ram1_wr_addr =
            (ram1_wr_addr'range => '0')

            report "ERROR: Write DMA address is not zero"
            severity failure;

          assert to_integer(unsigned(ram1_wr_size))
            = TEST_OUTPUT_SIZE

            report "ERROR: Incorrect write DMA size"
            severity failure;

          write_active         <= '1';
          write_index          <= 0;
          write_delay          <= 0;
          write_done_generated <= '0';

          report "Write DMA started";

        elsif write_active = '1' then

          ----------------------------------------------------------
          -- Count stalled output cycles
          ----------------------------------------------------------

          if ram1_wr_valid = '1' and
             ram1_wr_ready = '0' then

            write_stall_count <= write_stall_count + 1;

          end if;

          ----------------------------------------------------------
          -- Check each accepted output
          ----------------------------------------------------------

          if ram1_wr_valid = '1' and
             ram1_wr_ready = '1' then

            assert write_index < TEST_OUTPUT_SIZE

              report "ERROR: Too many convolution outputs"
              severity failure;

            expected_data :=
              expected_convolution(write_index);

            if ram1_wr_data /= expected_data then

              error_count <= error_count + 1;

              report
                "ERROR: Output " &
                integer'image(write_index) &
                " received " &
                integer'image(
                  to_integer(unsigned(ram1_wr_data))
                ) &
                " expected " &
                integer'image(
                  to_integer(unsigned(expected_data))
                )

                severity error;

            else

              report
                "PASS: Output " &
                integer'image(write_index) &
                " = " &
                integer'image(
                  to_integer(unsigned(ram1_wr_data))
                );

            end if;

            if expected_data = x"FFFF" then

              saturation_count <= saturation_count + 1;

            end if;

            write_index <= write_index + 1;

            if write_index = TEST_OUTPUT_SIZE-1 then

              -- Simulate delayed physical memory completion.
              write_delay <= 10;

            end if;

          end if;

          ----------------------------------------------------------
          -- Simulate physical write completion
          ----------------------------------------------------------

          if write_delay > 0 then

            write_delay <= write_delay - 1;

            if write_delay = 1 then

              ram1_wr_done         <= '1';
              write_done_generated <= '1';
              write_active         <= '0';

              report "Write DMA completed";

            end if;

          end if;

        end if;

      end if;

    end if;

  end process;

  ------------------------------------------------------------------
  -- 20. VERIFY OUTPUT STABILITY DURING STALLS
  ------------------------------------------------------------------

  process(clk)

    variable previous_data :
      std_logic_vector(RAM1_WR_DATA_RANGE);

    variable previous_stall : boolean := false;

  begin

    if rising_edge(clk) then

      if rst = '1' then

        previous_stall := false;

      else

        if previous_stall then

          assert ram1_wr_valid = '1'

            report "ERROR: Output valid lost during stall"
            severity failure;

          assert ram1_wr_data = previous_data

            report "ERROR: Output data changed during stall"
            severity failure;

        end if;

        previous_stall :=
          ram1_wr_valid = '1' and
          ram1_wr_ready = '0';

        previous_data := ram1_wr_data;

      end if;

    end if;

  end process;

  ------------------------------------------------------------------
  -- 21. MAIN TEST PROCEDURE
  ------------------------------------------------------------------

  process

    variable read_value :
      std_logic_vector(MMAP_DATA_RANGE);

    variable completed : boolean := false;

  begin

    report "========================================";
    report "Starting convolution user_app testbench";
    report "========================================";

    --------------------------------------------------------------
    -- TEST 1: RESET
    --------------------------------------------------------------

    rst <= '1';

    wait for 100 ns;
    wait until falling_edge(clk);

    rst <= '0';

    wait for 20 ns;

    report "TEST 1: Reset completed";

    --------------------------------------------------------------
    -- TEST 2: CHECK INITIAL KERNEL READY
    --------------------------------------------------------------

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_KERNEL_READY_ADDR,
      read_value
    );

    assert read_value(0) = '0'

      report "ERROR: Kernel ready asserted after reset"
      severity failure;

    --------------------------------------------------------------
    -- TEST 3: CLEAR APPLICATION
    --------------------------------------------------------------

    mmap_write(
      clk,
      mmap_wr_en,
      mmap_wr_addr,
      mmap_wr_data,
      C_CLEAR_ADDR,
      1
    );

    --------------------------------------------------------------
    -- TEST 4: LOAD KERNEL
    --------------------------------------------------------------

    report "TEST 4: Loading kernel";

    -- Reverse loading order because the kernel buffer
    -- inserts new data into register zero.

    for i in C_KERNEL_SIZE-1 downto 0 loop

      mmap_write(
        clk,
        mmap_wr_en,
        mmap_wr_addr,
        mmap_wr_data,
        C_KERNEL_DATA_ADDR,
        KERNEL(i)
      );

      -- Check that ready is not asserted prematurely.
      if i = 1 then

        mmap_read(
          clk,
          mmap_rd_en,
          mmap_rd_addr,
          mmap_rd_data,
          C_KERNEL_READY_ADDR,
          read_value
        );

        assert read_value(0) = '0'

          report "ERROR: Kernel ready before 128 writes"
          severity failure;

      end if;

    end loop;

    wait for 2*CLK_PERIOD;

    --------------------------------------------------------------
    -- TEST 5: VERIFY KERNEL READY
    --------------------------------------------------------------

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_KERNEL_READY_ADDR,
      read_value
    );

    assert read_value(0) = '1'

      report "ERROR: Kernel did not become ready"
      severity failure;

    report "PASS: Kernel loaded successfully";

    --------------------------------------------------------------
    -- TEST 6: CONFIGURE SIGNAL SIZE
    --------------------------------------------------------------

    mmap_write(
      clk,
      mmap_wr_en,
      mmap_wr_addr,
      mmap_wr_data,
      C_SIGNAL_SIZE_ADDR,
      TEST_SIGNAL_SIZE
    );

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_SIGNAL_SIZE_ADDR,
      read_value
    );

    assert to_integer(unsigned(read_value))
      = TEST_SIGNAL_SIZE

      report "ERROR: Signal size register incorrect"
      severity failure;

    report "PASS: Signal size configured";

    --------------------------------------------------------------
    -- TEST 7: START CONVOLUTION
    --------------------------------------------------------------

    mmap_write(
      clk,
      mmap_wr_en,
      mmap_wr_addr,
      mmap_wr_data,
      C_GO_ADDR,
      1
    );

    report "TEST 7: Convolution started";

    --------------------------------------------------------------
    -- TEST 8: POLL DONE REGISTER
    --------------------------------------------------------------

    for i in 0 to MAX_CYCLES-1 loop

      mmap_read(
        clk,
        mmap_rd_en,
        mmap_rd_addr,
        mmap_rd_data,
        C_DONE_ADDR,
        read_value
      );

      if read_value(0) = '1' then

        assert write_done_generated = '1'

          report "ERROR: Done asserted before DMA completion"
          severity failure;

        completed := true;

        exit;

      end if;

    end loop;

    assert completed

      report "ERROR: Timeout waiting for convolution done"
      severity failure;

    --------------------------------------------------------------
    -- TEST 9: VERIFY FINAL RESULTS
    --------------------------------------------------------------

    assert read_index = DMA_READ_SIZE

      report "ERROR: Incorrect number of DMA input transfers"
      severity failure;

    assert write_index = TEST_OUTPUT_SIZE

      report "ERROR: Incorrect number of output transfers"
      severity failure;

    assert error_count = 0

      report "ERROR: Convolution output mismatches detected"
      severity failure;

    assert saturation_count > 0

      report "ERROR: Saturation was not exercised"
      severity failure;

    assert read_stall_count > 0

      report "ERROR: Read stalls were not exercised"
      severity failure;

    assert write_stall_count > 0

      report "ERROR: Write stalls were not exercised"
      severity failure;

    --------------------------------------------------------------
    -- TEST 10: VERIFY DONE REMAINS ASSERTED
    --------------------------------------------------------------

    wait for 10*CLK_PERIOD;

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_DONE_ADDR,
      read_value
    );

    assert read_value(0) = '1'

      report "ERROR: Done did not remain asserted"
      severity failure;

    --------------------------------------------------------------
    -- TEST 11: VERIFY CLEAR
    --------------------------------------------------------------

    mmap_write(
      clk,
      mmap_wr_en,
      mmap_wr_addr,
      mmap_wr_data,
      C_CLEAR_ADDR,
      1
    );

    wait for 2*CLK_PERIOD;

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_DONE_ADDR,
      read_value
    );

    assert read_value(0) = '0'

      report "ERROR: Clear did not reset done"
      severity failure;

    mmap_read(
      clk,
      mmap_rd_en,
      mmap_rd_addr,
      mmap_rd_data,
      C_KERNEL_READY_ADDR,
      read_value
    );

    assert read_value(0) = '0'

      report "ERROR: Clear did not reset kernel ready"
      severity failure;

    --------------------------------------------------------------
    -- FINAL TEST REPORT
    --------------------------------------------------------------

    report "========================================";
    report "CONVOLUTION TEST COMPLETED";
    report "========================================";

    report "Signal elements: " &
      integer'image(TEST_SIGNAL_SIZE);

    report "DMA input transfers: " &
      integer'image(read_index);

    report "Kernel elements: " &
      integer'image(C_KERNEL_SIZE);

    report "Expected outputs: " &
      integer'image(TEST_OUTPUT_SIZE);

    report "Received outputs: " &
      integer'image(write_index);

    report "Saturated outputs: " &
      integer'image(saturation_count);

    report "Read stall cycles: " &
      integer'image(read_stall_count);

    report "Write stall cycles: " &
      integer'image(write_stall_count);

    report "Total Errors: " &
      integer'image(error_count);

    report "ALL TESTS PASSED";

    report "========================================";

    simulation_finished <= true;

    wait;

  end process;

end architecture behavior;
