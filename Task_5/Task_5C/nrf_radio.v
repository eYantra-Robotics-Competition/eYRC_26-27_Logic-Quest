/*
eYRC26-27: Logic Quest
Task 5C: nRF module, given by e-Yantra. Don't change this file.

Sends and receives 16-byte packets through the nRF24L01 radio, with the radio
settings of Table 2 on the Task 5C page: channel 76, 1 Mbps, 2-byte CRC,
5-byte addresses, a fixed 16-byte payload, and automatic acknowledgement
(a packet is sent again up to 15 times, 1500 us apart, until it is
acknowledged). It listens on the address "LQARD", and sends to "LQBOT".

While rst_n is high:
  - With listen high, the module sets up the radio to listen. Each packet that
    arrives is put in rx_payload, and 30 ms later rx_valid goes high for one
    clock. The radio acknowledges each packet by itself. If an acknowledgement
    gets lost, the other radio sends the packet again, up to 15 times. In these
    30 ms the radio keeps listening, so that it can acknowledge those too.
  - A one-clock pulse on send sends tx_payload once. The module takes a copy
    of tx_payload at the pulse. When the send has finished, tx_done goes high
    for one clock. With it, tx_acked is 1 if the other radio acknowledged the
    packet, and 0 if it didn't (no acknowledgement after 15 retries, or no
    answer from the radio). After the send, if listen is high, the module
    listens again.
Each setup, for listening or for a send, takes about 3 ms.

While rst_n is low, the module stops: it starts no SPI transfer, keeps nrf_csn
high and nrf_ce low, so the radio stays off the SPI bus and doesn't receive.
Hold it in reset while the RFID module uses the bus. rx_payload keeps the last
packet, also while rst_n is low.

The module sends and receives its bytes through your SPI module from Task 2A,
set up with CPOL = 0, CPHA = 0, LSB_FIRST = 0, SPI_WORD_LENGTH = 8 and
HALF_PERIOD = 25 (a 1 MHz SCLK). For each byte, the module:
  1. puts the byte on spi_tx_data and pulses spi_start high for one clock
  2. waits for spi_busy to go high, and then low again
  3. reads the byte that came back on spi_rx_data
A command to the radio is 1 to 17 bytes long, and the radio's chip select must
stay low for all of them. So the module drives the chip select (nrf_csn)
itself: don't use your SPI module's cs_out for the radio.

Ports:
  clk          (in )  1 bit    - 50 MHz clock
  rst_n        (in )  1 bit    - Active-low reset: low = stopped and off the SPI bus
  listen       (in )  1 bit    - 1 = listen for packets when not sending
  send         (in )  1 bit    - High for one clock: send tx_payload once
  tx_payload   (in )  128 bits - The packet to send; byte 0 (sent first) in [127:120]
  spi_start    (out)  1 bit    - To your SPI module's start
  spi_tx_data  (out)  8 bits   - To your SPI module's tx_data
  spi_rx_data  (in )  8 bits   - From your SPI module's rx_data
  spi_busy     (in )  1 bit    - From your SPI module's busy
  nrf_csn      (out)  1 bit    - The radio's chip select (pin NRF_CSN), low = selected
  nrf_ce       (out)  1 bit    - The radio's chip enable (pin NRF_CE)
  radio_ok     (out)  1 bit    - 1 = the radio's settings read back as written
  rx_valid     (out)  1 bit    - High for one clock when rx_payload holds a new packet
  rx_payload   (out)  128 bits - The last packet received; byte 0 in [127:120]
  tx_done      (out)  1 bit    - High for one clock when a send has finished
  tx_acked     (out)  1 bit    - Valid with tx_done: 1 = the packet was acknowledged

Based on nrf24_tester.v of the Task 4B hardware test design.
*/

