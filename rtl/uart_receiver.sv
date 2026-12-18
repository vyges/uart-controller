//=============================================================================
// Module Name: uart_receiver
//=============================================================================
// Description: UART receiver. Waits for a falling edge on the synchronised
//              line, checks the start bit at its middle, samples DATA_WIDTH
//              data bits LSB first, an optional parity bit and the first stop
//              bit at their middles. A frame with a high stop bit raises
//              done_o for one cycle; a low stop bit raises frame_err_o
//              instead. parity_err_o pulses with either when the parity bit
//              is wrong. The divider and parity settings are taken at the
//              start edge and hold for the whole frame.
//
// Author: shivaram@vyges.com
// License: Apache-2.0
//=============================================================================

module uart_receiver #(
    parameter int CLOCK_FREQUENCY = 50_000_000,
    parameter int BAUD_RATE = 115_200,
    parameter int DATA_WIDTH = 8,
    parameter int STOP_BITS = 1,
    parameter bit PARITY_ENABLE = 1'b0,
    parameter string PARITY_TYPE = "even"
) (
    input  logic                    clk_i,
    input  logic                    reset_n_i,
    input  logic                    enable_i,
    input  logic                    rx_i,
    input  logic [15:0]             baud_div_i,     // clock cycles per bit
    input  logic                    parity_en_i,
    input  logic                    parity_odd_i,
    output logic [DATA_WIDTH-1:0]   data_o,
    output logic                    done_o,
    output logic                    busy_o,
    output logic                    parity_err_o,
    output logic                    frame_err_o
);

    typedef enum logic [2:0] {
        RX_IDLE,
        RX_START_BIT,
        RX_DATA_BITS,
        RX_PARITY_BIT,
        RX_STOP_BIT
    } rx_state_t;

    rx_state_t             rx_state;
    logic                  rx_meta, rx_sync, rx_prev;   // two-flop synchroniser and edge history
    logic [15:0]           cnt_q, div_q;
    logic [3:0]            bit_idx_q;
    logic [DATA_WIDTH-1:0] shift_q;
    logic                  parity_en_q, parity_odd_q, parity_q;
    logic                  mid, last;

    // cnt_q is the position, in clock cycles, of the synchronised line inside the current bit.
    assign mid  = (cnt_q == {1'b0, div_q[15:1]});
    assign last = (cnt_q == div_q - 16'd1);

    assign busy_o = (rx_state != RX_IDLE);
    assign data_o = shift_q;

    always_ff @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
            rx_prev <= 1'b1;
        end else begin
            rx_meta <= rx_i;
            rx_sync <= rx_meta;
            rx_prev <= rx_sync;
        end
    end

    always_ff @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            rx_state     <= RX_IDLE;
            cnt_q        <= '0;
            div_q        <= '0;
            bit_idx_q    <= '0;
            shift_q      <= '0;
            parity_en_q  <= 1'b0;
            parity_odd_q <= 1'b0;
            parity_q     <= 1'b0;
            done_o       <= 1'b0;
            parity_err_o <= 1'b0;
            frame_err_o  <= 1'b0;
        end else begin
            done_o       <= 1'b0;
            parity_err_o <= 1'b0;
            frame_err_o  <= 1'b0;
            cnt_q        <= last ? 16'd0 : cnt_q + 16'd1;
            if (!enable_i) begin
                rx_state <= RX_IDLE;
            end else begin
                case (rx_state)
                    RX_IDLE: begin
                        if (rx_prev && !rx_sync) begin          // falling edge: position 0 of the start bit
                            rx_state     <= RX_START_BIT;
                            cnt_q        <= 16'd1;
                            div_q        <= baud_div_i;
                            parity_en_q  <= parity_en_i;
                            parity_odd_q <= parity_odd_i;
                        end
                    end
                    RX_START_BIT: begin
                        if (mid && rx_sync) begin
                            rx_state <= RX_IDLE;                  // false start
                        end else if (last) begin
                            rx_state  <= RX_DATA_BITS;
                            bit_idx_q <= '0;
                        end
                    end
                    RX_DATA_BITS: begin
                        if (mid) shift_q <= {rx_sync, shift_q[DATA_WIDTH-1:1]};
                        if (last) begin
                            if (bit_idx_q == 4'(DATA_WIDTH - 1)) begin
                                rx_state <= parity_en_q ? RX_PARITY_BIT : RX_STOP_BIT;
                            end else begin
                                bit_idx_q <= bit_idx_q + 4'd1;
                            end
                        end
                    end
                    RX_PARITY_BIT: begin
                        if (mid) parity_q <= rx_sync;
                        if (last) rx_state <= RX_STOP_BIT;
                    end
                    RX_STOP_BIT: begin
                        if (mid) begin
                            done_o       <= rx_sync;
                            frame_err_o  <= !rx_sync;
                            parity_err_o <= parity_en_q && (parity_q != ((^shift_q) ^ parity_odd_q));
                            rx_state     <= RX_IDLE;
                        end
                    end
                    default: rx_state <= RX_IDLE;
                endcase
            end
        end
    end

endmodule
