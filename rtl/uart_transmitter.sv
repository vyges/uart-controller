//=============================================================================
// Module Name: uart_transmitter
//=============================================================================
// Description: UART transmitter. Sends one frame per start pulse: a start bit,
//              DATA_WIDTH data bits LSB first, an optional parity bit and
//              STOP_BITS stop bits, each bit baud_div_i clock cycles long.
//              The divider and the parity settings are taken when the frame
//              starts and hold for the whole frame.
//
// Author: shivaram@vyges.com
// License: Apache-2.0
//=============================================================================

module uart_transmitter #(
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
    input  logic                    start_i,
    input  logic [DATA_WIDTH-1:0]   data_i,
    input  logic [15:0]             baud_div_i,     // clock cycles per bit
    input  logic                    parity_en_i,
    input  logic                    parity_odd_i,
    output logic                    tx_o,
    output logic                    busy_o
);

    // Frame layout, LSB first: start, data, [parity], stop bits.
    localparam int FRAME_W = DATA_WIDTH + STOP_BITS + 2;

    logic                tx_busy_q;
    logic [FRAME_W-1:0]  frame_q;       // bits still to send; frame_q[0] is on the line
    logic [3:0]          bits_left_q;   // bits after the one on the line
    logic [15:0]         cnt_q;
    logic [15:0]         div_q;
    logic                tx_q;
    logic                parity_bit;
    logic [FRAME_W-1:0]  frame_d;

    assign parity_bit = (^data_i) ^ parity_odd_i;
    assign frame_d = parity_en_i ? {{STOP_BITS{1'b1}}, parity_bit, data_i, 1'b0}
                                 : {1'b1, {STOP_BITS{1'b1}}, data_i, 1'b0};

    assign busy_o = tx_busy_q;
    assign tx_o   = tx_q;

    always_ff @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            tx_busy_q   <= 1'b0;
            frame_q     <= '1;
            bits_left_q <= '0;
            cnt_q       <= '0;
            div_q       <= '0;
            tx_q        <= 1'b1;
        end else if (!tx_busy_q) begin
            tx_q <= 1'b1;
            if (start_i && enable_i) begin
                tx_busy_q   <= 1'b1;
                frame_q     <= frame_d;
                bits_left_q <= 4'(DATA_WIDTH + STOP_BITS) + {3'b0, parity_en_i};
                cnt_q       <= '0;
                div_q       <= baud_div_i;
                tx_q        <= 1'b0;                 // start bit
            end
        end else if (cnt_q == div_q - 16'd1) begin
            cnt_q <= '0;
            if (bits_left_q == '0) begin
                tx_busy_q <= 1'b0;
                tx_q      <= 1'b1;
            end else begin
                bits_left_q <= bits_left_q - 4'd1;
                frame_q     <= frame_q >> 1;
                tx_q        <= frame_q[1];
            end
        end else begin
            cnt_q <= cnt_q + 16'd1;
        end
    end

endmodule
