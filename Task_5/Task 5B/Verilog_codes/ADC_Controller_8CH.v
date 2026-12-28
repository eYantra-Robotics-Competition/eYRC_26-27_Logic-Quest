/*
Module ADC_Controller_8CH

Reads ALL 8 channels of the DE0-Nano built-in 12-bit ADC (ADC128S022).
Same design/style as the 3-channel ADC_Controller, generalised to scan
channels 0..7 and present each on its own 12-bit output.

ADC Controller design

Input   :  adc_sck : 3.125MHz Clock (max 3.25 MHz) (from frequency scaling block)
           dout    : digital output from ADC128S022 (serial 12-bit)

Output  :  adc_cs_n : Chip Select
           din      : Ch. address input to ADC128S022
           ch0_value .. ch7_value : 12-bit output of channels 0..7
*/

// Module Declaration
module ADC_Controller_8CH(
    input  dout, adc_sck,
    output adc_cs_n, din,
    output [11:0] ch0_value, ch1_value, ch2_value, ch3_value,
    output [11:0] ch4_value, ch5_value, ch6_value, ch7_value
);

// Declaring registers
reg[11:0] dout_chx;
reg[11:0] dout_ch [0:7];               // one result register per channel
reg[4:0]  data_counter = 0;
reg[3:0]  din_counter = 0, sp_counter = 0;
reg[2:0]  channel_select = 0, channel = 0;
reg[2:0]  mem1 [0:7];                   // scan order
reg adc_cs = 1, din_temp = 0, init = 1;

always @(negedge adc_sck) begin
    // Initializing the scan order: channels 0..7 in sequence
    if(init == 1) begin
        // memory initialization
        init = 0;
        mem1[0] = 0; mem1[1] = 1; mem1[2] = 2; mem1[3] = 3;
        mem1[4] = 4; mem1[5] = 5; mem1[6] = 6; mem1[7] = 7;
    end
     else begin end

    // Generating digital input signal which holds the analog channel address
    if (din_counter == 0) adc_cs = ~adc_cs;
     else begin end

    if((din_counter >= 2) && (din_counter <= 4)) channel = mem1[channel_select];
    else if(din_counter == 15) begin
            adc_cs = ~adc_cs;
            channel_select = channel_select + 1'b1;   // 3-bit, wraps 7 -> 0
    end
     else begin end

    case(din_counter)
        2: din_temp = channel[2];
        3: din_temp = channel[1];
        4: din_temp = channel[0];
        default: din_temp = 0;
    endcase
    din_counter = din_counter + 1'b1;
end

// Serial In Parallel Out Block
always @(posedge adc_sck) begin
    // Reading Serial Values from dout signal,
    // then shifting that values into parallel data
    if(sp_counter >= 4 && sp_counter <= 15) begin
        dout_chx = {dout_chx[10:0], dout};
    end
     else begin end
    sp_counter = sp_counter + 1'b1;
end

// Channel Mapping Block
always @(negedge adc_sck) begin
    if(data_counter == 16) begin
        data_counter = 0;
        // The ADC128S022 has a 1-frame latency: the word now in dout_chx
        // belongs to the channel addressed in the PREVIOUS frame, while
        // `channel` already holds the current frame's address. Store into
        // (channel - 1) so each channel's data lands in its own slot.
        dout_ch[channel - 1'b1] = dout_chx;   // 3-bit, wraps 0 -> 7
    end
     else begin end
    data_counter = data_counter + 1'b1;
end

// Assigning Outputs to corresponding Registers
assign adc_cs_n  = adc_cs;
assign din       = din_temp;
assign ch0_value = dout_ch[0];
assign ch1_value = dout_ch[1];
assign ch2_value = dout_ch[2];
assign ch3_value = dout_ch[3];
assign ch4_value = dout_ch[4];
assign ch5_value = dout_ch[5];
assign ch6_value = dout_ch[6];
assign ch7_value = dout_ch[7];

endmodule
