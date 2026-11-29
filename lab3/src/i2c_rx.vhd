library ieee;
use ieee.std_logic_1164.all;

-- Receiver: collect eight serial bits, MSB first.
entity i2c_rx is
    port (
        clk, rst : in std_logic;
        clear, sample_en : in std_logic; -- clear register / sample SDA
        bit_in : in std_logic;
        data_out : out std_logic_vector(7 downto 0)
    );
end entity;

architecture rtl of i2c_rx is
    signal shreg : std_logic_vector(7 downto 0) := (others => '0');
begin
    data_out <= shreg;
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' or clear = '1' then
                shreg <= (others => '0');
            elsif sample_en = '1' then
                shreg <= shreg(6 downto 0) & bit_in;
            end if;
        end if;
    end process;
end architecture;
