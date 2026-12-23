/*
eYRC26-27: Logic Quest
Task 5C: RFID module, given by e-Yantra. Don't change this file.
How to use it: rfid_reader_README.md, next to this file in the GitHub repository.
*/

module rfid_reader (
    input  wire         clk,
    input  wire         rst_n,

    output reg          spi_start,
    output reg  [7:0]   spi_tx_data,
    input  wire [7:0]   spi_rx_data,
    input  wire         spi_busy,

    output reg          rfid_sda,
    output reg          rfid_rst,

    output reg          reader_ok,
    output reg          tag_present,
    output reg          tag_valid,
    output reg  [127:0] tag_data = 128'd0,
    output reg  [55:0]  tag_uid  = 56'd0
);

    // RC522 registers
    localparam [5:0] REG_COMMAND     = 6'h01, REG_COM_IRQ    = 6'h04, REG_ERROR       = 6'h06,
                     REG_STATUS2     = 6'h08, REG_FIFO_DATA  = 6'h09, REG_FIFO_LEVEL  = 6'h0A,
                     REG_CONTROL     = 6'h0C, REG_BIT_FRAMING = 6'h0D, REG_MODE       = 6'h11,
                     REG_TX_CONTROL  = 6'h14, REG_TX_ASK     = 6'h15, REG_T_MODE      = 6'h2A,
                     REG_T_PRESCALER = 6'h2B, REG_T_RELOAD_H = 6'h2C, REG_T_RELOAD_L  = 6'h2D,
                     REG_VERSION     = 6'h37;

    // RC522 commands
    localparam [7:0] CMD_IDLE = 8'h00, CMD_TRANSCEIVE = 8'h0C, CMD_MF_AUTHENT = 8'h0E,
                     CMD_SOFT_RESET = 8'h0F;

    localparam [31:0] RESET_LOW_CLKS = 32'd250_000;     //   5 ms
    localparam [31:0] RESET_WAIT     = 32'd2_500_000;   //  50 ms
    localparam [31:0] POLL_GAP       = 32'd5_000_000;   // 100 ms
    localparam [31:0] RETRY_GAP      = 32'd10_000_000;  // 200 ms
    localparam [31:0] CS_GAP         = 32'd50;          //   1 us
    localparam [15:0] IRQ_POLLS      = 16'd2000;

    localparam [1:0] TR_OK = 2'd0, TR_TIMEOUT = 2'd1, TR_ERROR = 2'd2;

    // states
    localparam [5:0]
        // setup
        M_RST_LOW  = 6'd0,  M_SOFT     = 6'd1,  M_SOFT_WAIT = 6'd2,
        M_I_TMODE  = 6'd3,  M_I_TPRE   = 6'd4,  M_I_TRL    = 6'd5,  M_I_TRH     = 6'd6,
        M_I_ASK    = 6'd7,  M_I_MODE   = 6'd8,  M_I_TXC_RD = 6'd9,  M_I_TXC_WR  = 6'd10,
        M_I_VER    = 6'd11, M_I_VER_CHK = 6'd12,
        // one look for a tag
        M_POLL     = 6'd13, M_WUPA_CHK = 6'd14, M_AC       = 6'd15, M_AC_CHK    = 6'd16,
        M_SEL      = 6'd17, M_SEL_CHK  = 6'd18, M_AUTH     = 6'd19, M_AUTH_CHK  = 6'd20,
        M_AUTH_ST  = 6'd21, M_READ     = 6'd22, M_READ_CHK = 6'd23, M_HALT      = 6'd24,
        M_STOP     = 6'd25, M_WAIT     = 6'd26,
        // send to the tag and receive its answer
        T_START    = 6'd30, T_IRQ      = 6'd31, T_FLUSH    = 6'd32, T_FRAME     = 6'd33,
        T_FIFO     = 6'd34, T_CRC_HI   = 6'd35, T_CMD      = 6'd36, T_SEND      = 6'd37,
        T_POLL     = 6'd38, T_CHECK    = 6'd39, T_ERR      = 6'd40, T_ERR_CHK   = 6'd41,
        T_LEVEL    = 6'd42, T_BITS     = 6'd43, T_RX       = 6'd44, T_RX_STORE  = 6'd45,
        // one register access, and a delay
        R_ADDR     = 6'd50, R_WAIT_ADDR = 6'd51, R_DATA    = 6'd52, R_WAIT_DATA = 6'd53,
        S_DELAY    = 6'd54;

    reg [5:0]  state, reg_ret, tr_ret, dly_ret;
    reg [31:0] dly;

    reg        op_rd;
    reg [5:0]  op_addr;
    reg [7:0]  op_data;
    reg [7:0]  rdata;

    reg        seen_busy;
    reg [7:0]  rise_wait;
    wire       byte_done = !spi_start && (seen_busy ? !spi_busy : (rise_wait == 8'hFF));

    reg [7:0]  tx_buf [0:11];
    reg [4:0]  tx_len;
    reg [2:0]  tx_bits;
    reg        tx_crc;
    reg        tx_auth;
    reg [7:0]  rx_buf [0:15];
    reg [7:0]  rx_len;
    reg [1:0]  tr_res;
    reg [4:0]  idx;
    reg [15:0] crc;
    reg [15:0] polls;

    reg        cascade;
    reg [7:0]  u0, u1, u2, u3, bcc;
    reg [23:0] cl1;

    wire [55:0] uid_now = cascade ? {cl1, u0, u1, u2, u3} : {24'd0, u0, u1, u2, u3};
    wire [7:0]  sel_cmd = cascade ? 8'h95 : 8'h93;

    // CRC_A (ISO 14443-3)
    function [15:0] crc_a;
        input [15:0] c_in;
        input [7:0]  d_in;
        reg   [7:0]  d;
        begin
            d     = d_in ^ c_in[7:0];
            d     = d ^ (d << 4);
            crc_a = (c_in >> 8) ^ (d << 8) ^ (d << 3) ^ (d >> 4);
        end
    endfunction

    task reg_wr(input [5:0] a, input [7:0] v, input [5:0] next);
        begin
            op_rd <= 1'b0; op_addr <= a; op_data <= v; reg_ret <= next; state <= R_ADDR;
        end
    endtask

    task reg_rd(input [5:0] a, input [5:0] next);
        begin
            op_rd <= 1'b1; op_addr <= a; op_data <= 8'h00; reg_ret <= next; state <= R_ADDR;
        end
    endtask

    task wait_clks(input [31:0] n, input [5:0] next);
        begin
            dly <= n; dly_ret <= next; state <= S_DELAY;
        end
    endtask

    task transceive(input [4:0] n, input [2:0] bits, input with_crc, input [5:0] next);
        begin
            tx_len <= n; tx_bits <= bits; tx_crc <= with_crc; tx_auth <= 1'b0;
            tr_ret <= next; state <= T_START;
        end
    endtask

    integer i;

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= M_RST_LOW;
            reg_ret     <= M_RST_LOW;
            tr_ret      <= M_RST_LOW;
            dly_ret     <= M_RST_LOW;
            dly         <= RESET_LOW_CLKS;
            spi_start   <= 1'b0;
            spi_tx_data <= 8'h00;
            rfid_sda    <= 1'b1;
            rfid_rst    <= 1'b1;
            seen_busy   <= 1'b0;
            rise_wait   <= 8'd0;
            op_rd       <= 1'b0;
            op_addr     <= 6'd0;
            op_data     <= 8'h00;
            rdata       <= 8'h00;
            tx_len      <= 5'd0;
            tx_bits     <= 3'd0;
            tx_crc      <= 1'b0;
            tx_auth     <= 1'b0;
            rx_len      <= 8'd0;
            tr_res      <= TR_OK;
            idx         <= 5'd0;
            crc         <= 16'h6363;
            polls       <= 16'd0;
            cascade     <= 1'b0;
            u0 <= 8'h00; u1 <= 8'h00; u2 <= 8'h00; u3 <= 8'h00; bcc <= 8'h00;
            cl1         <= 24'd0;
            reader_ok   <= 1'b0;
            tag_present <= 1'b0;
            tag_valid   <= 1'b0;
        end else begin
            spi_start <= 1'b0;
            tag_valid <= 1'b0;

            if (spi_start) begin
                seen_busy <= 1'b0;
                rise_wait <= 8'd0;
            end else if (!seen_busy) begin
                if (spi_busy)                seen_busy <= 1'b1;
                else if (rise_wait != 8'hFF) rise_wait <= rise_wait + 1'b1;
            end

            case (state)

            // setup
            M_RST_LOW: begin
                rfid_rst <= 1'b0;
                if (dly != 32'd0) dly <= dly - 1'b1;
                else begin
                    rfid_rst <= 1'b1;
                    wait_clks(RESET_WAIT, M_SOFT);
                end
            end

            M_SOFT:      reg_wr(REG_COMMAND, CMD_SOFT_RESET, M_SOFT_WAIT);
            M_SOFT_WAIT: wait_clks(RESET_WAIT, M_I_TMODE);
            M_I_TMODE:   reg_wr(REG_T_MODE,      8'h8D, M_I_TPRE);
            M_I_TPRE:    reg_wr(REG_T_PRESCALER, 8'h3E, M_I_TRL);
            M_I_TRL:     reg_wr(REG_T_RELOAD_L,  8'h1E, M_I_TRH);
            M_I_TRH:     reg_wr(REG_T_RELOAD_H,  8'h00, M_I_ASK);
            M_I_ASK:     reg_wr(REG_TX_ASK,      8'h40, M_I_MODE);
            M_I_MODE:    reg_wr(REG_MODE,        8'h3D, M_I_TXC_RD);
            M_I_TXC_RD:  reg_rd(REG_TX_CONTROL, M_I_TXC_WR);
            M_I_TXC_WR:  reg_wr(REG_TX_CONTROL, rdata | 8'h03, M_I_VER);
            M_I_VER:     reg_rd(REG_VERSION, M_I_VER_CHK);

            M_I_VER_CHK: begin
                if (rdata != 8'h00 && rdata != 8'hFF) begin
                    reader_ok <= 1'b1;
                    wait_clks(POLL_GAP, M_POLL);
                end else begin
                    reader_ok <= 1'b0;
                    wait_clks(RETRY_GAP, M_SOFT);
                end
            end

            // one look for a tag: wake the tag
            M_POLL: begin
                cascade   <= 1'b0;
                tx_buf[0] <= 8'h52;
                transceive(5'd1, 3'd7, 1'b0, M_WUPA_CHK);
            end

            M_WUPA_CHK: begin
                if (tr_res == TR_OK && rx_len >= 8'd2) begin
                    state <= M_AC;
                end else begin
                    tag_present <= 1'b0;
                    wait_clks(POLL_GAP, M_POLL);
                end
            end

            // read its serial number
            M_AC: begin
                tx_buf[0] <= sel_cmd;
                tx_buf[1] <= 8'h20;
                transceive(5'd2, 3'd0, 1'b0, M_AC_CHK);
            end

            M_AC_CHK: begin
                if (tr_res == TR_OK && rx_len >= 8'd5 &&
                    (rx_buf[0] ^ rx_buf[1] ^ rx_buf[2] ^ rx_buf[3]) == rx_buf[4]) begin
                    u0 <= rx_buf[0]; u1 <= rx_buf[1]; u2 <= rx_buf[2]; u3 <= rx_buf[3];
                    bcc   <= rx_buf[4];
                    state <= M_SEL;
                end else begin
                    state <= M_HALT;
                end
            end

            // select it
            M_SEL: begin
                tx_buf[0] <= sel_cmd; tx_buf[1] <= 8'h70;
                tx_buf[2] <= u0; tx_buf[3] <= u1; tx_buf[4] <= u2; tx_buf[5] <= u3;
                tx_buf[6] <= bcc;
                transceive(5'd7, 3'd0, 1'b1, M_SEL_CHK);
            end

            M_SEL_CHK: begin
                if (tr_res == TR_OK && rx_len >= 8'd1) begin
                    if (rx_buf[0][2]) begin
                        if (!cascade) begin
                            cl1     <= {u1, u2, u3};
                            cascade <= 1'b1;
                            state   <= M_AC;
                        end else begin
                            state   <= M_HALT;
                        end
                    end else begin
                        tag_present <= 1'b1;
                        tag_uid     <= uid_now;
                        state       <= rx_buf[0][3] ? M_AUTH : M_READ;
                    end
                end else begin
                    state <= M_HALT;
                end
            end

            // MIFARE Classic only: unlock block 4
            M_AUTH: begin
                tx_buf[0] <= 8'h60; tx_buf[1] <= 8'h04;
                for (i = 2; i < 8; i = i + 1) tx_buf[i] <= 8'hFF;
                tx_buf[8] <= u0; tx_buf[9] <= u1; tx_buf[10] <= u2; tx_buf[11] <= u3;
                tx_len  <= 5'd12; tx_bits <= 3'd0; tx_crc <= 1'b0; tx_auth <= 1'b1;
                tr_ret  <= M_AUTH_CHK;
                state   <= T_START;
            end

            M_AUTH_CHK: begin
                if (tr_res == TR_OK) reg_rd(REG_STATUS2, M_AUTH_ST);
                else                 state <= M_HALT;
            end

            M_AUTH_ST: begin
                if (rdata[3]) state <= M_READ;
                else          state <= M_HALT;
            end

            // read 16 bytes
            M_READ: begin
                tx_buf[0] <= 8'h30; tx_buf[1] <= 8'h04;
                transceive(5'd2, 3'd0, 1'b1, M_READ_CHK);
            end

            M_READ_CHK: begin
                if (tr_res == TR_OK && rx_len >= 8'd16) begin
                    tag_data <= {rx_buf[0],  rx_buf[1],  rx_buf[2],  rx_buf[3],
                                 rx_buf[4],  rx_buf[5],  rx_buf[6],  rx_buf[7],
                                 rx_buf[8],  rx_buf[9],  rx_buf[10], rx_buf[11],
                                 rx_buf[12], rx_buf[13], rx_buf[14], rx_buf[15]};
                    tag_valid <= 1'b1;
                end
                state <= M_HALT;
            end

            // let the tag sleep until the next look
            M_HALT: begin
                tx_buf[0] <= 8'h50; tx_buf[1] <= 8'h00;
                transceive(5'd2, 3'd0, 1'b1, M_STOP);
            end

            M_STOP: reg_wr(REG_STATUS2, 8'h00, M_WAIT);
            M_WAIT: wait_clks(POLL_GAP, M_POLL);

            // send to the tag and receive its answer
            T_START: reg_wr(REG_COMMAND, CMD_IDLE, T_IRQ);
            T_IRQ:   reg_wr(REG_COM_IRQ, 8'h7F, T_FLUSH);

            T_FLUSH: begin
                crc <= 16'h6363;
                idx <= 5'd0;
                reg_wr(REG_FIFO_LEVEL, 8'h80, T_FRAME);
            end

            T_FRAME: reg_wr(REG_BIT_FRAMING, {5'd0, tx_bits}, T_FIFO);

            T_FIFO: begin
                if (idx < tx_len) begin
                    crc <= crc_a(crc, tx_buf[idx[3:0]]);
                    idx <= idx + 1'b1;
                    reg_wr(REG_FIFO_DATA, tx_buf[idx[3:0]], T_FIFO);
                end else if (tx_crc) begin
                    reg_wr(REG_FIFO_DATA, crc[7:0], T_CRC_HI);
                end else begin
                    state <= T_CMD;
                end
            end

            T_CRC_HI: reg_wr(REG_FIFO_DATA, crc[15:8], T_CMD);

            T_CMD: begin
                polls <= IRQ_POLLS;
                if (tx_auth) reg_wr(REG_COMMAND, CMD_MF_AUTHENT, T_POLL);
                else         reg_wr(REG_COMMAND, CMD_TRANSCEIVE, T_SEND);
            end

            T_SEND: reg_wr(REG_BIT_FRAMING, {1'b1, 4'd0, tx_bits}, T_POLL);
            T_POLL: reg_rd(REG_COM_IRQ, T_CHECK);

            T_CHECK: begin
                if ((rdata & (tx_auth ? 8'h10 : 8'h30)) != 8'h00) begin
                    reg_wr(REG_BIT_FRAMING, {5'd0, tx_bits}, T_ERR);
                end else if (rdata[0] || polls == 16'd0) begin
                    tr_res <= TR_TIMEOUT;
                    rx_len <= 8'd0;
                    state  <= tr_ret;
                end else begin
                    polls <= polls - 1'b1;
                    state <= T_POLL;
                end
            end

            T_ERR: reg_rd(REG_ERROR, T_ERR_CHK);

            T_ERR_CHK: begin
                if ((rdata & 8'h13) != 8'h00) begin
                    tr_res <= TR_ERROR;
                    rx_len <= 8'd0;
                    state  <= tr_ret;
                end else begin
                    reg_rd(REG_FIFO_LEVEL, T_LEVEL);
                end
            end

            T_LEVEL: begin
                rx_len <= rdata;
                idx    <= 5'd0;
                reg_rd(REG_CONTROL, T_BITS);
            end

            T_BITS: state <= T_RX;

            T_RX: begin
                if ({3'd0, idx} < rx_len && idx < 5'd16) begin
                    reg_rd(REG_FIFO_DATA, T_RX_STORE);
                end else begin
                    tr_res <= TR_OK;
                    state  <= tr_ret;
                end
            end

            T_RX_STORE: begin
                rx_buf[idx[3:0]] <= rdata;
                idx   <= idx + 1'b1;
                state <= T_RX;
            end

            // one register access: two SPI bytes
            R_ADDR: begin
                rfid_sda    <= 1'b0;
                spi_tx_data <= {op_rd, op_addr, 1'b0};
                spi_start   <= 1'b1;
                state       <= R_WAIT_ADDR;
            end

            R_WAIT_ADDR: if (byte_done) state <= R_DATA;

            R_DATA: begin
                spi_tx_data <= op_rd ? 8'h00 : op_data;
                spi_start   <= 1'b1;
                state       <= R_WAIT_DATA;
            end

            R_WAIT_DATA: begin
                if (byte_done) begin
                    rdata    <= spi_rx_data;
                    rfid_sda <= 1'b1;
                    wait_clks(CS_GAP, reg_ret);
                end
            end

            S_DELAY: begin
                if (dly != 32'd0) dly <= dly - 1'b1;
                else              state <= dly_ret;
            end

            default: state <= M_RST_LOW;
            endcase
        end
    end

endmodule
