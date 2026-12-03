
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.config_pkg.all;
use work.user_pkg.all;
use work.math_custom.all;

entity user_app is
  port (
    clk : in std_logic;
    rst : in std_logic;

    -- Memory-map interface
    mmap_wr_en   : in  std_logic;
    mmap_wr_addr : in  std_logic_vector(MMAP_ADDR_RANGE);
    mmap_wr_data : in  std_logic_vector(MMAP_DATA_RANGE);
    mmap_rd_en   : in  std_logic;
    mmap_rd_addr : in  std_logic_vector(MMAP_ADDR_RANGE);
    mmap_rd_data : out std_logic_vector(MMAP_DATA_RANGE);

    -- DMA read interface for RAM 0
    ram0_rd_rd_en : out std_logic;
    ram0_rd_go    : out std_logic;
    ram0_rd_valid : in  std_logic;
    ram0_rd_data  : in  std_logic_vector(RAM0_RD_DATA_RANGE);
    ram0_rd_addr  : out std_logic_vector(RAM0_ADDR_RANGE);
    ram0_rd_size  : out std_logic_vector(RAM0_RD_SIZE_RANGE);
    ram0_rd_done  : in  std_logic;

    -- Read DMA debugging signals
    debug_ram0_rd_count :
      in std_logic_vector(RAM0_RD_SIZE_RANGE);

    debug_ram0_rd_start_addr :
      in std_logic_vector(RAM0_ADDR_RANGE);

    debug_ram0_rd_addr :
      in std_logic_vector(RAM0_ADDR_RANGE);

    debug_ram0_rd_size :
      in std_logic_vector(C_RAM0_ADDR_WIDTH downto 0);

    debug_ram0_rd_prog_full : in std_logic;
    debug_ram0_rd_empty     : in std_logic;

    -- DMA write interface for RAM 1
    ram1_wr_ready : in  std_logic;
    ram1_wr_go    : out std_logic;
    ram1_wr_valid : out std_logic;
    ram1_wr_data  : out std_logic_vector(RAM1_WR_DATA_RANGE);
    ram1_wr_addr  : out std_logic_vector(RAM1_ADDR_RANGE);
    ram1_wr_size  : out std_logic_vector(RAM1_WR_SIZE_RANGE);
    ram1_wr_done  : in  std_logic
  );
end entity user_app;


