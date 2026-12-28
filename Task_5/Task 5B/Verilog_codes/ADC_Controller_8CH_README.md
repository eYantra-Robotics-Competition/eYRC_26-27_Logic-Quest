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

The ADC also needs the clock itself, so connect `adc_sck` to the ADC's clock pin too.

## Pin connections

**FPGA to ADC.** The ADC is already wired to the FPGA on the board, so you don't connect any wires
here. Only assign these pins in Quartus, with the I/O standard 3.3-V LVTTL:

| Signal | Port of this module | Direction (FPGA) | FPGA pin |
|---|---|---|:---:|
| `CLOCK_50` | none, use it to make `adc_sck` | input | PIN_R8 |
| `ADC_SCLK` | `adc_sck` | output | PIN_B14 |
| `ADC_CS_N` | `adc_cs_n` | output | PIN_A10 |
| `ADC_SADDR` | `din` | output | PIN_B10 |
| `ADC_SDAT` | `dout` | input | PIN_A9 |

**Line sensors to ADC.** Connect the sensors with wires to the 2x13 header (JP3) of the DE0-Nano.
These pins go straight to the ADC, so you don't assign them in Quartus:

| Header pin | Name in the manual | Connect to | Value |
|:---:|---|---|---|
| 24 | Analog_In0 | Output of the sensor for channel 0 | `ch0_value` |
| 25 | Analog_In1 | Output of the sensor for channel 1 | `ch1_value` |
| 22 | Analog_In2 | Output of the sensor for channel 2 | `ch2_value` |
| 21 | Analog_In3 | Output of the sensor for channel 3 | `ch3_value` |
| 23 | Analog_In4 | Output of the sensor for channel 4 | `ch4_value` |
| 26 | GND | Ground of the sensors | |
| 1 | VCC3P3 | 3.3 V supply, if your sensors run on 3.3 V | |

- The channels are not in order on the header, so check each pin number before you connect it.
- A sensor output must never go above 3.3 V, or it can damage the board.
- Always connect the ground of the sensors to pin 26, even if they have their own supply. Without a
  common ground, the readings are wrong.

Figures 3-10 and 3-12 in the DE0-Nano user manual (pages 21 and 22) show the header and where its
pin 1 is.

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
