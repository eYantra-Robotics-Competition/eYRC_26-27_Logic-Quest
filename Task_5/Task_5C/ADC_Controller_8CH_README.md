# Task 5C - ADC module

`ADC_Controller_8CH.v` reads all 8 channels of the ADC on the DE0-Nano (ADC128S022, 12 bits), one
after the other, without stopping. The five line sensors of the bot are on channels 0 to 4. Don't
change this file.

What your design must do is in the Task 5C instructions in the Logic Quest theme book, on the
[e-Yantra portal](https://portal.e-yantra.org).

## Ports

| Port | Direction | Width | What it does |
|---|---|:---:|---|
| `adc_sck` | input | 1 | The 3.125 MHz clock, which your design makes from the 50 MHz clock |
| `dout` | input | 1 | From the ADC's data output |
| `adc_cs_n` | output | 1 | To the ADC's chip select |
| `din` | output | 1 | To the ADC's address input |
| `ch0_value` to `ch7_value` | output | 12 each | The last reading of each channel, 0 to 4095 |

The ADC also needs the clock itself, so connect `adc_sck` to the ADC's clock pin too. Find the FPGA
pin numbers of the four ADC signals in the DE0-Nano datasheet (user manual), and assign them in
Quartus.

## How to use it

**Make the clock.** Divide the 50 MHz clock by 16 to get 3.125 MHz. The ADC works up to 3.2 MHz, so
the 5 MHz clock from Task 1A is too fast. The clock must be high at power on, so give its register
the starting value 1, as in the example. If it starts low, the module reads each bit one clock too
early, and every reading is half of what it should be.

**Read the values.** The module has no reset and no start signal: it runs as long as `adc_sck` runs.
All 8 values are ready about 50 us after power on. After that, each channel gets a new value about
every 41 us, and keeps it until the next one. The values change on the falling edge of `adc_sck`, so
read them on its rising edge.

**Use the line sensors.** A sensor gives a lower value on black than on white. The values depend on
the height of the sensors and the light around them. So look at the values of your own bot on black
and on white first, and choose a threshold between the two.

The ADC has its own pins, so it doesn't share the SPI bus of the RFID and nRF modules.

## Example

This example makes the clock, and shows the upper 8 bits of channel 0 on the DE0-Nano's green LEDs.
In your top module, declare the LED port as `output reg [7:0] LED`. `ADC_SCLK`, `ADC_CS_N`,
`ADC_SADDR` and `ADC_SDAT` are the ports for the four ADC pins:

```verilog
reg  [2:0]  clk_count = 0;
reg         adc_sck   = 1;                  // must start high
wire [11:0] ch0, ch1, ch2, ch3, ch4;

always @(posedge CLOCK_50) begin            // 50 MHz / 16 = 3.125 MHz
    clk_count <= clk_count + 1'b1;
    if (clk_count == 7) adc_sck <= ~adc_sck;
end

assign ADC_SCLK = adc_sck;                  // to the ADC's clock pin

ADC_Controller_8CH adc (
    .adc_sck(adc_sck),
    .dout(ADC_SDAT),
    .adc_cs_n(ADC_CS_N),
    .din(ADC_SADDR),
    .ch0_value(ch0), .ch1_value(ch1), .ch2_value(ch2),
    .ch3_value(ch3), .ch4_value(ch4),
    .ch5_value(), .ch6_value(), .ch7_value()                // not used here
);

always @(posedge adc_sck) LED <= ch0[11:4];
```
