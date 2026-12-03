-- Greg Stitt
-- University of Florida

-- Description: This entity implements a fully pipelined multiply-add tree that
-- multiplies corresponding positions in two input arrays and then accumulates
-- the results.
-- The inputs should be two arrays of num_inputs elements, where each element
-- is in_width bits wide. To use the entity the input arrays must be
-- converted to a single std_logic_vector to avoid limitations of
-- arrays of unconstrained types.

-- INSTRUCTIONS: The latency of the entity is clog2(num_inputs)+1

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;
  use ieee.math_real.all;
  use work.math_custom.all;

entity mult_add_tree is
  generic (
    NUM_INPUTS   : positive;
    INPUT1_WIDTH : positive;
    INPUT2_WIDTH : positive
  );
  port (
    clk    : in    std_logic;
    rst    : in    std_logic;
    en     : in    std_logic;
    input1 : in    std_logic_vector(NUM_INPUTS * INPUT1_WIDTH - 1 downto 0);
    input2 : in    std_logic_vector(NUM_INPUTS * INPUT2_WIDTH - 1 downto 0);
    output : out   std_logic_vector(INPUT1_WIDTH + INPUT2_WIDTH + clog2(NUM_INPUTS) - 1 downto 0)
  );
end entity mult_add_tree;

-- architecture that assumes input1 and input2 are unsigned values (e.g., image
-- pixels)

architecture unsigned_arch of mult_add_tree is

  constant PRODUCT_WIDTH : positive := INPUT1_WIDTH + INPUT2_WIDTH;

  type input1_array is array(integer range<>) of std_logic_vector(input1_width - 1 downto 0);

  type input2_array is array(integer range<>) of std_logic_vector(input2_width - 1 downto 0);

  type mult_array is array(integer range<>) of std_logic_vector(PRODUCT_WIDTH - 1 downto 0);

  signal product     : mult_array(0 to NUM_INPUTS - 1);
  signal in1         : input1_array(0 to NUM_INPUTS - 1);
  signal in2         : input2_array(0 to NUM_INPUTS - 1);
  signal add_tree_in : std_logic_vector(NUM_INPUTS * PRODUCT_WIDTH - 1 downto 0);

begin  -- STR

  -- convert input vectors into arrays of data

  u_devectorize : for i in 0 to num_inputs - 1 generate
    in1(i) <= input1((i + 1) * INPUT1_WIDTH - 1 downto i * INPUT1_WIDTH);
    in2(i) <= input2((i + 1) * INPUT2_WIDTH - 1 downto i * INPUT2_WIDTH);
  end generate u_devectorize;

  -- calculate products

  u_mult : for i in 0 to num_inputs - 1 generate
    -- a pipelined multiplier
    process (clk) is
    begin

      if (rising_edge(clk)) then
        if (en = '1') then
          product(i) <= std_logic_vector(unsigned(in1(i)) * unsigned(in2(i)));
        end if;
      end if;

    end process;

  end generate u_mult;

  -- put adder tree inputs into a big vector (i.e., "vectorize")

  u_vectorize : for i in 0 to num_inputs - 1 generate
    add_tree_in((i + 1) * PRODUCT_WIDTH - 1 downto i * PRODUCT_WIDTH) <= product(i);
  end generate u_vectorize;

  -- sum all differences
  U_ADD_TREE : entity work.add_tree(unsigned_arch)
    generic map (
      NUM_INPUTS => NUM_INPUTS,
      DATA_WIDTH => PRODUCT_WIDTH
    )
    port map (
      clk    => clk,
      rst    => rst,
      en     => en,
      input  => add_tree_in,
      output => output
    );

end architecture unsigned_arch;

architecture signed_arch of mult_add_tree is

  constant PRODUCT_WIDTH : positive := INPUT1_WIDTH + INPUT2_WIDTH;

  type input1_array is array(integer range<>) of std_logic_vector(input1_width - 1 downto 0);

  type input2_array is array(integer range<>) of std_logic_vector(input2_width - 1 downto 0);

  type mult_array is array(integer range<>) of std_logic_vector(PRODUCT_WIDTH - 1 downto 0);

  signal product     : mult_array(0 to NUM_INPUTS - 1);
  signal in1         : input1_array(0 to NUM_INPUTS - 1);
  signal in2         : input2_array(0 to NUM_INPUTS - 1);
  signal add_tree_in : std_logic_vector(NUM_INPUTS * PRODUCT_WIDTH - 1 downto 0);

begin  -- STR

  -- convert input vectors into arrays of data

  u_devectorize : for i in 0 to num_inputs - 1 generate
    in1(i) <= input1((i + 1) * INPUT1_WIDTH - 1 downto i * INPUT1_WIDTH);
    in2(i) <= input2((i + 1) * INPUT2_WIDTH - 1 downto i * INPUT2_WIDTH);
  end generate u_devectorize;

  -- calculate products

  u_mult : for i in 0 to num_inputs - 1 generate
    -- a pipelined multiplier
    process (clk) is
    begin

      if (rising_edge(clk)) then
        if (en = '1') then
          product(i) <= std_logic_vector(signed(in1(i)) * signed(in2(i)));
        end if;
      end if;

    end process;

  end generate u_mult;

  -- put adder tree inputs into a big vector (i.e., "vectorize")

  u_vectorize : for i in 0 to num_inputs - 1 generate
    add_tree_in((i + 1) * PRODUCT_WIDTH - 1 downto i * PRODUCT_WIDTH) <= product(i);
  end generate u_vectorize;

  -- sum all differences
  U_ADD_TREE : entity work.add_tree(signed_arch)
    generic map (
      NUM_INPUTS => NUM_INPUTS,
      DATA_WIDTH => PRODUCT_WIDTH
    )
    port map (
      clk    => clk,
      rst    => rst,
      en     => en,
      input  => add_tree_in,
      output => output
    );

end architecture signed_arch;
