library ieee;
use ieee.std_logic_1164.all;

-- Transmitter: parallel byte -> serial bits, MSB first.
entity i2c_tx is
    port (
        clk, rst : in std_logic;  -- system clock and synchronous reset
        load, shift_en : in std_logic; -- load byte / advance one bit
        data_in : in std_logic_vector(7 downto 0);
        bit_out : out std_logic
    );
end entity;

architecture rtl of i2c_tx is
    signal shreg : std_logic_vector(7 downto 0) := (others => '0');
begin
    bit_out <= shreg(7);
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                shreg <= (others => '0');
            elsif load = '1' then
                shreg <= data_in;
            elsif shift_en = '1' then
                shreg <= shreg(6 downto 0) & '0';
            end if;
        end if;
    end process;
end architecture;
