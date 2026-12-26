//==============================================================================
// PCIe Gen1 / Gen2 Transmitter Flow Control Check
// Virtual Channel : VC0
//==============================================================================

module pcie_tx_fc_check (
    input  wire        dl_enable,
    input  wire        fc_init_done,
    input  wire        credits_initialized,

    // Pending TLP Information
    input  wire [1:0]  tlp_type,
    input  wire [11:0] tlp_data_credits,

    // Cumulative Credit Limits
    input  wire [7:0]  ph_limit,
    input  wire [11:0] pd_limit,

    input  wire [7:0]  nph_limit,
    input  wire [11:0] npd_limit,

    input  wire [7:0]  cplh_limit,
    input  wire [11:0] cpld_limit,

    // Cumulative Consumed Credits
    input  wire [7:0]  ph_consumed,
    input  wire [11:0] pd_consumed,

    input  wire [7:0]  nph_consumed,
    input  wire [11:0] npd_consumed,

    input  wire [7:0]  cplh_consumed,
    input  wire [11:0] cpld_consumed,

    // Infinite Credit Status
    input  wire        ph_infinite,
    input  wire        pd_infinite,

    input  wire        nph_infinite,
    input  wire        npd_infinite,

    input  wire        cplh_infinite,
    input  wire        cpld_infinite,

    // Flow Control Gating Result
    output reg         tlp_allowed
);

    //==========================================================================
    // TLP Credit Categories
    //==========================================================================
    localparam [1:0] POSTED     = 2'b00;
    localparam [1:0] NON_POSTED = 2'b01;
    localparam [1:0] COMPLETION = 2'b10;

    //==========================================================================
    // Header Credit Availability Check
    //==========================================================================
    function check_hdr_credit;
        input [7:0] credit_limit;
        input [7:0] credit_consumed;
        input       infinite_credit;

        reg [7:0] cumulative_required;
        reg [7:0] credit_difference;

        begin
            cumulative_required = credit_consumed + 8'd1;
            credit_difference   = credit_limit - cumulative_required;

            if (infinite_credit) begin
                check_hdr_credit = 1'b1;
            end else begin
                check_hdr_credit = (credit_difference <= 8'd128);
            end
        end
    endfunction

    //==========================================================================
    // Data Credit Availability Check
    //==========================================================================
    function check_data_credit;
        input [11:0] credit_limit;
        input [11:0] credit_consumed;
        input [11:0] credit_required;
        input        infinite_credit;

        reg [11:0] cumulative_required;
        reg [11:0] credit_difference;

        begin
            cumulative_required = credit_consumed + credit_required;
            credit_difference   = credit_limit - cumulative_required;

            if (infinite_credit || (credit_required == 12'd0)) begin
                check_data_credit = 1'b1;
            end else begin
                check_data_credit = (credit_difference <= 12'd2048);
            end
        end
    endfunction

    //==========================================================================
    // Individual Credit Availability Signals
    //==========================================================================
    wire ph_available;
    wire pd_available;

    wire nph_available;
    wire npd_available;

    wire cplh_available;
    wire cpld_available;

    //==========================================================================
    // Posted Credit Availability
    //==========================================================================
    assign ph_available = check_hdr_credit (
        ph_limit,
        ph_consumed,
        ph_infinite
    );

    assign pd_available = check_data_credit (
        pd_limit,
        pd_consumed,
        tlp_data_credits,
        pd_infinite
    );

    //==========================================================================
    // Non-Posted Credit Availability
    //==========================================================================
    assign nph_available = check_hdr_credit (
        nph_limit,
        nph_consumed,
        nph_infinite
    );

    assign npd_available = check_data_credit (
        npd_limit,
        npd_consumed,
        tlp_data_credits,
        npd_infinite
    );

    //==========================================================================
    // Completion Credit Availability
    //==========================================================================
    assign cplh_available = check_hdr_credit (
        cplh_limit,
        cplh_consumed,
        cplh_infinite
    );

    assign cpld_available = check_data_credit (
        cpld_limit,
        cpld_consumed,
        tlp_data_credits,
        cpld_infinite
    );

    //==========================================================================
    // TLP Transmission Eligibility
    //==========================================================================
    always @(*) begin
        tlp_allowed = 1'b0;

        if (dl_enable && fc_init_done && credits_initialized) begin
            case (tlp_type)
                POSTED: begin
                    tlp_allowed = ph_available && pd_available;
                end

                NON_POSTED: begin
                    tlp_allowed = nph_available && npd_available;
                end

                COMPLETION: begin
                    tlp_allowed = cplh_available && cpld_available;
                end

                default: begin
                    tlp_allowed = 1'b0;
                end
            endcase
        end
    end

endmodule