`timescale 1ns / 1ps

module pcie_tx_fc_update
(
    // Received DLLP interface
    input  wire [31:0] rx_dllp_data,
    input  wire        rx_dllp_valid,

    // Credit update indications
    output reg         update_p_valid,
    output reg         update_np_valid,
    output reg         update_cpl_valid,

    // Extracted flow control credits
    output wire [7:0]  hdr_fc,
    output wire [11:0] data_fc
);

    //////////////////////////////////////////////////////
    // UpdateFC DLLP Type Encodings - VC0
    //////////////////////////////////////////////////////

    localparam [7:0] UPDATEFC_P   = 8'h80;
    localparam [7:0] UPDATEFC_NP  = 8'h90;
    localparam [7:0] UPDATEFC_CPL = 8'hA0;

    //////////////////////////////////////////////////////
    // DLLP Field Extraction
    //////////////////////////////////////////////////////

    wire [7:0] dllp_type;

    assign dllp_type = rx_dllp_data[7:0];

    assign hdr_fc = {rx_dllp_data[13:8],
                     rx_dllp_data[23:22]};

    assign data_fc = {rx_dllp_data[19:16],
                      rx_dllp_data[31:24]};

    //////////////////////////////////////////////////////
    // UpdateFC DLLP Decoder
    //////////////////////////////////////////////////////

    always @(*) begin

        update_p_valid   = 1'b0;
        update_np_valid  = 1'b0;
        update_cpl_valid = 1'b0;

        if (rx_dllp_valid) begin

            case (dllp_type)

                UPDATEFC_P: begin
                    update_p_valid = 1'b1;
                end

                UPDATEFC_NP: begin
                    update_np_valid = 1'b1;
                end

                UPDATEFC_CPL: begin
                    update_cpl_valid = 1'b1;
                end

                default: begin
                    update_p_valid   = 1'b0;
                    update_np_valid  = 1'b0;
                    update_cpl_valid = 1'b0;
                end

            endcase

        end

    end

endmodule