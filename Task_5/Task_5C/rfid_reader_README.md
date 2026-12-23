# Task 5C - RFID module

`rfid_reader.v` reads 16 bytes from an RFID tag, through the RC522 reader on the bot. It reads pages
4 to 7 of the tag, where the Trial Run and the Tester write the tag text. Don't change this file.

What your design must do is in the Task 5C instructions in the Logic Quest theme book, on the
[e-Yantra portal](https://portal.e-yantra.org).

## Ports

| Port | Direction | Width | What it does |
|---|---|:---:|---|
| `clk` | input | 1 | The 50 MHz clock |
| `rst_n` | input | 1 | High: the module runs. Low: it stops, and stays off the SPI bus |
| `tag_valid` | output | 1 | High for one clock each time a tag has been read |
| `tag_data` | output | 128 | The 16 bytes of the last reading |
| `tag_uid` | output | 56 | The 7-byte serial number of the tag |
| `tag_present` | output | 1 | High while a tag is at the reader |
| `reader_ok` | output | 1 | High once the reader has answered |
| `spi_start` | output | 1 | To `start` of your SPI module |
| `spi_tx_data` | output | 8 | To `tx_data` of your SPI module |
| `spi_rx_data` | input | 8 | From `rx_data` of your SPI module |
| `spi_busy` | input | 1 | From `busy` of your SPI module |
| `rfid_sda` | output | 1 | To the pin `RFID_SDA`, the reader's chip select |
| `rfid_rst` | output | 1 | To the pin `RFID_RST`, the reader's reset |

## How to use it

**Connect it to your SPI module.** The RFID module sends and receives its bytes through `t2a_spi`,
your SPI module from Task 2A, with its default parameters: SPI mode 0, MSB first, 8-bit words and a
1 MHz SCLK. For each byte, it makes `spi_start` high for one clock, waits until `spi_busy` goes high
and then low again, and reads the answer from `spi_rx_data`. Leave `cs_out` of the SPI module
unconnected. Each command to the reader is two bytes long, and the chip select must stay low for
both, so the RFID module drives the chip select itself.

**Start it.** Keep `rst_n` low for at least one clock after power on, then make it high. The module
sets up the reader, and then looks for a tag about every 0.1 s.

**Read a tag.** When `tag_valid` goes high, `tag_data` holds the 16 bytes. Byte 0, the first
character of the tag text, is in bits `[127:120]`, byte 1 is in bits `[119:112]`, and so on. The
first reading comes about 0.2 s after `rst_n` goes high. A tag that stays at the reader is read
again at every look. `tag_data` and `tag_uid` keep the last reading, also while `rst_n` is low. The
module also reads MIFARE Classic cards that have the key `FF FF FF FF FF FF`. `tag_data` then holds
block 4 of the card. A 4-byte serial number is in bits `[31:0]` of `tag_uid`.

**Share the SPI bus.** Keep `rst_n` low while the nRF module uses the bus. The RFID module then
starts no SPI transfer, and keeps `rfid_sda` high. A byte may still be on the bus when you make
`rst_n` low. So wait a few clocks, and then until `busy` of your SPI module is low, before the nRF
module starts. If your design has no nRF module yet, keep the pin `NRF_CSN` high, so that the radio
stays off the bus.

## Example

This example shows the first character of the tag text on the DE0-Nano's green LEDs. In your top
module, declare the port as `output reg [7:0] LED`:

```verilog
wire         tag_valid;
wire [127:0] tag_data;

rfid_reader reader (
    .clk(CLOCK_50), .rst_n(rst_n),
    .tag_valid(tag_valid), .tag_data(tag_data),
    .tag_uid(), .tag_present(), .reader_ok(),               // not used here
    .spi_start(spi_start), .spi_tx_data(spi_tx_data),       // to your SPI module
    .spi_rx_data(spi_rx_data), .spi_busy(spi_busy),         // from your SPI module
    .rfid_sda(RFID_SDA), .rfid_rst(RFID_RST)
);

always @(posedge CLOCK_50)
    if (tag_valid) LED <= tag_data[127:120];
```