architecture behavioral of user_app is

  ------------------------------------------------------------------
  -- 1. CONSTANTS
  ------------------------------------------------------------------

  -- 128 multipliers followed by 7 adder stages
  constant PIPELINE_DEPTH : positive :=
    clog2(C_KERNEL_SIZE) + 1;

  -- 128 elements x 16 bits = 2048 bits
  constant SIGNAL_BUFFER_WIDTH : positive :=
    C_KERNEL_SIZE * C_SIGNAL_WIDTH;

  constant KERNEL_BUFFER_WIDTH : positive :=
    C_KERNEL_SIZE * C_KERNEL_WIDTH;

  -- 16 + 16 + 7 = 39 bits
  constant RESULT_WIDTH : positive :=
    C_SIGNAL_WIDTH +
    C_KERNEL_WIDTH +
    clog2(C_KERNEL_SIZE);

  -- Physical RAM 1 capacity in 16-bit elements
  constant MAX_RAM1_ELEMENTS : positive :=
    2 ** C_RAM1_ADDR_WIDTH *
    (C_DRAM1_DATA_WIDTH / C_RAM1_WR_DATA_WIDTH);


  ------------------------------------------------------------------
  -- 2. MEMORY MAP SIGNALS
  ------------------------------------------------------------------

  signal go           : std_logic;
  signal clear        : std_logic;
  signal kernel_load  : std_logic;
  signal kernel_ready : std_logic;
  signal done         : std_logic;

  signal signal_size : std_logic_vector(
    RAM0_RD_SIZE_RANGE
  );

  signal kernel_data : std_logic_vector(
    KERNEL_WIDTH_RANGE
  );


  ------------------------------------------------------------------
  -- 3. BUFFER SIGNALS
  ------------------------------------------------------------------

  signal kernel_vector : std_logic_vector(
    KERNEL_BUFFER_WIDTH-1 downto 0
  );

  signal signal_window : std_logic_vector(
    SIGNAL_BUFFER_WIDTH-1 downto 0
  );

  signal kernel_buffer_rst : std_logic;
  signal kernel_buffer_en  : std_logic;

  signal signal_buffer_rst : std_logic;
  signal signal_buffer_en  : std_logic;

  signal signal_buffer_data : std_logic_vector(
    SIGNAL_WIDTH_RANGE
  );


  ------------------------------------------------------------------
  -- 4. MULTIPLY-ADD PIPELINE SIGNALS
  ------------------------------------------------------------------

  signal pipeline_en  : std_logic;
  signal pipeline_rst : std_logic;

  signal tree_output : std_logic_vector(
    RESULT_WIDTH-1 downto 0
  );

  signal saturated_output : std_logic_vector(
    RAM1_WR_DATA_RANGE
  );

  signal valid_pipe : std_logic_vector(
    PIPELINE_DEPTH-1 downto 0
  );

  signal input_valid  : std_logic;
  signal output_valid : std_logic;

  -- Indicates that the signal buffer contains a new window
  -- that has not yet entered the multiplier stage.
  signal window_pending : std_logic;


  ------------------------------------------------------------------
  -- 5. DMA CONTROL SIGNALS
  ------------------------------------------------------------------

  signal rd_go : std_logic;
  signal wr_go : std_logic;
  signal rd_en : std_logic;

  signal input_transfer  : std_logic;
  signal output_transfer : std_logic;

  signal rd_done_seen : std_logic;
  signal wr_done_seen : std_logic;


  ------------------------------------------------------------------
  -- 6. COUNTERS
  ------------------------------------------------------------------

  signal signal_length : natural range
    0 to C_MAX_SIGNAL_SIZE;

  signal expected_outputs : natural range
    0 to C_MAX_OUTPUT_SIZE;

  signal input_count : natural range
    0 to C_MAX_SIGNAL_SIZE;

  signal output_count : natural range
    0 to C_MAX_OUTPUT_SIZE;

  signal padding_count : natural range
    0 to C_KERNEL_SIZE-1;


  ------------------------------------------------------------------
  -- 7. CONTROLLER STATES
  ------------------------------------------------------------------

  type state_type is (
    IDLE,
    START_DMA,
    READ_SIGNAL,
    DRAIN_READ,
    PAD_SIGNAL,
    FLUSH_PIPELINE,
    WAIT_WRITE,
    COMPLETE
  );

  signal state : state_type;


