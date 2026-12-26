//==============================================================================
// PCIe Gen1 / Gen2 Transmitter Credit Manager
// Virtual Channel : VC0
//==============================================================================

module pcie_tx_credit_mgr (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,
    input  wire        fc_init_done,

    // New TLP Credit Consumption Interface
    input  wire        tlp_accepted,
    input  wire [1:0]  tlp_type,
    input  wire [11:0] tlp_data_credits,

    // Cumulative Posted Credits Consumed
    output reg  [7:0]  ph_consumed,
    output reg  [11:0] pd_consumed,

    // Cumulative Non-Posted Credits Consumed
    output reg  [7:0]  nph_consumed,
    output reg  [11:0] npd_consumed,

    // Cumulative Completion Credits Consumed
    output reg  [7:0]  cplh_consumed,
    output reg  [11:0] cpld_consumed
);

    //==========================================================================
    // TLP Credit Categories
    //==========================================================================
    localparam [1:0] POSTED     = 2'b00;
    localparam [1:0] NON_POSTED = 2'b01;
    localparam [1:0] COMPLETION = 2'b10;

    //==========================================================================
    // Cumulative Credit Consumption
    //==========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ph_consumed   <= 8'd0;
            pd_consumed   <= 12'd0;

            nph_consumed  <= 8'd0;
            npd_consumed  <= 12'd0;

            cplh_consumed <= 8'd0;
            cpld_consumed <= 12'd0;
        end else if (!dl_enable) begin
            ph_consumed   <= 8'd0;
            pd_consumed   <= 12'd0;

            nph_consumed  <= 8'd0;
            npd_consumed  <= 12'd0;

            cplh_consumed <= 8'd0;
            cpld_consumed <= 12'd0;
        end else if (fc_init_done && tlp_accepted) begin
            case (tlp_type)
                //--------------------------------------------------------------
                // Posted Credit Consumption
                //--------------------------------------------------------------
                POSTED: begin
                    ph_consumed <= ph_consumed + 8'd1;
                    pd_consumed <= pd_consumed + tlp_data_credits;
                end

                //--------------------------------------------------------------
                // Non-Posted Credit Consumption
                //--------------------------------------------------------------
                NON_POSTED: begin
                    nph_consumed <= nph_consumed + 8'd1;
                    npd_consumed <= npd_consumed + tlp_data_credits;
                end

                //--------------------------------------------------------------
                // Completion Credit Consumption
                //--------------------------------------------------------------
                COMPLETION: begin
                    cplh_consumed <= cplh_consumed + 8'd1;
                    cpld_consumed <= cpld_consumed + tlp_data_credits;
                end

                default: begin
                    // Retain current credit counts
                end
            endcase
        end
    end

endmodule