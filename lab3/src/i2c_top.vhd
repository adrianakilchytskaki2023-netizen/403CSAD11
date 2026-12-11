library ieee;
use ieee.std_logic_1164.all;

-- Single-master I2C Standard-mode controller, one-byte transactions.
-- No clock stretching, arbitration, repeated START or multi-byte transfers.
-- *_drive_low = 1 pulls an open-drain pin low; 0 releases the pin.
entity i2c_top is
    generic (QUARTER_DIV : positive := 80); -- 32 MHz / (4*80) = 100 kHz
    port (
        clk, rst, start : in std_logic;
        addr : in std_logic_vector(6 downto 0); -- 7-bit slave address
        rw : in std_logic; -- 0: write, 1: read
        tx_data : in std_logic_vector(7 downto 0);
        rx_data : out std_logic_vector(7 downto 0);
        busy, done, ack_error : out std_logic;
        scl_drive_low, sda_drive_low : out std_logic;
        sda_in : in std_logic -- resolved bus input (logic 0/1)
    );
end entity;

architecture rtl of i2c_top is
    type state_t is (IDLE, START_HOLD, START_WAIT, START_LOW,
        TX_SETUP, TX_HIGH, TX_SAMPLE, TX_LOW,
        ACK_SETUP, ACK_HIGH, ACK_SAMPLE, ACK_LOW,
        RX_SETUP, RX_HIGH, RX_SAMPLE, RX_LOW,
        NACK_SETUP, NACK_HIGH, NACK_HOLD, NACK_LOW,
        STOP_LOW, STOP_HIGH, STOP_HOLD, BUS_FREE1, BUS_FREE2);
    signal state : state_t := IDLE;
    signal div_cnt : integer range 0 to QUARTER_DIV-1 := 0;
    signal tick : std_logic;
    signal bit_idx : integer range 0 to 7 := 0;
    signal address_phase, rw_reg, err : std_logic := '0';
    signal data_reg, tx_byte, rx_shift : std_logic_vector(7 downto 0);
    signal tx_load, tx_shift, tx_bit, rx_clear, rx_sample_en : std_logic;
    signal accept_start, load_payload : std_logic;
begin
    -- Every tick lasts a single system-clock cycle (2.5 us apart).
    tick <= '1' when div_cnt = QUARTER_DIV-1 else '0';
    busy <= '0' when state = IDLE else '1';
    ack_error <= err;
    accept_start <= '1' when state = IDLE and start = '1' else '0';
    load_payload <= '1' when state = ACK_LOW and tick = '1' and
        address_phase = '1' and rw_reg = '0' and err = '0' else '0';
    tx_load <= accept_start or load_payload;
    tx_byte <= addr & rw when accept_start = '1' else data_reg;
    tx_shift <= '1' when state = TX_LOW and tick = '1' and bit_idx < 7 else '0';
    rx_clear <= accept_start;
    rx_sample_en <= '1' when state = RX_SAMPLE and tick = '1' else '0';

    u_tx : entity work.i2c_tx port map(clk, rst, tx_load, tx_shift, tx_byte, tx_bit);
    u_rx : entity work.i2c_rx port map(clk, rst, rx_clear, rx_sample_en, sda_in, rx_shift);

    -- Output decode: SDA is only changed with SCL low except START/STOP.
    scl_drive_low <= '0' when state = IDLE or state = START_HOLD or
        state = START_WAIT or state = TX_HIGH or state = TX_SAMPLE or
        state = ACK_HIGH or state = ACK_SAMPLE or state = RX_HIGH or
        state = RX_SAMPLE or state = NACK_HIGH or state = NACK_HOLD or
        state = STOP_HIGH or state = STOP_HOLD or state = BUS_FREE1 or
        state = BUS_FREE2 else '1';
    sda_drive_low <= '1' when state = START_HOLD or state = START_WAIT or
        state = START_LOW or state = STOP_LOW or state = STOP_HIGH or
        state = STOP_HOLD else
        not tx_bit when state = TX_SETUP or state = TX_HIGH or
        state = TX_SAMPLE or state = TX_LOW else '0';

    process(clk)
    begin
        if rising_edge(clk) then
            done <= '0';
            if rst = '1' then
                state <= IDLE;
                div_cnt <= 0;
                bit_idx <= 0;
                address_phase <= '0';
                rw_reg <= '0';
                data_reg <= (others => '0');
                rx_data <= (others => '0');
                err <= '0';
            elsif state = IDLE then
                div_cnt <= 0;
                if start = '1' then
                    -- Latch input transaction so host may change its inputs.
                    rw_reg <= rw;
                    data_reg <= tx_data;
                    address_phase <= '1';
                    bit_idx <= 0;
                    err <= '0';
                    state <= START_HOLD;
                end if;
            elsif tick = '0' then
                div_cnt <= div_cnt + 1;
            else
                div_cnt <= 0;
                case state is
                    -- START: SDA falls with SCL high, hold for 5 us.
                    when START_HOLD => state <= START_WAIT;
                    when START_WAIT => state <= START_LOW;
                    when START_LOW  => state <= TX_SETUP;
                    -- Transmit one bit in four quarter-period phases.
                    when TX_SETUP  => state <= TX_HIGH;
                    when TX_HIGH   => state <= TX_SAMPLE;
                    when TX_SAMPLE => state <= TX_LOW;
                    when TX_LOW =>
                        if bit_idx = 7 then
                            bit_idx <= 0;
                            state <= ACK_SETUP;
                        else
                            bit_idx <= bit_idx + 1;
                            state <= TX_SETUP;
                        end if;
                    -- Slave drives ACK (0) or NACK (1) on ninth clock.
                    when ACK_SETUP => state <= ACK_HIGH;
                    when ACK_HIGH  => state <= ACK_SAMPLE;
                    when ACK_SAMPLE =>
                        if sda_in /= '0' then err <= '1'; end if;
                        state <= ACK_LOW;
                    when ACK_LOW =>
                        if err = '1' then
                            state <= STOP_LOW;
                        elsif address_phase = '1' then
                            address_phase <= '0';
                            if rw_reg = '0' then state <= TX_SETUP;
                            else state <= RX_SETUP; end if;
                        else
                            state <= STOP_LOW;
                        end if;
                    -- Read eight bits from the slave, then master NACK.
                    when RX_SETUP  => state <= RX_HIGH;
                    when RX_HIGH   => state <= RX_SAMPLE;
                    when RX_SAMPLE => state <= RX_LOW;
                    when RX_LOW =>
                        if bit_idx = 7 then
                            rx_data <= rx_shift;
                            bit_idx <= 0;
                            state <= NACK_SETUP;
                        else
                            bit_idx <= bit_idx + 1;
                            state <= RX_SETUP;
                        end if;
                    when NACK_SETUP => state <= NACK_HIGH;
                    when NACK_HIGH  => state <= NACK_HOLD;
                    when NACK_HOLD  => state <= NACK_LOW;
                    when NACK_LOW   => state <= STOP_LOW;
                    -- STOP: SDA rises with SCL high, then 5 us bus-free time.
                    when STOP_LOW  => state <= STOP_HIGH;
                    when STOP_HIGH => state <= STOP_HOLD;
                    when STOP_HOLD => state <= BUS_FREE1;
                    when BUS_FREE1 => state <= BUS_FREE2;
                    when BUS_FREE2 =>
                        done <= '1';
                        state <= IDLE;
                    when others => state <= IDLE;
                end case;
            end if;
        end if;
    end process;
end architecture;