begin

  ------------------------------------------------------------------
  -- 8. MEMORY MAP
  ------------------------------------------------------------------

  U_MMAP : entity work.memory_map
    port map (
      clk          => clk,
      rst          => rst,

      wr_en        => mmap_wr_en,
      wr_addr      => mmap_wr_addr,
      wr_data      => mmap_wr_data,

      rd_en        => mmap_rd_en,
      rd_addr      => mmap_rd_addr,
      rd_data      => mmap_rd_data,

      go           => go,
      clear        => clear,
      signal_size  => signal_size,

      kernel_data  => kernel_data,
      kernel_load  => kernel_load,
      kernel_ready => kernel_ready,

      done         => done
    );


  ------------------------------------------------------------------
  -- 9. RESET AND KERNEL ENABLE LOGIC
  ------------------------------------------------------------------

  -- Clear resets the kernel buffer.
  kernel_buffer_rst <= rst or clear;

  -- Only allow kernel writes when convolution is inactive.
  kernel_buffer_en <= kernel_load when
    state = IDLE or state = COMPLETE
    else '0';

  -- Reset the signal buffer at the beginning of every operation.
  signal_buffer_rst <= '1' when
    rst = '1' or
    clear = '1' or
    state = START_DMA
    else '0';

  pipeline_rst <= signal_buffer_rst;


  ------------------------------------------------------------------
  -- 10. KERNEL BUFFER
  ------------------------------------------------------------------

  U_KERNEL_BUFFER : entity work.data_buffer
    generic map (
      NUM_ELEMENTS => C_KERNEL_SIZE,
      DATA_WIDTH   => C_KERNEL_WIDTH
    )
    port map (
      clk      => clk,
      rst      => kernel_buffer_rst,
      wr_en    => kernel_buffer_en,
      data_in  => kernel_data,
      data_out => kernel_vector,
      ready    => kernel_ready
    );


  ------------------------------------------------------------------
  -- 11. SIGNAL BUFFER
  ------------------------------------------------------------------

  U_SIGNAL_BUFFER : entity work.data_buffer
    generic map (
      NUM_ELEMENTS => C_KERNEL_SIZE,
      DATA_WIDTH   => C_SIGNAL_WIDTH
    )
    port map (
      clk      => clk,
      rst      => signal_buffer_rst,
      wr_en    => signal_buffer_en,
      data_in  => signal_buffer_data,
      data_out => signal_window,
      ready    => open
    );


  ------------------------------------------------------------------
  -- 12. MULTIPLY-ADD TREE
  ------------------------------------------------------------------

  U_MULT_ADD_TREE : entity work.mult_add_tree(unsigned_arch)
    generic map (
      NUM_INPUTS   => C_KERNEL_SIZE,
      INPUT1_WIDTH => C_SIGNAL_WIDTH,
      INPUT2_WIDTH => C_KERNEL_WIDTH
    )
    port map (
      clk    => clk,
      rst    => pipeline_rst,
      en     => pipeline_en,
      input1 => signal_window,
      input2 => kernel_vector,
      output => tree_output
    );


  ------------------------------------------------------------------
  -- 13. OUTPUT SATURATION
  ------------------------------------------------------------------

  -- If any bits above the 16-bit output range are nonzero,
  -- the result exceeds 65535 and must be saturated.

  saturated_output <= (others => '1') when
    unsigned(
      tree_output(
        RESULT_WIDTH-1 downto C_RAM1_WR_DATA_WIDTH
      )
    ) /= 0
    else
      tree_output(C_RAM1_WR_DATA_WIDTH-1 downto 0);

  ram1_wr_data <= saturated_output;


  ------------------------------------------------------------------
  -- 14. DMA ADDRESSES
  ------------------------------------------------------------------

  -- Both DMA transfers begin at address zero.

  ram0_rd_addr <= (others => '0');
  ram1_wr_addr <= (others => '0');


  ------------------------------------------------------------------
  -- 15. DMA TRANSFER SIZES
  ------------------------------------------------------------------

  -- Number of 16-bit signal elements to read.
  ram0_rd_size <= std_logic_vector(
    to_unsigned(
      signal_length,
      C_RAM0_RD_SIZE_WIDTH
    )
  );

  -- Number of 16-bit convolution results to write.
  ram1_wr_size <= std_logic_vector(
    to_unsigned(
      expected_outputs,
      C_RAM1_WR_SIZE_WIDTH
    )
  );


  ------------------------------------------------------------------
  -- 16. DMA START SIGNALS
  ------------------------------------------------------------------

  rd_go <= '1' when state = START_DMA else '0';

  wr_go <= '1' when state = START_DMA else '0';

  ram0_rd_go <= rd_go;
  ram1_wr_go <= wr_go;


  ------------------------------------------------------------------
  -- 17. PIPELINE BACKPRESSURE
  ------------------------------------------------------------------

  -- Stall the entire arithmetic pipeline whenever a valid
  -- result is waiting and the write DMA cannot accept it.

  pipeline_en <= '0' when
    pipeline_rst = '1' or
    (output_valid = '1' and ram1_wr_ready = '0')
    else '1';


  ------------------------------------------------------------------
  -- 18. WRITE DMA HANDSHAKE
  ------------------------------------------------------------------

  ram1_wr_valid <= output_valid and not pipeline_rst;

  output_transfer <=
    output_valid and
    ram1_wr_ready and
    not pipeline_rst;


  ------------------------------------------------------------------
  -- 19. READ DMA HANDSHAKE
  ------------------------------------------------------------------

  -- During normal processing, only accept new data if
  -- the arithmetic pipeline can advance.
  --
  -- During DRAIN_READ, consume any remaining DMA half-word
  -- without shifting it into the signal buffer.

  rd_en <= '1' when

    rst = '0' and clear = '0' and

    (
      (state = READ_SIGNAL and pipeline_en = '1')
      or
      (state = DRAIN_READ)
    )

    else '0';

  ram0_rd_rd_en <= rd_en;

  input_transfer <= ram0_rd_valid and rd_en;


  ------------------------------------------------------------------
  -- 20. SIGNAL BUFFER ENABLE
  ------------------------------------------------------------------

  -- Shift the signal buffer when:
  --
  -- 1. A valid signal element is accepted from the read DMA.
  -- 2. A zero-padding element is inserted after the signal ends.

  signal_buffer_en <= '1' when

    (
      state = READ_SIGNAL and
      input_transfer = '1'
    )

    or

    (
      state = PAD_SIGNAL and
      pipeline_en = '1' and
      padding_count < C_KERNEL_SIZE-1
    )

    else '0';


  ------------------------------------------------------------------
  -- 21. SIGNAL BUFFER INPUT MULTIPLEXER
  ------------------------------------------------------------------

  -- Select DMA data during normal signal processing.
  -- Select zeros during the padding stage.

  signal_buffer_data <= ram0_rd_data
    when state = READ_SIGNAL
    else (others => '0');


  ------------------------------------------------------------------
  -- 22. SIGNAL WINDOW VALID TRACKING
  ------------------------------------------------------------------

  -- The multiply-add tree sees the previous contents of
  -- the signal buffer on the same rising clock edge.
  --
  -- Therefore, delay the signal-buffer enable by one
  -- enabled clock cycle to identify the updated window.

  process(clk)
  begin
    if rising_edge(clk) then

      if pipeline_rst = '1' then

        window_pending <= '0';

      elsif pipeline_en = '1' then

        window_pending <= signal_buffer_en;

      end if;

    end if;
  end process;

  input_valid <= window_pending;


  ------------------------------------------------------------------
  -- 23. PIPELINE VALID SHIFT REGISTER
  ------------------------------------------------------------------

  -- The valid register must advance using exactly the same
  -- enable signal as the multiply-add tree.

  process(clk)
  begin
    if rising_edge(clk) then

      if pipeline_rst = '1' then

        valid_pipe <= (others => '0');

      elsif pipeline_en = '1' then

        valid_pipe <=
          valid_pipe(PIPELINE_DEPTH-2 downto 0)
          & input_valid;

      end if;

    end if;
  end process;

  output_valid <= valid_pipe(PIPELINE_DEPTH-1);


  ------------------------------------------------------------------
  -- 24. DMA COMPLETION TRACKING
  ------------------------------------------------------------------

  -- DMA done signals may only be asserted for one clock cycle.
  -- Store them until the current operation finishes.

  process(clk)
  begin
    if rising_edge(clk) then

      if rst = '1' or
         clear = '1' or
         state = START_DMA then

        rd_done_seen <= '0';
        wr_done_seen <= '0';

      elsif state /= IDLE and state /= COMPLETE then

        if ram0_rd_done = '1' then
          rd_done_seen <= '1';
        end if;

        if ram1_wr_done = '1' then
          wr_done_seen <= '1';
        end if;

      end if;

    end if;
  end process;


  ------------------------------------------------------------------
  -- 25. OUTPUT COUNTER
  ------------------------------------------------------------------

  -- Count results successfully accepted by the write DMA.

  process(clk)
  begin
    if rising_edge(clk) then

      if rst = '1' or
         clear = '1' or
         state = START_DMA then

        output_count <= 0;

      elsif output_transfer = '1' then

        if output_count < C_MAX_OUTPUT_SIZE then

          output_count <= output_count + 1;

        end if;

      end if;

    end if;
  end process;


  ------------------------------------------------------------------
  -- 26. MAIN CONTROLLER
  ------------------------------------------------------------------

  process(clk)
  begin
    if rising_edge(clk) then

      if rst = '1' or clear = '1' then

        state <= IDLE;

        signal_length    <= 0;
        expected_outputs <= 0;
        input_count      <= 0;
        padding_count    <= 0;

      else

        case state is

          ----------------------------------------------------------
          -- IDLE / COMPLETE
          ----------------------------------------------------------

          when IDLE | COMPLETE =>

            -- Wait until software starts the operation and
            -- all 128 kernel elements have been loaded.

            if go = '1' and kernel_ready = '1' then

              -- Verify that the signal is nonempty and that
              -- the full convolution fits in output RAM.

              if unsigned(signal_size) /= 0 and
                 unsigned(signal_size) <=
                   C_MAX_SIGNAL_SIZE and
                 unsigned(signal_size) <=
                   MAX_RAM1_ELEMENTS-C_KERNEL_SIZE+1 then

                signal_length <=
                  to_integer(unsigned(signal_size));

                -- Full convolution:
                -- output size = signal size + kernel size - 1

                expected_outputs <=
                  to_integer(unsigned(signal_size))
                  + C_KERNEL_SIZE - 1;

                input_count   <= 0;
                padding_count <= 0;

                state <= START_DMA;

              end if;

            end if;


          ----------------------------------------------------------
          -- START_DMA
          ----------------------------------------------------------

          when START_DMA =>

            -- Start both DMA transfers.
            -- Reset the signal buffer and valid pipeline.

            state <= READ_SIGNAL;


          ----------------------------------------------------------
          -- READ_SIGNAL
          ----------------------------------------------------------

          when READ_SIGNAL =>

            -- Accept signal elements from RAM 0.
            -- Each accepted element creates a new window.

            if input_transfer = '1' then

              input_count <= input_count + 1;

              -- All requested signal elements received.
              if input_count + 1 = signal_length then

                state <= DRAIN_READ;

              end if;

            end if;


          ----------------------------------------------------------
          -- DRAIN_READ
          ----------------------------------------------------------

          when DRAIN_READ =>

            -- The supplied read DMA may deliver one extra
            -- 16-bit element when signal_length is odd.
            --
            -- Consume that element without inserting it into
            -- the signal buffer.

            if rd_done_seen = '1' or
               ram0_rd_done = '1' then

              state <= PAD_SIGNAL;

            end if;


          ----------------------------------------------------------
          -- PAD_SIGNAL
          ----------------------------------------------------------

          when PAD_SIGNAL =>

            -- Insert 127 zeros to produce the remaining
            -- full-convolution results.

            if signal_buffer_en = '1' then

              padding_count <= padding_count + 1;

              if padding_count = C_KERNEL_SIZE-2 then

                state <= FLUSH_PIPELINE;

              end if;

            end if;


          ----------------------------------------------------------
          -- FLUSH_PIPELINE
          ----------------------------------------------------------

          when FLUSH_PIPELINE =>

            -- No more signal elements are inserted.
            -- Allow the remaining valid results to advance.

            if valid_pipe = (valid_pipe'range => '0')
               and window_pending = '0' then

              state <= WAIT_WRITE;

            end if;


          ----------------------------------------------------------
          -- WAIT_WRITE
          ----------------------------------------------------------

          when WAIT_WRITE =>

            -- Wait until every expected output has been
            -- accepted and the write DMA reports completion.

            if output_count = expected_outputs and
               (wr_done_seen = '1' or
                ram1_wr_done = '1') then

              state <= COMPLETE;

            end if;

        end case;

      end if;

    end if;
  end process;


  ------------------------------------------------------------------
  -- 27. COMPLETION STATUS
  ------------------------------------------------------------------

  -- Hold done high so software can poll C_DONE_ADDR.
  -- Done is cleared by reset, clear, or a new operation.

  done <= '1' when state = COMPLETE else '0';


end architecture behavioral;
