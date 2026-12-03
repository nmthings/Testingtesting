
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity data_buffer is
  generic (
    NUM_ELEMENTS : positive := 128;
    DATA_WIDTH   : positive := 16
  );

  port (
    clk      : in  std_logic;
    rst      : in  std_logic;
    wr_en    : in  std_logic;

    data_in  : in  std_logic_vector(
      DATA_WIDTH-1 downto 0
    );

    data_out : out std_logic_vector(
      NUM_ELEMENTS*DATA_WIDTH-1 downto 0
    );

    ready    : out std_logic
  );
end entity data_buffer;

architecture behavioral of data_buffer is

  type buffer_array is array (0 to NUM_ELEMENTS-1)
    of std_logic_vector(DATA_WIDTH-1 downto 0);

  signal buffer_reg : buffer_array;

  signal count : natural range 0 to NUM_ELEMENTS;

begin

  -- Shift register
  process(clk)
  begin
    if rising_edge(clk) then

      if rst = '1' then

        buffer_reg <= (others => (others => '0'));
        count <= 0;

      elsif wr_en = '1' then

        -- Shift existing elements
        for i in NUM_ELEMENTS-1 downto 1 loop
          buffer_reg(i) <= buffer_reg(i-1);
        end loop;

        -- Insert new element
        buffer_reg(0) <= data_in;

        -- Count elements loaded
        if count < NUM_ELEMENTS then
          count <= count + 1;
        end if;

      end if;
    end if;
  end process;

  -- Convert array into a single vector
  U_VECTORIZE : for i in 0 to NUM_ELEMENTS-1 generate

    data_out((i+1)*DATA_WIDTH-1 downto i*DATA_WIDTH)
      <= buffer_reg(i);

  end generate U_VECTORIZE;

  -- Assert ready once all elements have been loaded
  ready <= '1' when count = NUM_ELEMENTS else '0';

end architecture behavioral;
