//======================================================
// InitFC1 DLLP Types
//======================================================

localparam [7:0] InitFC1_P   = 8'h40;
localparam [7:0] InitFC1_NP  = 8'h50;
localparam [7:0] InitFC1_Cpl = 8'h60;


//======================================================
// InitFC2 DLLP Types
//======================================================

localparam [7:0] InitFC2_P   = 8'hC0;
localparam [7:0] InitFC2_NP  = 8'hD0;
localparam [7:0] InitFC2_Cpl = 8'hE0;


//======================================================
// UpdateFC DLLP Types
//======================================================

localparam [7:0] UpdateFC_P   = 8'h80;
localparam [7:0] UpdateFC_NP  = 8'h90;
localparam [7:0] UpdateFC_Cpl = 8'hA0;


//======================================================
// Flow Control Credit Widths
//======================================================

localparam HDR_FC_WIDTH  = 8;
localparam DATA_FC_WIDTH = 12;


//======================================================
// Generate Flow Control DLLP Content
//======================================================

function [31:0] set_fc_dllp;

    input [7:0]  dllp_type;
    input [7:0]  hdr_fc;
    input [11:0] data_fc;

    begin

    set_fc_dllp = {data_fc[7:0], hdr_fc[1:0], 2'b00, data_fc[11:8], 2'b00,hdr_fc[7:2], dllp_type};

    end

endfunction


//======================================================
// Extract DLLP Type
//======================================================

function [7:0] get_dllp_type;

    input [31:0] dllp;

    begin

        get_dllp_type = dllp[7:0];

    end

endfunction


//======================================================
// Extract Header Flow Control Credits
//======================================================

function [7:0] get_hdr_fc;

    input [31:0] dllp;

    begin

        get_hdr_fc = {

            dllp[13:8],
            dllp[23:22]

        };

    end

endfunction


//======================================================
// Extract Data Flow Control Credits
//======================================================

function [11:0] get_data_fc;

    input [31:0] dllp;

    begin

        get_data_fc = {

            dllp[19:16],
            dllp[31:24]

        };

    end

endfunction
