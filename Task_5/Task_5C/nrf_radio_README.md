# Task 5C - nRF module

`nrf_radio.v` sends and receives packets of 16 bytes through the nRF24L01 radio on the bot. It sets
up the radio itself, with the settings of the radio on the Arduino Nano: channel 76, 1 Mbps, a
2-byte CRC and automatic acknowledgement. It listens on the address `LQARD`, and sends to `LQBOT`.
Don't change this file.

What your design must do is in the Task 5C instructions in the Logic Quest theme book, on the
[e-Yantra portal](https://portal.e-yantra.org).

## Ports

| Port | Direction | Width | What it does |
|---|---|:---:|---|
| `clk` | input | 1 | The 50 MHz clock |
| `rst_n` | input | 1 | High: the module runs. Low: it stops, and stays off the SPI bus |
| `listen` | input | 1 | High: the radio listens for packets |
| `rx_valid` | output | 1 | High for one clock each time a packet has arrived |
| `rx_payload` | output | 128 | The 16 bytes of the last packet that arrived |
| `send` | input | 1 | Make it high for one clock to send a packet |
| `tx_payload` | input | 128 | The 16 bytes to send |
| `tx_done` | output | 1 | High for one clock when the send has finished |
| `tx_acked` | output | 1 | While `tx_done` is high: 1 = the packet was acknowledged, 0 = it wasn't |
| `radio_ok` | output | 1 | High once the radio has answered |
| `spi_start` | output | 1 | To `start` of your SPI module |
| `spi_tx_data` | output | 8 | To `tx_data` of your SPI module |
| `spi_rx_data` | input | 8 | From `rx_data` of your SPI module |
| `spi_busy` | input | 1 | From `busy` of your SPI module |
| `nrf_csn` | output | 1 | To the pin `NRF_CSN`, the radio's chip select |
| `nrf_ce` | output | 1 | To the pin `NRF_CE`, the radio's chip enable |

## How to use it

**Connect it to your SPI module.** The nRF module sends and receives its bytes through `t2a_spi`,
your SPI module from Task 2A, with its default parameters: SPI mode 0, MSB first, 8-bit words and a
1 MHz SCLK. For each byte, it makes `spi_start` high for one clock, waits until `spi_busy` goes high
and then low again, and reads the answer from `spi_rx_data`. Leave `cs_out` of the SPI module
unconnected. A command to the radio is up to 17 bytes long, and the chip select must stay low for
all of them, so the nRF module drives the chip select itself.

**Start it.** Keep `rst_n` low for at least one clock after power on, then make it high. If `listen`
is high, the radio can receive about 3 ms later.

**Receive a packet.** Keep `listen` high. When `rx_valid` goes high, `rx_payload` holds the packet.
Byte 0, the first character of the message, is in bits `[127:120]`, byte 1 is in bits `[119:112]`,
and so on. `rx_valid` comes 30 ms after the packet. In that time, the radio can acknowledge the
packet again if the first acknowledgement got lost. `rx_payload` keeps the last packet, also while
`rst_n` is low.

**Send a packet.** Put the 16 bytes on `tx_payload`, and make `send` high for one clock. For
example, `{"HI", 112'd0}` is the text `HI` followed by 14 bytes of `0x00`. The module takes its own
copy of `tx_payload` in that clock. When `tx_done` goes high, look at `tx_acked`: if it is 0, the
packet was not acknowledged, and you can send it again. A send takes about 3 ms, or up to about 30
ms if the radio has to repeat the packet (it does so up to 15 times). Wait for `tx_done` before the
next send. If `listen` is high, the module listens again after the send.

**Share the SPI bus.** Keep `rst_n` low while the RFID module uses the bus. The nRF module then
starts no SPI transfer, keeps `nrf_csn` high, and receives nothing. A byte may still be on the bus
when you make `rst_n` low. So wait a few clocks, and then until `busy` of your SPI module is low,
before the RFID module starts. If your design has no RFID module yet, keep the pins `RFID_SDA` and
`RFID_RST` high, so that the reader stays off the bus.

## Example

This example sends every packet that it receives back to the Arduino Nano. `rx_valid` is high for
one clock, so it can start the send directly:

```verilog
wire         rx_valid;
wire [127:0] rx_payload;

nrf_radio radio (
    .clk(CLOCK_50), .rst_n(rst_n),
    .listen(1'b1), .rx_valid(rx_valid), .rx_payload(rx_payload),
    .send(rx_valid), .tx_payload(rx_payload),
    .tx_done(), .tx_acked(), .radio_ok(),                   // not used here
    .spi_start(spi_start), .spi_tx_data(spi_tx_data),       // to your SPI module
    .spi_rx_data(spi_rx_data), .spi_busy(spi_busy),         // from your SPI module
    .nrf_csn(NRF_CSN), .nrf_ce(NRF_CE)
);
```
