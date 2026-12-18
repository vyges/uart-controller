//=============================================================================
// Module Name: sync_fifo
//=============================================================================
// Description: Synchronous FIFO with configurable depth and data width.
//              Provides full/empty detection and overflow protection.
//
// Features:
// - Configurable data width and FIFO depth
// - Full/empty status flags, from an occupancy count
// - Overflow protection: a write while full and a read while empty are ignored
// - First-word fall-through: data_out_o shows the oldest entry
// - A read and a write in the same cycle are both performed
//
// Author: shivaram@vyges.com
// License: Apache-2.0
//=============================================================================

module sync_fifo #(
    parameter int DATA_WIDTH = 8,
    parameter int FIFO_DEPTH = 16
) (
    // Clock and Reset
    input  logic                    clk_i,
    input  logic                    reset_n_i,

    // Write Interface
    input  logic                    wr_en_i,
    input  logic [DATA_WIDTH-1:0]   data_in_i,
    output logic                    full_o,

    // Read Interface
    input  logic                    rd_en_i,
    output logic [DATA_WIDTH-1:0]   data_out_o,
    output logic                    empty_o
);

    localparam int ADDR_WIDTH = (FIFO_DEPTH > 1) ? $clog2(FIFO_DEPTH) : 1;

    logic [DATA_WIDTH-1:0] fifo_mem [FIFO_DEPTH-1:0];
    logic [ADDR_WIDTH-1:0] wr_ptr, rd_ptr;
    logic [ADDR_WIDTH:0]   count;
    logic                  wr_valid, rd_valid;

    assign full_o     = (count == (ADDR_WIDTH+1)'(FIFO_DEPTH));
    assign empty_o    = (count == '0);
    assign wr_valid   = wr_en_i && !full_o;
    assign rd_valid   = rd_en_i && !empty_o;
    assign data_out_o = fifo_mem[rd_ptr];

    always_ff @(posedge clk_i) begin
        if (wr_valid) begin
            fifo_mem[wr_ptr] <= data_in_i;
        end
    end

    always_ff @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            count  <= '0;
        end else begin
            if (wr_valid) wr_ptr <= (wr_ptr == ADDR_WIDTH'(FIFO_DEPTH - 1)) ? '0 : wr_ptr + 1'b1;
            if (rd_valid) rd_ptr <= (rd_ptr == ADDR_WIDTH'(FIFO_DEPTH - 1)) ? '0 : rd_ptr + 1'b1;
            case ({wr_valid, rd_valid})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule
