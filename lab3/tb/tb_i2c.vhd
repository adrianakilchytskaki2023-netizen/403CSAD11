library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_i2c is
end entity;

architecture sim of tb_i2c is
    constant CLK_PERIOD : time := 31.25 ns; -- 32 MHz
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal start, rw : std_logic := '0';
    signal addr : std_logic_vector(6 downto 0) := "1010000"; -- 0x50
    signal tx_data, rx_data : std_logic_vector(7 downto 0) := (others => '0');
    signal busy, done, ack_error : std_logic;
    signal scl_bus, sda_bus : std_logic;
    signal scl, sda : std_logic; -- normalized 0/1 traces for Surfer
    signal slave_low : std_logic := '0';
    signal slave_received : std_logic_vector(7 downto 0) := (others => '0');
    signal slave_address : std_logic_vector(7 downto 0) := (others => '0');
    signal slave_done_count : natural := 0;
    signal test_num : natural := 0;
begin
    clk <= not clk after CLK_PERIOD/2;
    -- Weak pull-ups model the physical I2C bus; neither side drives 1.
    scl_bus <= 'H';
    sda_bus <= 'H';
    sda_bus <= '0' when slave_low = '1' else 'Z';
    scl <= to_x01(scl_bus);
    sda <= to_x01(sda_bus);

    dut : entity work.i2c_pins generic map(QUARTER_DIV => 80) port map(
        clk => clk, rst => rst, start => start, addr => addr, rw => rw,
        tx_data => tx_data, rx_data => rx_data, busy => busy, done => done,
        ack_error => ack_error, scl => scl_bus, sda => sda_bus);

    -- Independent slave model: reacts to bus edges, not internal FSM/tick.
    slave : process
        procedure get_byte(variable b : out std_logic_vector(7 downto 0)) is
        begin
            for i in 7 downto 0 loop
                wait until rising_edge(scl);
                assert sda = '0' or sda = '1' report "Invalid SDA" severity failure;
                b(i) := sda;
                wait until falling_edge(scl);
            end loop;
        end procedure;
        procedure reply_ack(ack : boolean) is
        begin
            if ack then slave_low <= '1'; else slave_low <= '0'; end if;
            wait until rising_edge(scl);
            if ack then
                assert sda = '0' report "ACK not low" severity failure;
            else
                assert sda = '1' report "NACK not high" severity failure;
            end if;
            wait until falling_edge(scl);
            slave_low <= '0';
        end procedure;
        procedure put_byte(b : std_logic_vector(7 downto 0)) is
        begin
            for i in 7 downto 0 loop
                slave_low <= not b(i);
                wait until rising_edge(scl);
                assert sda = b(i) report "Read bus bit mismatch" severity failure;
                wait until falling_edge(scl);
            end loop;
            slave_low <= '0'; -- master must NACK the last byte
            wait until rising_edge(scl);
            assert sda = '1' report "Master did not NACK final byte" severity failure;
            wait until falling_edge(scl);
        end procedure;
        procedure transaction(a, payload : std_logic_vector(7 downto 0);
                              address_ack, data_ack : boolean) is
            variable b : std_logic_vector(7 downto 0);
        begin
            wait until falling_edge(sda) and scl = '1'; -- START
            get_byte(b);
            slave_address <= b;
            assert b = a report "Wrong address/RW byte" severity failure;
            reply_ack(address_ack);
            if address_ack then
                if a(0) = '0' then
                    get_byte(b);
                    slave_received <= b;
                    assert b = payload report "Wrong transmitted payload" severity failure;
                    reply_ack(data_ack);
                else
                    put_byte(payload);
                end if;
            end if;
            wait until rising_edge(sda) and scl = '1'; -- STOP
            slave_done_count <= slave_done_count + 1;
        end procedure;
    begin
        transaction(x"A0", x"A5", true, true);
        transaction(x"A0", x"3C", true, true);
        transaction(x"A1", x"5A", true, true);
        transaction(x"A1", x"C3", true, true);
        transaction(x"A2", x"00", false, false); -- unknown address 0x51
        transaction(x"A0", x"FF", true, false); -- data NACK
        wait;
    end process;

    stimulus : process
        procedure run_test(n : positive; a : std_logic_vector(6 downto 0);
                           direction : std_logic;
                           payload, expected_rx : std_logic_vector(7 downto 0);
                           expected_error : std_logic) is
        begin
            wait until falling_edge(clk);
            assert busy = '0' report "Controller not idle" severity failure;
            assert scl = '1' and sda = '1' report "Bus not idle" severity failure;
            test_num <= n;
            addr <= a;
            rw <= direction;
            tx_data <= payload;
            start <= '1';
            wait until falling_edge(clk);
            start <= '0';
            wait until done = '1' for 300 us;
            assert done = '1' report "Transaction timeout" severity failure;
            wait for CLK_PERIOD;
            assert slave_done_count = n report "STOP not observed" severity failure;
            assert busy = '0' report "Busy not cleared" severity failure;
            assert ack_error = expected_error report "Wrong ACK status" severity failure;
            if direction = '1' and expected_error = '0' then
                assert rx_data = expected_rx report "Wrong received data" severity failure;
            end if;
            report "TEST " & integer'image(n) & " OK" severity note;
            wait for 10 us;
        end procedure;
    begin
        wait for 200 ns;
        wait until falling_edge(clk);
        rst <= '0';
        wait for 10 us;
        run_test(1, "1010000", '0', x"A5", x"00", '0');
        run_test(2, "1010000", '0', x"3C", x"00", '0');
        run_test(3, "1010000", '1', x"00", x"5A", '0');
        run_test(4, "1010000", '1', x"00", x"C3", '0');
        run_test(5, "1010001", '0', x"00", x"00", '1');
        run_test(6, "1010000", '0', x"FF", x"00", '1');
        report "ALL 6 TESTS PASSED" severity note;
        stop;
        wait;
    end process;

    watchdog : process
    begin
        wait for 2 ms;
        assert false report "Global simulation timeout" severity failure;
        wait;
    end process;
end architecture;
