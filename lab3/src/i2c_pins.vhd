library ieee;
use ieee.std_logic_1164.all;

-- Optional physical open-drain pin wrapper. External pull-ups are required.
entity i2c_pins is
    generic (QUARTER_DIV : positive := 80);
    port (
        clk, rst, start : in std_logic;
        addr : in std_logic_vector(6 downto 0);
        rw : in std_logic;
        tx_data : in std_logic_vector(7 downto 0);
        rx_data : out std_logic_vector(7 downto 0);
        busy, done, ack_error : out std_logic;
        scl : out std_logic;
        sda : inout std_logic
    );
end entity;

architecture rtl of i2c_pins is
    signal scl_low, sda_low, sda_logic : std_logic;
begin
    scl <= '0' when scl_low = '1' else 'Z';
    sda <= '0' when sda_low = '1' else 'Z';
    sda_logic <= to_x01(sda); -- weak pull-up H is logic 1 in simulation
    u_core : entity work.i2c_top generic map(QUARTER_DIV) port map(
        clk, rst, start, addr, rw, tx_data, rx_data,
        busy, done, ack_error, scl_low, sda_low, sda_logic);
end architecture;
