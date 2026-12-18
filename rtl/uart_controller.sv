//=============================================================================
// Module Name: uart_controller
//=============================================================================
// Description: Configurable UART controller with APB interface, FIFO support,
//              and interrupt capabilities for embedded systems.
//
// Features:
// - APB slave interface for register access (no wait states)
// - Run-time baud divider (BAUD register, clock cycles per bit)
// - Run-time parity (CTRL bits 3 and 4); parameters set their reset values
// - TX/RX FIFOs with configurable depth
// - Interrupt support for TX empty and RX full conditions
// - Sticky parity, frame and overrun errors, cleared by reading STAT
//
// Author: shivaram@vyges.com
// License: Apache-2.0
//=============================================================================

module uart_controller #(
    parameter int CLOCK_FREQUENCY = 50_000_000,
    parameter int BAUD_RATE = 115_200,
    parameter int FIFO_DEPTH = 16,
    parameter int DATA_WIDTH = 8,
    parameter int STOP_BITS = 1,
    parameter bit PARITY_ENABLE = 1'b0,
    parameter string PARITY_TYPE = "even"
) (
    // Clock and Reset
    input  logic        pclk_i,
    input  logic        presetn_i,

    // APB Slave Interface
    input  logic        psel_i,
    input  logic        penable_i,
    input  logic        pwrite_i,
    input  logic [7:0]  paddr_i,
    input  logic [31:0] pwdata_i,
    output logic [31:0] prdata_o,
    output logic        pready_o,
    output logic        pslverr_o,

    // UART Interface
    output logic        uart_tx_o,
    input  logic        uart_rx_i,

    // Interrupt Interface
    output logic        irq_tx_empty_o,
    output logic        irq_rx_full_o
);

    // Local parameters
    localparam int BAUD_DIVIDER = CLOCK_FREQUENCY / BAUD_RATE;
    localparam bit PARITY_ODD_DEFAULT = (PARITY_TYPE == "odd");

    // Register addresses
    localparam logic [7:0] CTRL_REG_ADDR   = 8'h00;
    localparam logic [7:0] STAT_REG_ADDR   = 8'h04;
    localparam logic [7:0] TXDATA_REG_ADDR = 8'h08;
    localparam logic [7:0] RXDATA_REG_ADDR = 8'h0C;
    localparam logic [7:0] BAUD_REG_ADDR   = 8'h10;
    localparam logic [7:0] FIFO_REG_ADDR   = 8'h14;
    localparam logic [7:0] INT_REG_ADDR    = 8'h18;

    // Control register bits
    localparam int CTRL_ENABLE_BIT     = 0;
    localparam int CTRL_TX_ENABLE_BIT  = 1;
    localparam int CTRL_RX_ENABLE_BIT  = 2;
    localparam int CTRL_PARITY_EN_BIT  = 3;
    localparam int CTRL_PARITY_ODD_BIT = 4;

    // Interrupt register bits
    localparam int INT_TX_EMPTY_EN_BIT = 0;
    localparam int INT_RX_FULL_EN_BIT  = 1;

    // Registers
    logic [4:0]  ctrl_q;
    logic [15:0] baud_q;
    logic [31:0] fifo_q;
    logic [1:0]  int_en_q;
    logic        parity_err_q, frame_err_q, overrun_err_q;

    logic        ctrl_enable, ctrl_tx_enable, ctrl_rx_enable;
    logic        int_tx_empty_pend, int_rx_full_pend;

    // APB decode: every transfer completes in its first ACCESS cycle.
    logic        apb_access, apb_write, apb_read;
    logic        wr_ok, rd_ok;

    // FIFO signals
    logic [7:0]  tx_fifo_data_out;
    logic        tx_fifo_wr_en, tx_fifo_rd_en, tx_fifo_full, tx_fifo_empty;
    logic [7:0]  rx_fifo_data_out;
    logic        rx_fifo_wr_en, rx_fifo_rd_en, rx_fifo_full, rx_fifo_empty;

    // UART transmitter/receiver signals
    logic        uart_tx_busy, uart_rx_busy;
    logic        uart_tx_start, uart_rx_done;
    logic [DATA_WIDTH-1:0] uart_rx_data;
    logic        uart_rx_parity_err, uart_rx_frame_err;

    assign apb_access = psel_i && penable_i;
    assign apb_write  = apb_access && pwrite_i;
    assign apb_read   = apb_access && !pwrite_i;
    assign pready_o   = 1'b1;

    always_comb begin
        case (paddr_i)
            CTRL_REG_ADDR, TXDATA_REG_ADDR, BAUD_REG_ADDR, FIFO_REG_ADDR, INT_REG_ADDR: wr_ok = 1'b1;
            default: wr_ok = 1'b0;
        endcase
        case (paddr_i)
            CTRL_REG_ADDR, STAT_REG_ADDR, RXDATA_REG_ADDR, BAUD_REG_ADDR, FIFO_REG_ADDR, INT_REG_ADDR: rd_ok = 1'b1;
            default: rd_ok = 1'b0;
        endcase
    end
    assign pslverr_o = apb_access && (pwrite_i ? !wr_ok : !rd_ok);

    // Register writes
    always_ff @(posedge pclk_i or negedge presetn_i) begin
        if (!presetn_i) begin
            ctrl_q   <= {PARITY_ODD_DEFAULT, PARITY_ENABLE, 3'b000};
            baud_q   <= 16'(BAUD_DIVIDER);
            fifo_q   <= FIFO_DEPTH;
            int_en_q <= 2'b00;
        end else if (apb_write) begin
            case (paddr_i)
                CTRL_REG_ADDR: ctrl_q   <= pwdata_i[4:0];
                BAUD_REG_ADDR: baud_q   <= pwdata_i[15:0];
                FIFO_REG_ADDR: fifo_q   <= pwdata_i;
                INT_REG_ADDR:  int_en_q <= pwdata_i[1:0];
                default: ;
            endcase
        end
    end

    // Read data
    always_comb begin
        prdata_o = 32'h0;
        if (apb_read) begin
            case (paddr_i)
                CTRL_REG_ADDR:   prdata_o = {27'h0, ctrl_q};
                STAT_REG_ADDR:   prdata_o = {25'h0, overrun_err_q, frame_err_q, parity_err_q,
                                             rx_fifo_empty, tx_fifo_full, uart_rx_busy, uart_tx_busy};
                RXDATA_REG_ADDR: prdata_o = {24'h0, rx_fifo_data_out};
                BAUD_REG_ADDR:   prdata_o = {16'h0, baud_q};
                FIFO_REG_ADDR:   prdata_o = fifo_q;
                INT_REG_ADDR:    prdata_o = {28'h0, int_rx_full_pend, int_tx_empty_pend, int_en_q};
                default:         prdata_o = 32'h0;
            endcase
        end
    end

    // Sticky receive errors: set by the receiver, cleared by a read of STAT.
    always_ff @(posedge pclk_i or negedge presetn_i) begin
        if (!presetn_i) begin
            parity_err_q  <= 1'b0;
            frame_err_q   <= 1'b0;
            overrun_err_q <= 1'b0;
        end else begin
            if (apb_read && paddr_i == STAT_REG_ADDR) begin
                parity_err_q  <= 1'b0;
                frame_err_q   <= 1'b0;
                overrun_err_q <= 1'b0;
            end
            if (uart_rx_parity_err)            parity_err_q  <= 1'b1;
            if (uart_rx_frame_err)             frame_err_q   <= 1'b1;
            if (uart_rx_done && rx_fifo_full)  overrun_err_q <= 1'b1;
        end
    end

    assign ctrl_enable    = ctrl_q[CTRL_ENABLE_BIT];
    assign ctrl_tx_enable = ctrl_q[CTRL_TX_ENABLE_BIT];
    assign ctrl_rx_enable = ctrl_q[CTRL_RX_ENABLE_BIT];

    // TX FIFO control
    assign tx_fifo_wr_en = apb_write && (paddr_i == TXDATA_REG_ADDR);
    assign tx_fifo_rd_en = uart_tx_start;

    // RX FIFO control
    assign rx_fifo_wr_en = uart_rx_done;
    assign rx_fifo_rd_en = apb_read && (paddr_i == RXDATA_REG_ADDR);

    // Interrupt generation
    assign int_tx_empty_pend = tx_fifo_empty && ctrl_tx_enable;
    assign int_rx_full_pend  = rx_fifo_full && ctrl_rx_enable;
    assign irq_tx_empty_o    = int_tx_empty_pend && int_en_q[INT_TX_EMPTY_EN_BIT];
    assign irq_rx_full_o     = int_rx_full_pend && int_en_q[INT_RX_FULL_EN_BIT];

    // UART transmitter start condition
    assign uart_tx_start = ctrl_enable && ctrl_tx_enable && !tx_fifo_empty && !uart_tx_busy;

    // Instantiate TX FIFO
    sync_fifo #(
        .DATA_WIDTH(8),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) tx_fifo_inst (
        .clk_i(pclk_i),
        .reset_n_i(presetn_i),
        .wr_en_i(tx_fifo_wr_en),
        .rd_en_i(tx_fifo_rd_en),
        .data_in_i(pwdata_i[7:0]),
        .data_out_o(tx_fifo_data_out),
        .full_o(tx_fifo_full),
        .empty_o(tx_fifo_empty)
    );

    // Instantiate RX FIFO
    sync_fifo #(
        .DATA_WIDTH(8),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) rx_fifo_inst (
        .clk_i(pclk_i),
        .reset_n_i(presetn_i),
        .wr_en_i(rx_fifo_wr_en),
        .rd_en_i(rx_fifo_rd_en),
        .data_in_i(8'(uart_rx_data)),
        .data_out_o(rx_fifo_data_out),
        .full_o(rx_fifo_full),
        .empty_o(rx_fifo_empty)
    );

    // Instantiate UART transmitter
    uart_transmitter #(
        .CLOCK_FREQUENCY(CLOCK_FREQUENCY),
        .BAUD_RATE(BAUD_RATE),
        .DATA_WIDTH(DATA_WIDTH),
        .STOP_BITS(STOP_BITS),
        .PARITY_ENABLE(PARITY_ENABLE),
        .PARITY_TYPE(PARITY_TYPE)
    ) uart_tx_inst (
        .clk_i(pclk_i),
        .reset_n_i(presetn_i),
        .enable_i(ctrl_enable),
        .start_i(uart_tx_start),
        .data_i(tx_fifo_data_out[DATA_WIDTH-1:0]),
        .baud_div_i(baud_q),
        .parity_en_i(ctrl_q[CTRL_PARITY_EN_BIT]),
        .parity_odd_i(ctrl_q[CTRL_PARITY_ODD_BIT]),
        .tx_o(uart_tx_o),
        .busy_o(uart_tx_busy)
    );

    // Instantiate UART receiver
    uart_receiver #(
        .CLOCK_FREQUENCY(CLOCK_FREQUENCY),
        .BAUD_RATE(BAUD_RATE),
        .DATA_WIDTH(DATA_WIDTH),
        .STOP_BITS(STOP_BITS),
        .PARITY_ENABLE(PARITY_ENABLE),
        .PARITY_TYPE(PARITY_TYPE)
    ) uart_rx_inst (
        .clk_i(pclk_i),
        .reset_n_i(presetn_i),
        .enable_i(ctrl_enable && ctrl_rx_enable),
        .rx_i(uart_rx_i),
        .baud_div_i(baud_q),
        .parity_en_i(ctrl_q[CTRL_PARITY_EN_BIT]),
        .parity_odd_i(ctrl_q[CTRL_PARITY_ODD_BIT]),
        .data_o(uart_rx_data),
        .done_o(uart_rx_done),
        .busy_o(uart_rx_busy),
        .parity_err_o(uart_rx_parity_err),
        .frame_err_o(uart_rx_frame_err)
    );

endmodule