module nrf_radio (
    input  wire         clk,
    input  wire         rst_n,

    input  wire         listen,
    input  wire         send,
    input  wire [127:0] tx_payload,

    output reg          spi_start,
    output reg  [7:0]   spi_tx_data,
    input  wire [7:0]   spi_rx_data,
    input  wire         spi_busy,

    output reg          nrf_csn,
    output reg          nrf_ce,

    output reg          radio_ok,
    output reg          rx_valid,
    output reg  [127:0] rx_payload = 128'd0,
    output reg          tx_done,
    output reg          tx_acked
);

    localparam [6:0]  CHANNEL = 7'd76;
    localparam [39:0] ADDR_TX = "LQBOT";   // the Arduino Nano listens here
    localparam [39:0] ADDR_RX = "LQARD";   // the Arduino Nano sends here

    localparam [23:0] GAP_CLKS     = 24'd100;          //   2 us CSN high between commands
    localparam [23:0] CE_CLKS      = 24'd1_000;        //  20 us CE pulse (needs > 10 us)
    localparam [23:0] POLL_CLKS    = 24'd5_000;        // 100 us between STATUS polls (send)
    localparam [23:0] RX_POLL_CLKS = 24'd25_000;       // 500 us between STATUS polls (listen)
    localparam [23:0] SETTLE_CLKS  = 24'd100_000;      //   2 ms after power-up (needs 1.5 ms)
    localparam [23:0] RX_SETTLE    = 24'd7_500;        // 150 us after CE high (needs 130 us)
    localparam [23:0] POLL_TIMEOUT = 24'd3_000_000;    //  60 ms (15 retries take ~27 ms)
    localparam [23:0] RETRY_CLKS   = 24'd5_000_000;    // 100 ms before a new setup try
    localparam [23:0] ACK_CLKS     = 24'd1_500_000;    //  30 ms listening before rx_valid (15 retries take ~26 ms)

    // steps: setup, then the send steps or the listen steps
    localparam [4:0] P_CONFIG   = 5'd0,  P_EN_AA    = 5'd1,  P_EN_RXADDR = 5'd2,
                     P_AW       = 5'd3,  P_RETR     = 5'd4,  P_RF_CH     = 5'd5,
                     P_RF_SETUP = 5'd6,  P_DYNPD    = 5'd7,  P_FEATURE   = 5'd8,
                     P_RX_PW    = 5'd9,  P_TX_ADDR  = 5'd10, P_RX_ADDR   = 5'd11,
                     P_RD_CONF  = 5'd12, P_RD_AW    = 5'd13, P_RD_CH     = 5'd14,
                     P_RD_ADDR  = 5'd15, P_FLUSH_TX = 5'd16, P_FLUSH_RX  = 5'd17,
                     P_CLR      = 5'd18,
                     P_PAYLOAD  = 5'd19, P_POLL     = 5'd20, P_CLR2      = 5'd21,
                     P_FLUSH2   = 5'd22,
                     P_RX_POLL  = 5'd23, P_RX_READ  = 5'd24, P_RX_CLR    = 5'd25;

    localparam [2:0] S_IDLE = 3'd0, S_LOAD = 3'd1, S_BYTE = 3'd2, S_WAIT = 3'd3,
                     S_GAP  = 3'd4, S_AFTER = 3'd5, S_DELAY = 3'd6, S_REPORT = 3'd7;

    reg [2:0]   state;
    reg [4:0]   step;
    reg [4:0]   len, idx;
    reg [7:0]   buf_ [0:16];
    reg [7:0]   rx   [0:16];
    reg [23:0]  dly;
    reg [2:0]   dly_next;
    reg [23:0]  poll_cnt;
    reg         polling;
    reg         mode_rx;      // the running setup: 1 = listen, 0 = send
    reg         send_req;     // a send is waiting
    reg [127:0] tx_copy;
    reg         acked;
    reg [7:0]   config_rb, aw_rb, rfch_rb;

    // one SPI byte: it has finished when spi_busy has gone high and then low,
    // or if spi_busy has not gone high within 255 clocks of spi_start
    reg         seen_busy;
    reg [7:0]   rise_wait;
    wire        byte_done = !spi_start && (seen_busy ? !spi_busy : (rise_wait == 8'hFF));

    wire [39:0] addr       = mode_rx ? ADDR_RX : ADDR_TX;
    wire [7:0]  config_val = mode_rx ? 8'h0F : 8'h0E;    // PWR_UP, EN_CRC, CRCO (2 bytes), PRIM_RX

    // STATUS (rx[0] of a NOP): bit 7 is always 0, so 0xFF means no radio.
    // RX_P_NO (bits 3:1) is 7 when the RX FIFO is empty.
    wire        st_ok      = (rx[0][7] == 1'b0);
    wire        rx_waiting = st_ok && (rx[0][3:1] != 3'b111) && (rx[0][3:1] != 3'b110);

    integer i;

    // load buf_ / len for the current step
    task load_cmd;
        begin
            for (i = 0; i < 17; i = i + 1) buf_[i] <= 8'hFF;
            len <= 5'd2;
            case (step)
                P_CONFIG:    begin buf_[0] <= 8'h20; buf_[1] <= config_val;      end
                P_EN_AA:     begin buf_[0] <= 8'h21; buf_[1] <= 8'h01;           end  // auto-ACK pipe 0
                P_EN_RXADDR: begin buf_[0] <= 8'h22; buf_[1] <= 8'h01;           end  // pipe 0
                P_AW:        begin buf_[0] <= 8'h23; buf_[1] <= 8'h03;           end  // 5-byte address
                P_RETR:      begin buf_[0] <= 8'h24; buf_[1] <= 8'h5F;           end  // 1500 us, 15 retries
                P_RF_CH:     begin buf_[0] <= 8'h25; buf_[1] <= {1'b0, CHANNEL}; end
                P_RF_SETUP:  begin buf_[0] <= 8'h26; buf_[1] <= 8'h06;           end  // 1 Mbps, 0 dBm
                P_DYNPD:     begin buf_[0] <= 8'h3C; buf_[1] <= 8'h00;           end
                P_FEATURE:   begin buf_[0] <= 8'h3D; buf_[1] <= 8'h00;           end
                P_RX_PW:     begin buf_[0] <= 8'h31; buf_[1] <= 8'd16;           end  // 16-byte payload
                P_TX_ADDR, P_RX_ADDR: begin
                    buf_[0] <= (step == P_TX_ADDR) ? 8'h30 : 8'h2A;
                    buf_[1] <= addr[39:32]; buf_[2] <= addr[31:24]; buf_[3] <= addr[23:16];
                    buf_[4] <= addr[15:8];  buf_[5] <= addr[7:0];
                    len <= 5'd6;
                end
                P_RD_CONF:   buf_[0] <= 8'h00;
                P_RD_AW:     buf_[0] <= 8'h03;
                P_RD_CH:     buf_[0] <= 8'h05;
                P_RD_ADDR:   begin buf_[0] <= 8'h0A; len <= 5'd6; end
                P_FLUSH_TX, P_FLUSH2: begin buf_[0] <= 8'hE1; len <= 5'd1; end
                P_FLUSH_RX:  begin buf_[0] <= 8'hE2; len <= 5'd1; end
                P_CLR, P_CLR2: begin buf_[0] <= 8'h27; buf_[1] <= 8'h70; end
                P_PAYLOAD: begin
                    buf_[0] <= 8'hA0;
                    for (i = 0; i < 16; i = i + 1) buf_[i + 1] <= tx_copy[127 - 8*i -: 8];
                    len <= 5'd17;
                end
                P_POLL, P_RX_POLL: begin buf_[0] <= 8'hFF; len <= 5'd1; end   // NOP returns STATUS
                P_RX_READ:   begin buf_[0] <= 8'h61; len <= 5'd17; end        // R_RX_PAYLOAD
                P_RX_CLR:    begin buf_[0] <= 8'h27; buf_[1] <= 8'h40; end    // clear RX_DR
                default:     begin buf_[0] <= 8'hFF; len <= 5'd1; end
            endcase
        end
    endtask

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            step        <= P_CONFIG;
            len         <= 5'd1;
            idx         <= 5'd0;
            spi_start   <= 1'b0;
            spi_tx_data <= 8'h00;
            nrf_csn     <= 1'b1;
            nrf_ce      <= 1'b0;
            seen_busy   <= 1'b0;
            rise_wait   <= 8'd0;
            dly         <= 24'd0;
            dly_next    <= S_IDLE;
            poll_cnt    <= 24'd0;
            polling     <= 1'b0;
            mode_rx     <= 1'b1;
            send_req    <= 1'b0;
            tx_copy     <= 128'd0;
            acked       <= 1'b0;
            config_rb   <= 8'h00;
            aw_rb       <= 8'h00;
            rfch_rb     <= 8'h00;
            radio_ok    <= 1'b0;
            rx_valid    <= 1'b0;
            // rx_payload keeps the last packet
            tx_done     <= 1'b0;
            tx_acked    <= 1'b0;
        end else begin
            spi_start <= 1'b0;
            rx_valid  <= 1'b0;
            tx_done   <= 1'b0;

            if (spi_start) begin
                seen_busy <= 1'b0;
                rise_wait <= 8'd0;
            end else if (!seen_busy) begin
                if (spi_busy)                seen_busy <= 1'b1;
                else if (rise_wait != 8'hFF) rise_wait <= rise_wait + 1'b1;
            end

            if (polling)
                poll_cnt <= poll_cnt + 1'b1;

            case (state)
                // start a setup: a waiting send first, else listen
                S_IDLE: begin
                    nrf_ce <= 1'b0;
                    if (send_req || listen) begin
                        mode_rx <= !send_req;
                        step    <= P_CONFIG;
                        state   <= S_LOAD;
                    end
                end

                S_LOAD: begin
                    load_cmd;
                    idx   <= 5'd0;
                    state <= S_BYTE;
                end

                S_BYTE: begin
                    nrf_csn     <= 1'b0;                     // select the radio
                    spi_tx_data <= buf_[idx];
                    spi_start   <= 1'b1;
                    state       <= S_WAIT;
                end

                S_WAIT: begin
                    if (byte_done) begin
                        rx[idx] <= spi_rx_data;
                        if (idx == len - 1'b1) begin
                            nrf_csn  <= 1'b1;                // end of the command
                            dly      <= GAP_CLKS;
                            dly_next <= S_AFTER;
                            state    <= S_DELAY;
                        end else begin
                            idx   <= idx + 1'b1;
                            state <= S_BYTE;
                        end
                    end
                end

                S_DELAY: begin
                    if (dly != 24'd0) dly <= dly - 1'b1;
                    else              state <= dly_next;
                end

                S_AFTER: begin
                    state <= S_LOAD;
                    step  <= step + 1'b1;

                    case (step)
                        P_RD_CONF: config_rb <= rx[1];
                        P_RD_AW:   aw_rb     <= rx[1];
                        P_RD_CH:   rfch_rb   <= rx[1];

                        P_RD_ADDR: begin
                            if ((config_rb == config_val) && (aw_rb == 8'h03) &&
                                (rfch_rb == {1'b0, CHANNEL}) &&
                                ({rx[1], rx[2], rx[3], rx[4], rx[5]} == addr)) begin
                                radio_ok <= 1'b1;
                                dly      <= SETTLE_CLKS;     // let the oscillator start
                                dly_next <= S_LOAD;
                                state    <= S_DELAY;
                            end else begin
                                // the radio is not answering: end a send, try again later
                                radio_ok <= 1'b0;
                                if (!mode_rx) begin
                                    send_req <= 1'b0;
                                    tx_done  <= 1'b1;
                                    tx_acked <= 1'b0;
                                end
                                dly      <= RETRY_CLKS;
                                dly_next <= S_IDLE;
                                state    <= S_DELAY;
                            end
                        end

                        P_CLR: begin
                            if (mode_rx) begin
                                // listen: CE high
                                nrf_ce   <= 1'b1;
                                step     <= P_RX_POLL;
                                dly      <= RX_SETTLE;
                                dly_next <= S_LOAD;
                                state    <= S_DELAY;
                            end
                        end

                        // ---------------- send ----------------
                        P_PAYLOAD: begin
                            // pulse CE: the radio sends the packet and waits for the ACK
                            send_req <= 1'b0;
                            nrf_ce   <= 1'b1;
                            dly      <= CE_CLKS;
                            dly_next <= S_GAP;
                            state    <= S_DELAY;
                            poll_cnt <= 24'd0;
                            polling  <= 1'b1;
                        end

                        P_POLL: begin
                            if (st_ok && rx[0][5]) begin              // TX_DS: ACK received
                                acked   <= 1'b1;
                                polling <= 1'b0;
                            end else if (st_ok && rx[0][4]) begin     // MAX_RT: no ACK
                                acked   <= 1'b0;
                                polling <= 1'b0;
                            end else if (poll_cnt >= POLL_TIMEOUT) begin
                                acked   <= 1'b0;
                                polling <= 1'b0;
                            end else begin
                                step     <= P_POLL;                   // poll again
                                dly      <= POLL_CLKS;
                                dly_next <= S_LOAD;
                                state    <= S_DELAY;
                            end
                        end

                        P_FLUSH2: begin
                            tx_done  <= 1'b1;
                            tx_acked <= acked;
                            state    <= S_IDLE;
                        end

                        // ---------------- listen ----------------
                        P_RX_POLL: begin
                            if (send_req || !listen) begin
                                nrf_ce <= 1'b0;                       // stop listening
                                state  <= S_IDLE;
                            end else if (rx_waiting) begin            // a packet is in the RX FIFO
                                step <= P_RX_READ;
                            end else begin
                                step     <= P_RX_POLL;
                                dly      <= RX_POLL_CLKS;
                                dly_next <= S_LOAD;
                                state    <= S_DELAY;
                            end
                        end

                        P_RX_READ: begin
                            rx_payload <= {rx[1],  rx[2],  rx[3],  rx[4],  rx[5],  rx[6],
                                           rx[7],  rx[8],  rx[9],  rx[10], rx[11], rx[12],
                                           rx[13], rx[14], rx[15], rx[16]};
                        end

                        P_RX_CLR: begin
                            // CE stays high: the radio still acknowledges the
                            // packet if the other radio has to send it again
                            step     <= P_RX_POLL;
                            dly      <= ACK_CLKS;
                            dly_next <= S_REPORT;
                            state    <= S_DELAY;
                        end

                        default: ;
                    endcase
                end

                // end of the CE pulse, then poll STATUS until the send has finished
                S_GAP: begin
                    nrf_ce <= 1'b0;
                    step   <= P_POLL;
                    state  <= S_LOAD;
                end

                // report the packet in rx_payload, then look for the next one
                S_REPORT: begin
                    rx_valid <= 1'b1;
                    state    <= S_LOAD;
                end

                default: state <= S_IDLE;
            endcase

            // a send request (after the case, so a new request is never lost)
            if (send) begin
                send_req <= 1'b1;
                tx_copy  <= tx_payload;
            end
        end
    end

endmodule
